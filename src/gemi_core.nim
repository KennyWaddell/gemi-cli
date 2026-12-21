import std/[base64, json, os, strutils, unicode]

const
  maxTexto* = 1_000_000
  maxBinario* = 8_000_000
  maxTotal* = 16_000_000
  maxFileApi* = 100_000_000

proc mimeBinario*(ruta: string): string =
  case splitFile(ruta).ext.toLowerAscii()
  of ".png": "image/png"
  of ".jpg", ".jpeg": "image/jpeg"
  of ".webp": "image/webp"
  of ".pdf": "application/pdf"
  else: ""

proc mimeMultimedia*(ruta: string): string =
  case splitFile(ruta).ext.toLowerAscii()
  of ".mp3": "audio/mpeg"
  of ".wav": "audio/wav"
  of ".ogg": "audio/ogg"
  of ".m4a": "audio/mp4"
  of ".flac": "audio/flac"
  of ".mp4": "video/mp4"
  of ".webm": "video/webm"
  else: ""

proc firmaValida*(mime, datos: string): bool =
  case mime
  of "image/png": datos.startsWith("\x89PNG\r\n\x1a\n")
  of "image/jpeg": datos.startsWith("\xFF\xD8\xFF")
  of "image/webp": datos.len >= 12 and datos[0 .. 3] == "RIFF" and datos[8 .. 11] == "WEBP"
  of "application/pdf": datos.startsWith("%PDF-")
  of "audio/mpeg":
    datos.startsWith("ID3") or
      (datos.len >= 2 and ord(datos[0]) == 0xFF and (ord(datos[1]) and 0xE0) == 0xE0)
  of "audio/wav": datos.len >= 12 and datos[0 .. 3] == "RIFF" and datos[8 .. 11] == "WAVE"
  of "audio/ogg": datos.startsWith("OggS")
  of "audio/flac": datos.startsWith("fLaC")
  of "audio/mp4", "video/mp4": datos.len >= 8 and datos[4 .. 7] == "ftyp"
  of "video/webm": datos.startsWith("\x1A\x45\xDF\xA3")
  else: false

proc esTexto*(datos: string): bool =
  '\0' notin datos

proc leerHastaLimite*(f: File, limite: int): tuple[datos: string, excedido: bool] =
  var buf: array[16384, char]
  while true:
    let n = f.readBuffer(addr buf[0], buf.len)
    if n <= 0:
      break
    if result.datos.len + n > limite:
      result.datos.setLen(0)
      return ("", true)
    let prev = result.datos.len
    result.datos.setLen(prev + n)
    copyMem(addr result.datos[prev], addr buf[0], n)

proc parteTexto*(s: string): string =
  result = newStringOfCap(s.len + 16)
  result.add """{"text":"""
  escapeJson(s, result)
  result.add "}"

proc parteBinaria*(mime, datos: string): string =
  let b64Len = ((datos.len + 2) div 3) * 4
  result = newStringOfCap(b64Len + mime.len + 44)
  result.add """{"inlineData":{"mimeType":""""
  result.add mime
  result.add """","data":""""
  result.add encode(datos)
  result.add """"}}"""

proc parteArchivoUri*(mime, fileUri: string): string =
  result = newStringOfCap(mime.len + fileUri.len + 48)
  result.add """{"fileData":{"mimeType":"""
  escapeJson(mime, result)
  result.add ""","fileUri":"""
  escapeJson(fileUri, result)
  result.add "}}"

proc extraerInfoArchivo*(cuerpo: string): tuple[uri, nombre, estado: string] =
  var j: JsonNode
  try:
    j = parseJson(cuerpo)
  except JsonParsingError, ValueError:
    return
  let f = if j.hasKey("file"): j["file"] else: j
  result.uri = f{"uri"}.getStr()
  result.nombre = f{"name"}.getStr()
  result.estado = f{"state"}.getStr()

type Turno* = tuple[rol: string, partes: seq[string]]

proc armarCuerpoChat*(turnos: openArray[Turno], busquedaWeb = false, sistema = "",
                      generarImagen = false): string =
  const sufijoWeb = ""","tools":[{"google_search":{}}]"""
  const sufijoImg = ""","generationConfig":{"responseModalities":["TEXT","IMAGE"]}"""
  var tam = 64
  if busquedaWeb: tam += 40
  if generarImagen: tam += 64
  if sistema.len > 0:
    tam += sistema.len + 48
  for t in turnos:
    tam += t.rol.len + 24
    for p in t.partes:
      tam += p.len + 1
  result = newStringOfCap(tam)
  result.add "{"
  if sistema.len > 0:
    result.add """"systemInstruction":{"parts":["""
    result.add parteTexto(sistema)
    result.add "]},"
  result.add """"contents":["""
  for ti, t in turnos:
    if ti > 0:
      result.add ","
    result.add """{"role":"""
    escapeJson(t.rol, result)
    result.add ""","parts":["""
    for pi, p in t.partes:
      if pi > 0:
        result.add ","
      result.add p
    result.add "]}"
  result.add "]"
  if busquedaWeb:
    result.add sufijoWeb
  if generarImagen:
    result.add sufijoImg
  result.add "}"

proc armarCuerpo*(partes: openArray[string], busquedaWeb = false, sistema = "",
                  generarImagen = false): string =
  armarCuerpoChat(@[("user", @partes)], busquedaWeb, sistema, generarImagen)

proc modeloValido*(m: string): bool =
  m.len in 1 .. 64 and m.allCharsInSet({'a' .. 'z', 'A' .. 'Z', '0' .. '9', '.', '-', '_'})

proc normalizarOpcionesM*(opts: openArray[string]): seq[string] =
  ## Evita que `gemi -m "pregunta"` o `gemi -m -v` trague el siguiente token como nombre de modelo.
  var i = 0
  while i < opts.len:
    let a = opts[i]
    if a in ["-s", "--system", "-f", "--file", "-o", "--out", "--img", "--set-model"]:
      result.add a
      if i + 1 < opts.len:
        result.add opts[i + 1]
        i += 2
      else:
        inc i
      continue
    if a in ["-m", "--model"] and i + 1 < opts.len:
      let sig = opts[i + 1]
      if sig.startsWith("-") or not (modeloValido(sig) and '-' in sig):
        result.add a & "="
        inc i
        continue
    result.add a
    inc i

proc limpiarClave*(k: string): string =
  k.strip(chars = {' ', '\t', '\r', '\n', '"', '\''})

const charsClave = {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '-', '_', '.'}

proc claveValida*(k: string): bool =
  k.len in 20 .. 256 and k.allCharsInSet(charsClave)

proc diagnosticoClave*(k: string, enEs = true): string =
  if k.len == 0:
    return if enEs: "no se recibió texto (en cmd.exe usa clic derecho -> Pegar)"
           else: "no input received (in cmd.exe use right-click -> Paste)"
  if k.len < 20 or k.len > 256:
    return (if enEs: "longitud inválida: " else: "invalid length: ") &
      $k.len & (if enEs: " caracteres (se esperan 20-256)" else: " chars (expected 20-256)")
  for i, c in k:
    if c notin charsClave:
      return (if enEs: "carácter no válido en posición " else: "invalid character at position ") &
        $(i + 1) & " (ASCII " & $ord(c) & ")"
  ""

proc separarArgs*(params: openArray[string]): tuple[opciones, literales: seq[string]] =
  var trasDobleGuion = false
  for p in params:
    if not trasDobleGuion and p == "--":
      trasDobleGuion = true
      continue
    if trasDobleGuion:
      result.literales.add p
    else:
      result.opciones.add p

proc extraerAtajoGuardar*(palabras: var seq[string], rutaSalida: var string): bool =
  ## Detecta `/save [ruta]` o `/guardar [ruta]` al final de los argumentos CLI.
  if rutaSalida.len > 0:
    return false
  if palabras.len >= 2 and palabras[^2].toLowerAscii() in ["/save", "/guardar"]:
    rutaSalida = palabras[^1]
    palabras.setLen(palabras.len - 2)
    return false
  if palabras.len >= 1 and palabras[^1].toLowerAscii() in ["/save", "/guardar"]:
    palabras.setLen(palabras.len - 1)
    return true
  false

proc valorConfig*(linea, nombre: string): string =
  let l = linea.strip()
  if l.startsWith(nombre & "="):
    result = l[nombre.len + 1 .. ^1].strip(chars = {' ', '"', '\''})

proc actualizarConfig*(contenidoActual, campo, valor: string): string =
  var reemplazada = false
  var salida: seq[string]
  if contenidoActual.len > 0:
    for linea in contenidoActual.splitLines():
      if linea.strip().startsWith(campo & "="):
        if not reemplazada:
          salida.add campo & "=" & valor
          reemplazada = true
      else:
        salida.add linea
    while salida.len > 0 and salida[^1].len == 0:
      discard salida.pop()
  if not reemplazada:
    salida.add campo & "=" & valor
  result = salida.join("\n") & "\n"

proc reintentable*(codigo: int): bool =
  codigo in [429, 500, 503]

proc detectarEspanol*(lcAll, lcMsg, lang: string, porDefecto = false): bool =
  for v in [lcAll, lcMsg, lang]:
    let s = v.strip().toLowerAscii()
    if s.len > 0 and s != "c" and s != "posix":
      return s.startsWith("es")
  porDefecto

proc recortarUtf8*(s: string, maxBytes: int): string =
  ## Recorta una cadena sin partir secuencias UTF-8 multibyte.
  if s.len <= maxBytes:
    return s
  var fin = maxBytes
  while fin > 0 and (ord(s[fin]) and 0xC0) == 0x80:
    dec fin
  s[0 ..< fin]

proc limpiar*(s: string): string =
  result = newStringOfCap(s.len)
  for c in s:
    if (c >= ' ' and c != '\x7f') or c in {'\n', '\t'}:
      result.add c

proc extraerLlave(s: string, pos: int): tuple[ok: bool, contenido: string, sig: int] =
  if pos >= s.len or s[pos] != '{':
    return (false, "", pos)
  var prof = 0
  var i = pos
  while i < s.len:
    if s[i] == '{':
      inc prof
    elif s[i] == '}':
      dec prof
      if prof == 0:
        return (true, s[pos + 1 ..< i], i + 1)
    inc i
  (false, "", pos)

proc envolverTerminoMath(s: string): string =
  let t = s.strip()
  if t.len == 0:
    return ""
  for c in t:
    if c in {' ', '+', '-', '*', '/'}:
      return "(" & t & ")"
  t

proc simboloLatex(nombre: string): string =
  case nombre
  of "alpha": "α"
  of "beta": "β"
  of "gamma": "γ"
  of "delta": "δ"
  of "epsilon", "varepsilon": "ε"
  of "zeta": "ζ"
  of "eta": "η"
  of "theta": "θ"
  of "lambda": "λ"
  of "mu": "μ"
  of "nu": "ν"
  of "xi": "ξ"
  of "pi": "π"
  of "rho": "ρ"
  of "sigma": "σ"
  of "tau": "τ"
  of "phi", "varphi": "φ"
  of "chi": "χ"
  of "psi": "ψ"
  of "omega": "ω"
  of "Gamma": "Γ"
  of "Delta": "Δ"
  of "Theta": "Θ"
  of "Lambda": "Λ"
  of "Sigma": "Σ"
  of "Phi": "Φ"
  of "Psi": "Ψ"
  of "Omega": "Ω"
  of "times": "×"
  of "cdot": "·"
  of "div": "÷"
  of "pm": "±"
  of "mp": "∓"
  of "infty": "∞"
  of "to", "rightarrow": "→"
  of "leftarrow": "←"
  of "leftrightarrow": "↔"
  of "Rightarrow", "implies": "⇒"
  of "Leftrightarrow", "iff": "⇔"
  of "leq", "le": "≤"
  of "geq", "ge": "≥"
  of "neq", "ne": "≠"
  of "approx": "≈"
  of "equiv": "≡"
  of "propto": "∝"
  of "in": "∈"
  of "notin": "∉"
  of "subset": "⊂"
  of "subseteq": "⊆"
  of "cup": "∪"
  of "cap": "∩"
  of "forall": "∀"
  of "exists": "∃"
  of "partial": "∂"
  of "nabla": "∇"
  of "sum": "∑"
  of "prod": "∏"
  of "int": "∫"
  of "sqrt": "√"
  of "degree", "circ": "°"
  of "dots", "ldots", "cdots": "..."
  of "lim", "log", "ln", "exp", "sin", "cos", "tan", "max", "min", "sup", "inf", "det", "dim", "mod", "arg", "deg", "gcd": nombre
  else: ""

proc saltarEspacios(s: string, pos: int): int =
  result = pos
  while result < s.len and s[result] in {' ', '\t'}:
    inc result

proc buscarDolar(s: string, inicio: int): int =
  var k = inicio
  while k < s.len:
    if s[k] == '\\' and k + 1 < s.len:
      k += 2
      continue
    if s[k] == '$':
      return k
    inc k
  -1

proc limpiarLatexSimple(s: string, prof = 0): string =
  if prof > 8:
    return s
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    let c = s[i]
    if c == '\\' and i + 1 < s.len:
      let sig = s[i + 1]
      if sig == '(' or sig == '[':
        let cierreStr = if sig == '(': "\\)" else: "\\]"
        let cierre = s.find(cierreStr, i + 2)
        if cierre >= 0:
          result.add limpiarLatexSimple(s[i + 2 ..< cierre].strip(), prof + 1)
          i = cierre + 2
          continue
      if sig in {' ', ',', ';', ':'}:
        if result.len == 0 or result[^1] != ' ':
          result.add ' '
        i += 2
        continue
      if sig == '!':
        i += 2
        continue
      if sig in {'{', '}', '$', '%', '&', '#'}:
        result.add sig
        i += 2
        continue
      if sig == '|':
        result.add "‖"
        i += 2
        continue
      var j = i + 1
      while j < s.len and s[j] in {'a'..'z', 'A'..'Z'}:
        inc j
      let cmd = s[i + 1 ..< j]
      if cmd in ["frac", "dfrac", "tfrac"]:
        let posNum = saltarEspacios(s, j)
        let num = extraerLlave(s, posNum)
        if num.ok:
          let posDen = saltarEspacios(s, num.sig)
          let den = extraerLlave(s, posDen)
          if den.ok:
            let nTxt = envolverTerminoMath(limpiarLatexSimple(num.contenido, prof + 1))
            let dTxt = envolverTerminoMath(limpiarLatexSimple(den.contenido, prof + 1))
            result.add((if nTxt.len > 0: nTxt else: "0") & "/" & (if dTxt.len > 0: dTxt else: "1"))
            i = den.sig
            continue
      if cmd in ["text", "mathrm", "mathbf", "mathit", "operatorname", "textbf", "textit"]:
        let arg = extraerLlave(s, saltarEspacios(s, j))
        if arg.ok:
          var contenido =
            if cmd == "text":
              arg.contenido.replace("\\$", "$").replace("\\%", "%").replace("\\&", "&").replace("\\#", "#")
            else:
              limpiarLatexSimple(arg.contenido, prof + 1)
          if result.len > 0 and result[^1] == ' ' and contenido.len > 0 and contenido[0] == ' ':
            contenido = contenido.strip(leading = true, trailing = false)
          result.add contenido
          i = arg.sig
          continue
      if cmd == "sqrt":
        let arg = extraerLlave(s, saltarEspacios(s, j))
        if arg.ok:
          result.add "√" & envolverTerminoMath(limpiarLatexSimple(arg.contenido, prof + 1))
          i = arg.sig
          continue
      if cmd in ["left", "right"] and j < s.len and s[j] in {'(', ')', '[', ']', '|', '.', '\\'}:
        i = if s[j] == '.': j + 1 else: j
        continue
      let sim = simboloLatex(cmd)
      if sim.len > 0:
        result.add sim
        i = j
        continue
    elif c in {'_', '^'} and i + 1 < s.len and s[i + 1] == '{':
      let sub = extraerLlave(s, i + 1)
      if sub.ok:
        let subLimpio = limpiarLatexSimple(sub.contenido, prof + 1)
        let env = envolverTerminoMath(subLimpio)
        if env.len > 0:
          result.add c
          result.add env
        i = sub.sig
        continue
    elif c == '$':
      if i + 1 < s.len and s[i + 1] == '$':
        let cierre = s.find("$$", i + 2)
        if cierre >= 0:
          result.add limpiarLatexSimple(s[i + 2 ..< cierre].strip(), prof + 1)
          i = cierre + 2
          continue
      else:
        let cierre = buscarDolar(s, i + 1)
        let seguidoDigito = cierre >= 0 and cierre + 1 < s.len and s[cierre + 1] in {'0'..'9'}
        if cierre > i + 1 and s[i + 1] != ' ' and s[cierre - 1] != ' ' and not seguidoDigito:
          result.add limpiarLatexSimple(s[i + 1 ..< cierre], prof + 1)
          i = cierre + 1
          continue
    result.add c
    inc i

proc limpiarProsaFueraCodigoInline(linea: string): string =
  ## Aplica limpieza de negrita y LaTeX solo fuera de tramos con backticks inline.
  result = newStringOfCap(linea.len)
  var pos = 0
  while pos < linea.len:
    let ini = linea.find('`', pos)
    if ini < 0:
      result.add limpiarLatexSimple(linea[pos .. ^1].replace("**", ""))
      break
    var ticks = 0
    while ini + ticks < linea.len and linea[ini + ticks] == '`':
      inc ticks
    let delimitador = repeat('`', ticks)
    let fin = linea.find(delimitador, ini + ticks)
    if fin < 0:
      result.add limpiarLatexSimple(linea[pos .. ^1].replace("**", ""))
      break
    result.add limpiarLatexSimple(linea[pos ..< ini].replace("**", ""))
    result.add linea[ini ..< fin + ticks]
    pos = fin + ticks

proc formatearTerminal*(s: string): string =
  let lineas = s.split('\n')
  result = newStringOfCap(s.len)
  var enCodigo = false
  for idx, linea in lineas:
    if idx > 0:
      result.add '\n'
    let recortada = linea.strip(leading = true, trailing = false)
    if recortada.startsWith("```"):
      enCodigo = not enCodigo
      result.add linea
      continue
    if enCodigo:
      result.add linea
      continue
    if recortada == "---" or recortada == "***":
      result.add "────────────────────────────────────────"
      continue
    if recortada.strip() in ["$$", "\\[", "\\]"]:
      continue
    var l = limpiarProsaFueraCodigoInline(linea)
    let lRec = l.strip(leading = true, trailing = false)
    if lRec.startsWith("#"):
      var i = 0
      while i < lRec.len and lRec[i] == '#':
        inc i
      if i > 0 and i < lRec.len and lRec[i] == ' ':
        result.add lRec[i + 1 .. ^1].strip()
        continue
    let sangria = l.len - lRec.len
    if (lRec.startsWith("* ") or lRec.startsWith("- ")) and lRec.len > 2:
      result.add l[0 ..< sangria] & "• " & lRec[2 .. ^1].strip(leading = true, trailing = false)
    else:
      result.add l

proc estilizarAnsi*(s: string): string =
  ## Aplica estilos ANSI suaves tras ajustar el ancho (solo para TTY POSIX).
  let lineas = s.split('\n')
  result = newStringOfCap(s.len + lineas.len * 8)
  var enCodigo = false
  for idx, linea in lineas:
    if idx > 0:
      result.add '\n'
    let rec = linea.strip(leading = true, trailing = false)
    if rec.startsWith("```"):
      enCodigo = not enCodigo
      result.add "\x1b[90m" & linea & "\x1b[0m"
      continue
    if enCodigo:
      result.add "\x1b[36m" & linea & "\x1b[0m"
      continue
    if rec == "────────────────────────────────────────":
      result.add "\x1b[90m" & linea & "\x1b[0m"
      continue
    var l = linea
    if rec.startsWith("• "):
      let sangria = linea.len - rec.len
      l = linea[0 ..< sangria] & "\x1b[36m•\x1b[0m " & rec[4 .. ^1]
    var pos = 0
    while pos < l.len:
      let ini = l.find('`', pos)
      if ini < 0:
        result.add l[pos .. ^1]
        break
      var ticks = 0
      while ini + ticks < l.len and l[ini + ticks] == '`':
        inc ticks
      let delimitador = repeat('`', ticks)
      let fin = l.find(delimitador, ini + ticks)
      if fin < 0:
        result.add l[pos .. ^1]
        break
      result.add l[pos ..< ini]
      result.add "\x1b[36m" & l[ini ..< fin + ticks] & "\x1b[0m"
      pos = fin + ticks

proc formatearSalidaArchivo*(contenido, ruta: string): string =
  if splitFile(ruta).ext.toLowerAscii() == ".txt":
    formatearTerminal(contenido).replace("\n", "\r\n")
  else:
    contenido

proc envolverRunas(texto: string, util: int, cont: string): string =
  result = newStringOfCap(texto.len + 16)
  var col = 0
  var primero = true
  for palabra in texto.split(' '):
    if palabra.len == 0:
      continue
    let wLen = runeLen(palabra)
    if primero:
      result.add palabra
      col = wLen
      primero = false
    elif col + 1 + wLen <= util:
      result.add ' '
      result.add palabra
      col += 1 + wLen
    else:
      result.add '\n'
      result.add cont
      result.add palabra
      col = wLen

proc ajustarAncho*(s: string, ancho: int): string =
  let tope = clamp(ancho, 40, 88)
  let lineas = s.split('\n')
  result = newStringOfCap(s.len + lineas.len * 4)
  var enCodigo = false
  for idx, linea in lineas:
    if idx > 0:
      result.add '\n'
    let recortada = linea.strip(leading = true, trailing = false)
    if recortada.startsWith("```"):
      enCodigo = not enCodigo
      result.add linea
      continue
    if enCodigo or recortada.len == 0:
      result.add linea
      continue
    let sangria = linea.len - recortada.len
    var prefijo = linea[0 ..< sangria]
    var cuerpo = recortada
    var cont = prefijo
    if (cuerpo.startsWith("* ") or cuerpo.startsWith("- ")) and cuerpo.len > 2:
      var extra = 2
      while extra < cuerpo.len and cuerpo[extra] == ' ':
        inc extra
      prefijo.add cuerpo[0 ..< extra]
      cuerpo = cuerpo[extra .. ^1]
      cont = spaces(runeLen(prefijo))
    elif cuerpo.startsWith("• ") and cuerpo.len > 4:
      prefijo.add "• "
      cuerpo = cuerpo[4 .. ^1]
      cont = spaces(runeLen(prefijo))
    let util = max(20, tope - runeLen(prefijo))
    result.add prefijo
    result.add envolverRunas(cuerpo, util, cont)

proc extraerTexto*(cuerpo: string, enEs = true): tuple[texto, motivo: string] =
  var j: JsonNode
  try:
    j = parseJson(cuerpo)
  except JsonParsingError, ValueError:
    return ("", if enEs: "la respuesta no es JSON válido" else: "response is not valid JSON")
  for parte in j{"candidates"}{0}{"content"}{"parts"}.getElems():
    if not parte{"thought"}.getBool():
      result.texto.add parte{"text"}.getStr()
  let bloqueo = j{"promptFeedback"}{"blockReason"}.getStr()
  let fin = j{"candidates"}{0}{"finishReason"}.getStr()
  result.motivo =
    if bloqueo.len > 0: (if enEs: "bloqueado por " else: "blocked by ") & bloqueo
    elif fin.len > 0: "finishReason=" & fin
    else: (if enEs: "sin detalle" else: "no details")

proc extraerImagen*(cuerpo: string): tuple[mime, datos: string] =
  var j: JsonNode
  try:
    j = parseJson(cuerpo)
  except JsonParsingError, ValueError:
    return
  for parte in j{"candidates"}{0}{"content"}{"parts"}.getElems():
    let b64 = parte{"inlineData"}{"data"}.getStr()
    let mime = parte{"inlineData"}{"mimeType"}.getStr()
    if b64.len > 0 and mime in ["image/png", "image/jpeg", "image/webp"]:
      try:
        let raw = decode(b64)
        if firmaValida(mime, raw):
          return (mime, raw)
      except ValueError:
        discard

proc extraerFuentes*(cuerpo: string): seq[string] =
  var j: JsonNode
  try:
    j = parseJson(cuerpo)
  except JsonParsingError, ValueError:
    return
  for chunk in j{"candidates"}{0}{"groundingMetadata"}{"groundingChunks"}.getElems():
    let uri = limpiar(chunk{"web"}{"uri"}.getStr()).strip()
    if uri.startsWith("https://") or uri.startsWith("http://"):
      let titulo = limpiar(chunk{"web"}{"title"}.getStr()).strip()
      let linea = if titulo.len > 0: titulo & " (" & uri & ")" else: uri
      if linea notin result:
        result.add linea
        if result.len >= 5:
          break

proc mensajeError*(cuerpo: string): string =
  try:
    result = parseJson(cuerpo){"error"}{"message"}.getStr()
  except JsonParsingError, ValueError:
    discard
  result = recortarUtf8(result, 200)

proc nombreAdjuntoCorto*(ruta: string): string =
  ## Devuelve solo el nombre sin ruta, acortando bases > 24 runas a `ini...fin.ext`.
  let (_, base, ext) = splitFile(ruta)
  let runas = base.toRunes
  if runas.len <= 24:
    return base & ext
  $runas[0 ..< 6] & "..." & $runas[^6 .. ^1] & ext
