import std/[httpclient, json, net, os, parseopt, strutils, terminal, unicode]
import gemi_core
when defined(windows):
  import std/base64
else:
  import std/[posix, termios]

const
  versionApp = "1.1.3"
  modeloPorDefecto = "gemini-3.5-flash-lite"
  modeloImagenPorDefecto = "gemini-3.1-flash-image"
  modelosRecomendados = [
    "gemini-3.5-flash-lite",
    "gemini-3.1-flash-lite",
    "gemini-3.8-flash",
    "gemma-4-31b-it",
    "gemma-4-26b-a4b-it"
  ]
  urlBase = "https://generativelanguage.googleapis.com/v1beta/models/"
  urlFiles = "https://generativelanguage.googleapis.com/v1beta/"
  urlUpload = "https://generativelanguage.googleapis.com/upload/v1beta/files"
  tamBloqueUpload = 1_048_576
  maxIntentos = 3
  usoEs = """Uso: gemi [-w] [-i] [-s regla] [-m modelo] [-f archivo] [--] "pregunta"
     cat archivo | gemi "pregunta"

  -i, --interactive  chat multi-turno en memoria (sin guardar en disco)
  -s, --system       instrucción de sistema fija para el modelo
  -w, --web          activa búsqueda en tiempo real con Google Search
  -m, --model        modelo a usar (sin valor abre selector; defecto """ & modeloPorDefecto & """)
      --models       muestra los 5 modelos ligeros recomendados
  -f, --file         adjunta archivo (se puede repetir). Texto (<=1 MB), imagen/PDF
                     (<=8 MB inline, o >8 MB hasta 100 MB y audio/vídeo vía File API)
  -o, --out          guarda la respuesta en .md o .txt (CRLF compatible con Windows)
      --img          genera una imagen y la guarda en el archivo indicado
      --set-key      configura o reemplaza tu GEMINI_API_KEY de forma oculta
      --set-model    guarda el modelo por defecto (sin valor abre selector)
  -v, --version      muestra la versión y modelo activo
  -c, --credits      muestra los créditos y el repositorio
  -h, --help         muestra esta ayuda

Clave (orden de prioridad):
  1. Variable de entorno GEMINI_API_KEY
  2. Usuario: ~/.config/gemi-cli/config (Linux) o %APPDATA%\gemi-cli\config (Windows, DPAPI)"""
  usoEn = """Usage: gemi [-w] [-i] [-s rule] [-m model] [-f file] [--] "prompt"
       cat file | gemi "prompt"

  -i, --interactive  in-memory multi-turn chat (no disk history)
  -s, --system       system instruction for the model
  -w, --web          enable real-time Google Search grounding
  -m, --model        model to use (no value opens selector; default: """ & modeloPorDefecto & """)
      --models       show the 5 recommended lightweight models
  -f, --file         attach a file; repeatable. Text (<=1 MB), image/PDF (<=8 MB
                     inline, or >8 MB up to 100 MB & audio/video via File API)
  -o, --out          save response to .md or .txt (Windows-friendly CRLF)
      --img          generate an image and save it to the given file path
      --set-key      set or update your GEMINI_API_KEY with hidden input
      --set-model    save default model in config (no value opens selector)
  -v, --version      show version and active model
  -c, --credits      show credits and repository
  -h, --help         show this help

API Key priority:
  1. GEMINI_API_KEY environment variable
  2. User config: ~/.config/gemi-cli/config (Linux) or %APPDATA%\gemi-cli\config (Windows, DPAPI)"""

when defined(windows):
  proc getUserDefaultUILanguage(): uint16 {.stdcall, dynlib: "kernel32", importc: "GetUserDefaultUILanguage".}
  proc getStdHandle(nStdHandle: int32): int {.stdcall, dynlib: "kernel32", importc: "GetStdHandle".}
  proc setStdHandle(nStdHandle: int32, hHandle: int): int32 {.stdcall, dynlib: "kernel32", importc: "SetStdHandle".}
  proc getOsfHandle(fd: cint): int {.importc: "_get_osfhandle", header: "<io.h>".}
  proc writeConsoleW(hConsoleOutput: int, lpBuffer: pointer, nNumberOfCharsToWrite: uint32,
                     lpNumberOfCharsWritten: ptr uint32, lpReserved: pointer): int32 {.
                     stdcall, dynlib: "kernel32", importc: "WriteConsoleW".}
  proc readConsoleW(hConsoleInput: int, lpBuffer: pointer, nNumberOfCharsToRead: uint32,
                    lpNumberOfCharsRead: ptr uint32, pInputControl: pointer): int32 {.
                    stdcall, dynlib: "kernel32", importc: "ReadConsoleW".}
  proc getConsoleProcessList(lpdwProcessList: ptr uint32, dwProcessCount: uint32): uint32 {.
                             stdcall, dynlib: "kernel32", importc: "GetConsoleProcessList".}
  proc getConsoleMode(hConsoleHandle: int, lpMode: ptr uint32): int32 {.
                      stdcall, dynlib: "kernel32", importc: "GetConsoleMode".}
  proc setConsoleMode(hConsoleHandle: int, dwMode: uint32): int32 {.
                      stdcall, dynlib: "kernel32", importc: "SetConsoleMode".}
  type
    KeyEventRecord = object
      bKeyDown: int32
      wRepeatCount: uint16
      wVirtualKeyCode: uint16
      wVirtualScanCode: uint16
      uChar: uint16
      dwControlKeyState: uint32
    InputRecord = object
      eventType: uint16
      keyEvent: KeyEventRecord

  proc peekConsoleInputW(hConsoleInput: int, lpBuffer: ptr InputRecord,
                         nLength: uint32, lpNumberOfEventsRead: ptr uint32): int32 {.
                         stdcall, dynlib: "kernel32", importc: "PeekConsoleInputW".}
  proc localFree(hMem: pointer): pointer {.stdcall, dynlib: "kernel32", importc: "LocalFree".}

  type
    DataBlob = object
      cbData: uint32
      pbData: ptr byte

  proc cryptProtectData(pDataIn: ptr DataBlob, szDataDescr: pointer,
                        pOptionalEntropy, pvReserved, pPromptStruct: pointer,
                        dwFlags: uint32, pDataOut: ptr DataBlob): int32 {.
                        stdcall, dynlib: "crypt32", importc: "CryptProtectData".}
  proc cryptUnprotectData(pDataIn: ptr DataBlob, ppszDataDescr: pointer,
                          pOptionalEntropy, pvReserved, pPromptStruct: pointer,
                          dwFlags: uint32, pDataOut: ptr DataBlob): int32 {.
                          stdcall, dynlib: "crypt32", importc: "CryptUnprotectData".}

  proc idiomaWindowsEs(): bool =
    (getUserDefaultUILanguage() and 0x03FF'u16) == 0x0A'u16

  proc consolaPropia(): bool =
    var pids: array[2, uint32]
    getConsoleProcessList(addr pids[0], 2'u32) == 1'u32

  proc escribirConsola(f: File, s: string) =
    if isatty(f):
      let h = getStdHandle(if f == stderr: -12'i32 else: -11'i32)
      let ws = newWideCString(s)
      let n = uint32(len(ws))
      var escritos: uint32 = 0
      if h != 0 and h != -1 and n > 0'u32:
        if writeConsoleW(h, addr ws[0], n, addr escritos, nil) != 0:
          return
    f.write s

  proc escribirLinea(f: File, s: string) =
    escribirConsola(f, s & "\n")

  proc leerLineaConsola(): string =
    if isatty(stdin):
      let h = getStdHandle(-10'i32)
      if h != 0 and h != -1:
        var buf: array[4096, Utf16Char]
        var leidos: uint32 = 0
        if readConsoleW(h, addr buf[0], uint32(buf.len - 1), addr leidos, nil) != 0:
          buf[int(leidos)] = Utf16Char(0'u16)
          result = $(cast[WideCString](addr buf[0]))
          return result.strip(leading = false, trailing = true, chars = {'\r', '\n'})
    stdin.readLine()

  proc leerClaveOculta(clave: var string): bool =
    let h = getStdHandle(-10'i32)
    var origMode: uint32 = 0
    var modoCambiado = false
    if h != 0 and h != -1 and getConsoleMode(h, addr origMode) != 0:
      let nuevo = (origMode or 0x0003'u32) and not 0x0004'u32
      modoCambiado = setConsoleMode(h, nuevo) != 0
    defer:
      if modoCambiado:
        discard setConsoleMode(h, origMode)
      escribirLinea(stdout, "")
    try:
      clave = leerLineaConsola()
      return true
    except EOFError, IOError:
      clave = ""
      return false
  proc hayMasEntradaStdin(): bool =
    let h = getStdHandle(-10'i32)
    if h == 0 or h == -1:
      return false
    sleep(20)
    var recs: array[64, InputRecord]
    var leidos: uint32 = 0
    if peekConsoleInputW(h, addr recs[0], uint32(recs.len), addr leidos) == 0:
      return false
    for i in 0 ..< int(leidos):
      if recs[i].eventType == 1'u16 and recs[i].keyEvent.bKeyDown != 0 and
         (recs[i].keyEvent.uChar != 0'u16 or recs[i].keyEvent.wVirtualKeyCode == 0x0D'u16):
        return true
    false
  proc drenarParcialTTY(): string = ""
  proc reabrirTerminalEntrada(): bool =
    proc c_freopen(filename, mode: cstring, stream: File): File {.importc: "freopen", header: "<stdio.h>".}
    if c_freopen("CONIN$", "r", stdin) == nil:
      return false
    let h = getOsfHandle(cint(getFileHandle(stdin)))
    if h != 0 and h != -1:
      discard setStdHandle(-10'i32, h)
    isatty(stdin)
else:
  proc escribirConsola(f: File, s: string) = f.write s
  proc escribirLinea(f: File, s: string) = f.writeLine s
  proc leerLineaConsola(): string = stdin.readLine()
  proc hayMasEntradaStdin(): bool =
    var pfd = TPollfd(fd: cint(getFileHandle(stdin)), events: POLLIN, revents: 0)
    poll(addr pfd, 1, 20) > 0 and (pfd.revents and POLLIN) != 0
  proc reabrirTerminalEntrada(): bool =
    proc c_freopen(filename, mode: cstring, stream: File): File {.importc: "freopen", header: "<stdio.h>".}
    c_freopen("/dev/tty", "r", stdin) != nil and isatty(stdin)
  proc drenarParcialTTY(): string =
    if not isatty(stdin):
      return ""
    let fd = cint(getFileHandle(stdin))
    var orig: Termios
    if tcGetAttr(fd, addr orig) != 0:
      return ""
    var crudo = orig
    crudo.c_lflag = crudo.c_lflag and not ICANON
    crudo.c_cc[VMIN] = '\0'
    crudo.c_cc[VTIME] = '\0'
    if tcSetAttr(fd, TCSANOW, addr crudo) != 0:
      return ""
    defer:
      discard tcSetAttr(fd, TCSANOW, addr orig)
    var buf: array[4096, char]
    while true:
      var pfd = TPollfd(fd: fd, events: POLLIN, revents: 0)
      let pr = poll(addr pfd, 1, 5)
      if pr < 0 and errno == EINTR:
        continue
      if pr <= 0 or (pfd.revents and POLLIN) == 0:
        break
      let n = posix.read(fd, addr buf[0], buf.len)
      if n < 0 and errno == EINTR:
        continue
      if n <= 0:
        break
      let ini = result.len
      result.setLen(ini + int(n))
      copyMem(addr result[ini], addr buf[0], int(n))

let enEs = detectarEspanol(
  getEnv("LC_ALL"),
  getEnv("LC_MESSAGES"),
  getEnv("LANG"),
  when defined(windows): idiomaWindowsEs() else: false)
proc tr(es, en: string): string = (if enEs: es else: en)
proc usoTexto(): string = (if enEs: usoEs else: usoEn)

var anchoEstado = 0
when defined(windows):
  var esperarAlSalir = false

type GemiError = object of CatchableError

proc estado(msg: string) =
  if isatty(stderr) and (msg.len > 0 or anchoEstado > 0):
    let vis = runeLen(msg)
    let borrar = max(anchoEstado, vis)
    escribirConsola(stderr, "\r" & spaces(borrar) & "\r" & msg)
    stderr.flushFile
    anchoEstado = vis

proc fallar(msg: string) {.noreturn.} =
  estado("")
  raise newException(GemiError, msg)

proc rutaConfigActiva(): string =
  getConfigDir() / "gemi-cli" / "config"

proc avisarPermisos(ruta: string) =
  when defined(posix):
    if fileExists(ruta):
      try:
        let p = getFilePermissions(ruta)
        if p * {fpGroupRead, fpGroupWrite, fpOthersRead, fpOthersWrite} != {}:
          stderr.writeLine tr(
            "Aviso: " & ruta & " es accesible por otros usuarios; ejecuta chmod 600",
            "Warning: " & ruta & " is readable by other users; run chmod 600")
      except OSError:
        discard

when defined(windows):
  const prefijoDpapi = "dpapi:"

  proc cifrarClaveWindows(clave: string): string =
    if clave.len == 0:
      return ""
    var entrada = DataBlob(cbData: uint32(clave.len), pbData: cast[ptr byte](unsafeAddr clave[0]))
    var salida: DataBlob
    if cryptProtectData(addr entrada, nil, nil, nil, nil, 0x1'u32, addr salida) == 0:
      fallar(tr("no se pudo cifrar la clave con DPAPI", "could not encrypt key with DPAPI"))
    defer:
      if salida.pbData != nil:
        discard localFree(salida.pbData)
    var bytes = newString(int(salida.cbData))
    if salida.cbData > 0'u32:
      copyMem(addr bytes[0], salida.pbData, int(salida.cbData))
    prefijoDpapi & encode(bytes)

  proc descifrarClaveWindows(valor: string): string =
    if not valor.startsWith(prefijoDpapi):
      return valor
    var crudo: string
    try:
      crudo = decode(valor[prefijoDpapi.len .. ^1])
    except ValueError:
      fallar(tr(
        "clave cifrada dañada en config; ejecuta 'gemi --set-key'",
        "corrupted encrypted key in config; run 'gemi --set-key'"))
    if crudo.len == 0:
      return ""
    var entrada = DataBlob(cbData: uint32(crudo.len), pbData: cast[ptr byte](unsafeAddr crudo[0]))
    var salida: DataBlob
    if cryptUnprotectData(addr entrada, nil, nil, nil, nil, 0x1'u32, addr salida) == 0:
      fallar(tr(
        "no se pudo descifrar GEMINI_API_KEY (¿otro usuario o PC?); ejecuta 'gemi --set-key'",
        "could not decrypt GEMINI_API_KEY (different user or PC?); run 'gemi --set-key'"))
    defer:
      if salida.pbData != nil:
        discard localFree(salida.pbData)
    result = newString(int(salida.cbData))
    if salida.cbData > 0'u32:
      copyMem(addr result[0], salida.pbData, int(salida.cbData))

proc valor(nombre: string): string =
  result = getEnv(nombre).strip()
  if result.len > 0:
    return
  let ruta = rutaConfigActiva()
  try:
    for linea in lines(ruta):
      result = valorConfig(linea, nombre)
      if result.len > 0:
        when defined(windows):
          if nombre == "GEMINI_API_KEY":
            result = descifrarClaveWindows(result)
        return
  except IOError:
    discard

proc guardarConfig(ruta, campo, valor: string) =
  let dir = parentDir(ruta)
  createDir(dir)
  when defined(posix):
    try:
      setFilePermissions(dir, {fpUserRead, fpUserWrite, fpUserExec})
    except OSError:
      discard
  var previo = ""
  if fileExists(ruta):
    try:
      previo = readFile(ruta)
    except CatchableError as e:
      fallar(tr("no se pudo leer ", "could not read ") & ruta & ": " & e.msg)
  let nuevo = actualizarConfig(previo, campo, valor)
  let tmp = ruta & "." & $getCurrentProcessId() & ".tmp"
  try:
    when defined(posix):
      let fd = posix.open(cstring(tmp), O_WRONLY or O_CREAT or O_EXCL, Mode(0o600))
      if fd < 0:
        raise newException(OSError, tr("no se pudo crear archivo temporal", "could not create temp file"))
      var escrito = 0
      try:
        while escrito < nuevo.len:
          let n = posix.write(fd, unsafeAddr nuevo[escrito], nuevo.len - escrito)
          if n < 0 and errno == EINTR:
            continue
          if n <= 0:
            raise newException(OSError, tr("fallo al escribir archivo temporal", "failed writing temp file"))
          escrito += int(n)
      finally:
        discard posix.close(fd)
    else:
      writeFile(tmp, nuevo)
    moveFile(tmp, ruta)
  except OSError as e:
    try: removeFile(tmp) except OSError: discard
    fallar(tr("no se pudo guardar la configuración en ", "could not save config to ") &
      ruta & ": " & e.msg)

proc pedirYGuardarClave(esPrimeraVez: bool): string =
  if not (isatty(stdin) and isatty(stdout) and isatty(stderr)):
    fallar(tr(
      "define GEMINI_API_KEY o ejecuta 'gemi --set-key' en una terminal interactiva",
      "set GEMINI_API_KEY or run 'gemi --set-key' in an interactive terminal"))
  let destino = rutaConfigActiva()
  if esPrimeraVez:
    escribirLinea(stderr, tr("No se encontró GEMINI_API_KEY.", "GEMINI_API_KEY not found."))
    escribirLinea(stderr, tr(
      "Consigue una clave gratuita en: https://aistudio.google.com/apikey",
      "Get a free key at: https://aistudio.google.com/apikey"))
  var entrada = ""
  let promptClave = tr(
    "Pega tu GEMINI_API_KEY (entrada oculta) y pulsa Enter: ",
    "Paste your GEMINI_API_KEY (hidden input) and press Enter: ")
  escribirConsola(stdout, promptClave)
  stdout.flushFile
  let leida =
    when defined(windows):
      leerClaveOculta(entrada)
    else:
      readPasswordFromStdin("", entrada)
  if not leida:
    fallar(tr("entrada cancelada", "input cancelled"))
  when defined(windows):
    if '\x16' in entrada:
      fallar(tr(
        "en cmd.exe de Windows 7 usa clic derecho -> Pegar (Ctrl+V no pega)",
        "in Windows 7 cmd.exe use right-click -> Paste (Ctrl+V does not paste)"))
  let limpia = limpiarClave(entrada)
  if not claveValida(limpia):
    fallar(tr("formato de clave inválido: ", "invalid key format: ") &
      diagnosticoClave(limpia, enEs))
  let aGuardar =
    when defined(windows): cifrarClaveWindows(limpia)
    else: limpia
  guardarConfig(destino, "GEMINI_API_KEY", aGuardar)
  escribirLinea(stderr, tr("Clave guardada de forma segura en ", "Key saved securely to ") & destino)
  limpia

proc leerStdin(): string =
  let (datos, excedido) = leerHastaLimite(stdin, maxTexto)
  if excedido:
    fallar(tr("la entrada por stdin supera ", "stdin input exceeds ") & $maxTexto & " bytes")
  if not esTexto(datos):
    fallar(tr(
      "la entrada por stdin es binaria; usa -f para imágenes y PDF",
      "stdin input is binary; use -f for images and PDFs"))
  datos

proc crearContextoSsl(): SslContext =
  when defined(windows):
    let ca = getAppDir() / "cacert.pem"
    if not fileExists(ca):
      fallar(tr(
        "no se encontró cacert.pem junto al ejecutable: ",
        "cacert.pem not found next to executable: ") & ca)
    try:
      return newContext(verifyMode = CVerifyPeer, caFile = ca)
    except CatchableError as e:
      fallar(tr("no se pudo cargar cacert.pem: ", "could not load cacert.pem: ") & e.msg)
  else:
    newContext(verifyMode = CVerifyPeer)

proc subirArchivoResumable(ruta, mime, claveApi: string, tam: BiggestInt,
                           remotos: var seq[string]): string =
  let ctx = crearContextoSsl()
  defer: destroyContext(ctx)
  let cliente = newHttpClient(timeout = 60_000, maxRedirects = 0, sslContext = ctx)
  defer: cliente.close()

  let nombre = extractFilename(ruta)
  var meta = """{"file":{"displayName":"""
  escapeJson(nombre, meta)
  meta.add "}}"
  cliente.headers = newHttpHeaders({
    "x-goog-api-key": claveApi,
    "X-Goog-Upload-Protocol": "resumable",
    "X-Goog-Upload-Command": "start",
    "X-Goog-Upload-Header-Content-Length": $tam,
    "X-Goog-Upload-Header-Content-Type": mime,
    "Content-Type": "application/json"
  })
  estado(tr("Iniciando subida de ", "Starting upload of ") & nombre & "...")
  let inicio = cliente.post(urlUpload, meta)
  if int(inicio.code) notin 200 .. 299:
    fallar("File API start HTTP " & $int(inicio.code) & ": " & mensajeError(inicio.body))
  let uploadUrl = inicio.headers.getOrDefault("x-goog-upload-url").strip()
  if not uploadUrl.startsWith("https://generativelanguage.googleapis.com/"):
    fallar(tr("URL de subida inválida en File API", "Invalid File API upload URL"))

  var f: File
  if not open(f, ruta, fmRead):
    fallar(tr("no se puede abrir ", "cannot open ") & ruta)
  defer: f.close()

  var buf = newString(tamBloqueUpload)
  var offset: BiggestInt = 0
  var respCuerpo = ""
  while offset < tam:
    let n = f.readBuffer(addr buf[0], tamBloqueUpload)
    if n <= 0:
      break
    let ultimo = (offset + BiggestInt(n)) >= tam
    let cmd = if ultimo: "upload, finalize" else: "upload"
    let pct = int(((offset + BiggestInt(n)) * 100) div max(1'i64, tam))
    estado(tr("Subiendo ", "Uploading ") & nombre & " (" & $pct & "%)...")
    cliente.headers = newHttpHeaders({
      "X-Goog-Upload-Offset": $offset,
      "X-Goog-Upload-Command": cmd
    })
    let chunk = if n == tamBloqueUpload: buf else: buf[0 ..< n]
    let r = cliente.post(uploadUrl, chunk)
    if int(r.code) notin 200 .. 299:
      fallar("File API upload HTTP " & $int(r.code) & ": " & mensajeError(r.body))
    offset += BiggestInt(n)
    if ultimo:
      respCuerpo = r.body
  if offset < tam:
    fallar(tr("el archivo cambió o se truncó durante la subida: ", "file changed or truncated during upload: ") & nombre)

  let info = extraerInfoArchivo(respCuerpo)
  if info.uri.len == 0 or info.nombre.len == 0:
    fallar(tr("File API no devolvió URI de archivo", "File API did not return file URI"))
  remotos.add info.nombre

  var st = info.estado
  var esperas = 0
  while st == "PROCESSING" and esperas < 30:
    estado(tr("Procesando archivo en Gemini...", "Processing file on Gemini..."))
    sleep(2000)
    inc esperas
    cliente.headers = newHttpHeaders({"x-goog-api-key": claveApi})
    try:
      let rg = cliente.get(urlFiles & info.nombre)
      let cod = int(rg.code)
      if cod in 200 .. 299:
        st = extraerInfoArchivo(rg.body).estado
      elif not reintentable(cod):
        fallar("File API status HTTP " & $cod & ": " & mensajeError(rg.body))
    except CatchableError:
      discard
  if st == "FAILED":
    fallar(tr("Gemini no pudo procesar el archivo ", "Gemini failed to process file ") & nombre)
  if st == "PROCESSING":
    fallar(tr("tiempo agotado procesando el archivo ", "timed out processing file ") & nombre)
  estado("")
  parteArchivoUri(mime, info.uri)

proc borrarArchivosRemotos(claveApi: string, remotos: seq[string]) =
  if remotos.len == 0:
    return
  try:
    let ctx = crearContextoSsl()
    defer: destroyContext(ctx)
    let cliente = newHttpClient(timeout = 10_000, maxRedirects = 0, sslContext = ctx)
    defer: cliente.close()
    cliente.headers = newHttpHeaders({"x-goog-api-key": claveApi})
    for nom in remotos:
      if nom.startsWith("files/"):
        discard cliente.request(urlFiles & nom, httpMethod = HttpDelete)
  except CatchableError:
    discard

proc cargarArchivo(ruta, claveApi: string, total: var int, remotos: var seq[string]): string =
  if not fileExists(ruta):
    fallar(tr("no existe el archivo ", "file not found: ") & ruta)
  let mimeBin = mimeBinario(ruta)
  let mimeMed = mimeMultimedia(ruta)
  let mime = if mimeMed.len > 0: mimeMed else: mimeBin
  var tam: BiggestInt
  try:
    tam = getFileSize(ruta)
  except OSError as e:
    fallar(tr("no se puede inspeccionar ", "cannot inspect ") & ruta & ": " & e.msg)
  if tam == 0:
    fallar(tr("el archivo está vacío: ", "file is empty: ") & ruta)

  let usarFileApi = mimeMed.len > 0 or (mimeBin.len > 0 and tam > maxBinario)
  if usarFileApi:
    if tam > maxFileApi:
      fallar(ruta & tr(" supera el límite de ", " exceeds limit of ") & $maxFileApi & " bytes")
    var f: File
    if not open(f, ruta, fmRead):
      fallar(tr("no se puede leer el archivo ", "cannot read file ") & ruta)
    var cab = newString(32)
    let leidos = f.readBuffer(addr cab[0], 32)
    f.close()
    cab.setLen(leidos)
    if not firmaValida(mime, cab):
      fallar(ruta & tr(" no parece un archivo ", " does not match signature for ") & mime)
    return subirArchivoResumable(ruta, mime, claveApi, tam, remotos)

  let limite = if mimeBin.len > 0: maxBinario else: maxTexto
  if tam > limite:
    fallar(ruta & tr(" supera ", " exceeds ") & $limite & " bytes")
  var datos: string
  try:
    datos = readFile(ruta)
  except IOError, OSError:
    fallar(tr("no se puede leer el archivo ", "cannot read file ") & ruta)
  if total + datos.len > maxTotal:
    fallar(tr(
      "los adjuntos superan el total permitido (",
      "attachments exceed total allowed size (") & $maxTotal & " bytes)")
  if mimeBin.len > 0:
    if not firmaValida(mimeBin, datos):
      fallar(ruta & tr(" no parece un archivo ", " does not match signature for ") & mimeBin)
    total += datos.len
    return parteBinaria(mimeBin, datos)
  if not esTexto(datos):
    fallar(ruta & tr(
      " es binario y su tipo no está soportado (png, jpg, webp, pdf, mp3, wav, ogg, m4a, flac, mp4, webm)",
      " is binary and its format is not supported (png, jpg, webp, pdf, mp3, wav, ogg, m4a, flac, mp4, webm)"))
  total += datos.len
  parteTexto(tr("Archivo ", "File ") & extractFilename(ruta) & ":\n" & datos)

proc mostrarModelos(activo: string) =
  escribirLinea(stdout, tr("Modelos recomendados:", "Recommended models:"))
  for i, m in modelosRecomendados:
    let marca = if m == activo: tr(" (activo)", " (active)") else: ""
    escribirLinea(stdout, "  " & $(i + 1) & ". " & m & marca)

proc elegirModelo(excluir, titulo: string): string =
  var opciones: seq[string]
  for m in modelosRecomendados:
    if m != excluir:
      opciones.add m
  escribirLinea(stderr, titulo)
  for i, m in opciones:
    escribirLinea(stderr, "  " & $(i + 1) & ". " & m)
  escribirLinea(stderr, "  0. " & tr("Cancelar", "Cancel"))
  while true:
    escribirConsola(stderr, tr("Elige [1-", "Choose [1-") & $opciones.len &
      tr(", 0 para salir]: ", ", 0 to cancel]: "))
    stderr.flushFile
    var resp = ""
    try:
      resp = leerLineaConsola().strip()
    except EOFError, IOError:
      return ""
    if resp.len == 0 or resp == "0":
      return ""
    try:
      let idx = parseInt(resp)
      if idx in 1 .. opciones.len:
        return opciones[idx - 1]
    except ValueError:
      discard
    escribirLinea(stderr, tr(
      "Opción no válida. Elige entre 1 y " & $opciones.len & ", o 0 para salir.",
      "Invalid option. Choose 1-" & $opciones.len & ", or 0 to cancel."))

proc enviar(clave, modelo, cuerpo: string): tuple[cuerpo, modeloUsado: string] =
  let ctx = crearContextoSsl()
  defer: destroyContext(ctx)
  var modeloActual = modelo
  while true:
    let url = urlBase & modeloActual & ":generateContent"
    var cambiado = false
    for intento in 1 .. maxIntentos:
      let cliente = newHttpClient(timeout = 60_000, maxRedirects = 0, sslContext = ctx)
      defer: cliente.close()
      cliente.headers = newHttpHeaders({
        "Content-Type": "application/json",
        "x-goog-api-key": clave})
      var detalle: string
      var saturado = false
      try:
        estado(tr("Enviando a Gemini, espera un momento...", "Sending to Gemini, please wait..."))
        let resp = cliente.post(url, cuerpo)
        let codigo = int(resp.code)
        if codigo in 200 .. 299:
          estado("")
          return (resp.body, modeloActual)
        detalle = "HTTP " & $codigo & ": " & mensajeError(resp.body)
        if codigo in [429, 503]:
          saturado = true
        if not reintentable(codigo):
          fallar(detalle)
      except TimeoutError:
        fallar(tr(
          "Gemini no respondió en 60 s; prueba otro modelo con -m",
          "Gemini did not respond within 60 s; try another model with -m"))
      except CatchableError as e:
        detalle = tr("red: ", "network: ") & e.msg
      if intento == maxIntentos:
        if saturado and isatty(stdin) and isatty(stderr):
          estado("")
          escribirLinea(stderr, "Error: " & limpiar(detalle))
          let alt = elegirModelo(modeloActual, tr(
            "Modelo saturado. ¿Reintentar con otro modelo?",
            "Model overloaded. Retry with another model?"))
          if alt.len > 0:
            modeloActual = alt
            cambiado = true
            break
          fallar(tr("consulta cancelada", "query cancelled"))
        fallar(detalle)
      let aviso = tr("Reintentando (", "Retrying (") & $intento & "/" & $(maxIntentos - 1) & "): " &
        limpiar(detalle)
      if isatty(stderr):
        estado(recortarUtf8(aviso, 75))
      else:
        escribirLinea(stderr, aviso)
      sleep(2000 * intento)
    if not cambiado:
      break

proc modeloActivo(flagModelo: string): string =
  if flagModelo.len > 0: return flagModelo
  result = valor("GEMINI_MODEL")
  if result.len == 0: result = modeloPorDefecto

proc mostrarCreditos() =
  escribirLinea(stdout, "gemi-cli " & versionApp & " - " &
    tr("Creado por Kenny Waddell", "Created by Kenny Waddell"))
  escribirLinea(stdout, tr("Repositorio: ", "Repository: ") & "https://github.com/KennyWaddell/gemi-cli")
  escribirLinea(stdout, tr("Licencia: GNU GPLv3", "License: GNU GPLv3"))

proc mostrarVersionTexto(modeloFlag: string) =
  escribirLinea(stdout, "gemi-cli " & versionApp & " (" & tr("modelo: ", "model: ") &
    limpiar(modeloActivo(modeloFlag)) & ")")

proc construirPartes(datosStdin, claveApi: string, archivos, palabras: seq[string],
                     remotos: var seq[string]): seq[string] =
  if datosStdin.len > 0:
    result.add parteTexto(tr("Entrada:\n", "Input:\n") & datosStdin)
  var total = 0
  for ruta in archivos:
    result.add cargarArchivo(ruta, claveApi, total, remotos)
  if palabras.len > 0:
    result.add parteTexto(palabras.join(" "))

proc guardarArchivoSalida(ruta, contenido: string, abortarSiFalla = false): bool =
  try:
    writeFile(ruta, formatearSalidaArchivo(contenido, ruta))
    escribirLinea(stderr, tr("Guardado en ", "Saved to ") & ruta)
    true
  except CatchableError as e:
    let msg = tr("no se pudo guardar en ", "could not save to ") & ruta & ": " & e.msg
    if abortarSiFalla:
      fallar(msg)
    escribirLinea(stderr, "Error: " & msg)
    false

proc pedirRutaGuardar(arg: string): string =
  let limpio = arg.strip(chars = {' ', '\t', '"', '\''})
  if limpio.len > 0:
    return limpio
  escribirConsola(stdout, tr(
    "Archivo a guardar (.txt o .md, ej: notas.txt) [Enter = gemi-chat.md]: ",
    "Save file (.txt or .md, e.g. notes.txt) [Enter = gemi-chat.md]: "))
  stdout.flushFile
  try:
    let r = leerLineaConsola().strip(chars = {' ', '\t', '"', '\''})
    if r.len > 0: r else: "gemi-chat.md"
  except EOFError, IOError:
    ""

proc mostrarRespuesta(respuestaBruta: string, busquedaWeb: bool): string =
  let (texto, motivo) = extraerTexto(respuestaBruta, enEs)
  if texto.len == 0:
    fallar(tr("respuesta sin texto (", "empty response (") & motivo & ")")
  let limpio = limpiar(texto)
  if isatty(stdout):
    let cols = terminalWidth()
    let ancho = if cols > 8: cols - 4 else: 74
    let formateado = ajustarAncho(formatearTerminal(limpio), ancho)
    escribirLinea(stdout, "")
    when not defined(windows):
      if getEnv("NO_COLOR").len == 0:
        escribirLinea(stdout, estilizarAnsi(formateado))
      else:
        escribirLinea(stdout, formateado)
    else:
      escribirLinea(stdout, formateado)
  else:
    escribirLinea(stdout, limpio)

  if busquedaWeb:
    let fuentes = extraerFuentes(respuestaBruta)
    if fuentes.len > 0:
      escribirLinea(stdout, "")
      escribirLinea(stdout, tr("Fuentes:", "Sources:"))
      for f in fuentes:
        escribirLinea(stdout, "- " & f)
    else:
      escribirLinea(stderr, tr(
        "[Aviso] El modelo respondió sin usar búsqueda web.",
        "[Note] Model answered without web search results."))
  texto

proc responderUnaVez(claveApi, modelo, sistema, rutaImagen, rutaSalida: string,
                     busquedaWeb: bool, datosStdin: string,
                     archivos, palabras: seq[string]): string =
  var remotos: seq[string]
  defer: borrarArchivosRemotos(claveApi, remotos)
  let partes = construirPartes(datosStdin, claveApi, archivos, palabras, remotos)
  let cuerpo = armarCuerpo(partes, busquedaWeb, sistema, generarImagen = rutaImagen.len > 0)
  let (respuestaBruta, _) = enviar(claveApi, modelo, cuerpo)
  if rutaImagen.len > 0:
    let img = extraerImagen(respuestaBruta)
    if img.datos.len > 0:
      try:
        writeFile(rutaImagen, img.datos)
      except CatchableError as e:
        fallar(tr("no se pudo guardar la imagen en ", "could not save image to ") & rutaImagen & ": " & e.msg)
      escribirLinea(stderr, tr("Imagen guardada en ", "Image saved to ") & rutaImagen & " (" & img.mime & ")")
      let (texto, _) = extraerTexto(respuestaBruta, enEs)
      if texto.len > 0:
        escribirLinea(stdout, limpiar(texto))
      return ""
    let (texto, motivo) = extraerTexto(respuestaBruta, enEs)
    if texto.len > 0:
      escribirLinea(stdout, limpiar(texto))
    fallar(tr("el modelo no devolvió ninguna imagen (", "model did not return an image (") & motivo & ")")
  result = mostrarRespuesta(respuestaBruta, busquedaWeb)
  if rutaSalida.len > 0:
    discard guardarArchivoSalida(rutaSalida, limpiar(result), abortarSiFalla = true)

proc leerBloqueHastaTriple(bloque: var seq[string]) =
  while true:
    escribirConsola(stdout, "... ")
    stdout.flushFile
    var sig = ""
    try:
      sig = leerLineaConsola()
    except EOFError, IOError:
      break
    let sigFin = sig.find("\"\"\"")
    if sigFin >= 0:
      let resto = sig[0 ..< sigFin] & sig[sigFin + 3 .. ^1]
      if resto.strip().len > 0:
        bloque.add resto
      break
    bloque.add sig

proc leerEntradaInteractiva(prompt: string): tuple[texto: string, eof: bool] =
  while true:
    escribirConsola(stdout, prompt)
    stdout.flushFile
    var linea = ""
    try:
      linea = leerLineaConsola()
    except EOFError, IOError:
      return ("", true)
    let rec = linea.strip()
    let posIni = rec.find("\"\"\"")
    if posIni >= 0:
      let antes = rec[0 ..< posIni]
      let despues = rec[posIni + 3 .. ^1]
      let posFin = despues.find("\"\"\"")
      if posFin >= 0:
        return ((antes & despues[0 ..< posFin] & despues[posFin + 3 .. ^1]).strip(), false)
      var bloque: seq[string]
      if (antes & despues).strip().len > 0:
        bloque.add (antes & despues).strip(leading = false, trailing = true)
      leerBloqueHastaTriple(bloque)
      return (bloque.join("\n").strip(), false)
    var lineas = @[linea]
    while hayMasEntradaStdin():
      try:
        lineas.add leerLineaConsola()
      except EOFError, IOError:
        break
    let cola = drenarParcialTTY()
    if cola.len > 0:
      let sinCr = cola.replace("\r\n", "\n").replace("\r", "\n")
      let partes =
        if sinCr.endsWith("\n"): sinCr[0 ..< ^1].split('\n')
        else: sinCr.split('\n')
      for p in partes:
        lineas.add p
    if lineas.len > 1:
      let unido = lineas.join("\n").strip()
      if unido.len == 0:
        continue
      escribirLinea(stdout, "")
      escribirLinea(stdout, tr(
        "[Pegado multilínea: " & $lineas.len & " líneas]",
        "[Multi-line paste: " & $lineas.len & " lines]"))
      var volverMenu = false
      while true:
        escribirConsola(stdout, tr(
          "¿Qué haces? [Enter=Enviar / e=Añadir más / n=Cancelar]: ",
          "Action? [Enter=Send / e=Add more / n=Cancel]: "))
        stdout.flushFile
        var resp = ""
        try:
          resp = leerLineaConsola().strip().toLowerAscii()
        except EOFError, IOError:
          return ("", true)
        if resp == "" or resp in ["s", "si", "sí", "y", "yes"]:
          return (unido, false)
        if resp in ["e", "editar", "a", "edit"]:
          var bloque = @[unido]
          escribirLinea(stdout, tr(
            "Añade más líneas debajo (cierra con \"\"\" en una línea):",
            "Add more lines below (close with \"\"\" on a line):"))
          leerBloqueHastaTriple(bloque)
          return (bloque.join("\n").strip(), false)
        if resp in ["n", "no", "c", "cancel", "cancelar"]:
          escribirLinea(stdout, tr("Cancelado.", "Cancelled."))
          volverMenu = true
          break
        escribirLinea(stdout, tr(
          "Opción no válida. Pulsa Enter, e o n.",
          "Invalid option. Press Enter, e, or n."))
      if volverMenu:
        continue
    if rec.len == 0:
      continue
    return (rec, false)

proc ejecutarChat(claveApi, modeloInicial, sistema, rutaSalida: string,
                  busquedaWeb: bool, partesIniciales: seq[string],
                  textoInicial: string) =
  var turnos: seq[Turno]
  var historial: seq[string]
  var modeloActual = modeloInicial
  var webActiva = busquedaWeb
  var remotosChat: seq[string]
  var totalAdj = 0
  var pendientesAdj: seq[string]
  var pendientesNombres: seq[string]
  defer: borrarArchivosRemotos(claveApi, remotosChat)
  escribirLinea(stdout, "gemi-cli " & versionApp & " [" & modeloActual & "]" & tr(
    " — chat en memoria (/help comandos, \"\"\" multilínea, /save guardar, exit salir)",
    " — in-memory chat (/help commands, \"\"\" multi-line, /save export, exit quit)"))
  if partesIniciales.len > 0:
    turnos.add ("user", partesIniciales)
    let cuerpo = armarCuerpoChat(turnos, webActiva, sistema)
    try:
      let (resp, usado) = enviar(claveApi, modeloActual, cuerpo)
      modeloActual = usado
      let texto = mostrarRespuesta(resp, webActiva)
      turnos.add ("model", @[parteTexto(texto)])
      if textoInicial.len > 0:
        historial.add "## " & tr("Tú", "You") & "\n" & textoInicial & "\n\n## Gemini\n" & limpiar(texto) & "\n"
      else:
        historial.add "## Gemini\n" & limpiar(texto) & "\n"
      escribirLinea(stdout, "")
    except GemiError as e:
      escribirLinea(stderr, "Error: " & limpiar(e.msg))
      discard turnos.pop()

  while true:
    let (entrada, eof) = leerEntradaInteractiva(tr("Tú: ", "You: "))
    if eof:
      break
    if entrada.len == 0:
      continue
    let entradaMin = entrada.toLowerAscii()
    if entradaMin in ["exit", "quit", "salir", "--exit", "--quit"]:
      break
    if entradaMin in ["/help", "/?", "/ayuda"]:
      escribirLinea(stdout, tr(
        "Comandos: /model [nombre] | /web | /file <ruta> | /clear | /save [ruta] | exit",
        "Commands: /model [name] | /web | /file <path> | /clear | /save [path] | exit"))
      continue
    if entradaMin in ["/web", "/w"]:
      webActiva = not webActiva
      escribirLinea(stderr, tr("Búsqueda web: ", "Web search: ") &
        (if webActiva: tr("activada", "enabled") else: tr("desactivada", "disabled")))
      continue
    if entradaMin in ["/clear", "/limpiar"]:
      borrarArchivosRemotos(claveApi, remotosChat)
      remotosChat.setLen(0)
      turnos.setLen(0)
      historial.setLen(0)
      pendientesAdj.setLen(0)
      pendientesNombres.setLen(0)
      totalAdj = 0
      escribirLinea(stderr, tr("Conversación reiniciada.", "Conversation cleared."))
      continue
    if entradaMin == "/model" or entradaMin == "/m" or
       entradaMin.startsWith("/model ") or entradaMin.startsWith("/m "):
      let arg =
        if entradaMin.startsWith("/model"): entrada[6 .. ^1].strip()
        else: entrada[2 .. ^1].strip()
      if arg.len > 0:
        if modeloValido(arg):
          modeloActual = arg
          escribirLinea(stderr, tr("Modelo activo: ", "Active model: ") & modeloActual)
        else:
          escribirLinea(stderr, tr("Error: nombre de modelo no válido", "Error: invalid model name"))
      else:
        let nuevo = elegirModelo("", tr("Elige modelo para el chat:", "Choose chat model:"))
        if nuevo.len > 0:
          modeloActual = nuevo
          escribirLinea(stderr, tr("Modelo activo: ", "Active model: ") & modeloActual)
      continue
    if entradaMin == "/file" or entradaMin == "/f" or
       entradaMin.startsWith("/file ") or entradaMin.startsWith("/f "):
      let arg =
        (if entradaMin.startsWith("/file"): entrada[5 .. ^1] else: entrada[2 .. ^1]).strip(chars = {' ', '\t', '"', '\''})
      if arg.len == 0:
        escribirLinea(stderr, tr("Uso: /file <ruta>", "Usage: /file <path>"))
      else:
        try:
          let parte = cargarArchivo(arg, claveApi, totalAdj, remotosChat)
          let nomCorto = nombreAdjuntoCorto(arg)
          pendientesAdj.add parte
          pendientesNombres.add nomCorto
          escribirLinea(stderr, tr("Adjunto listo para tu próximo mensaje: ", "Attachment queued for next message: ") & nomCorto)
        except GemiError as e:
          escribirLinea(stderr, "Error: " & limpiar(e.msg))
      continue
    if entradaMin == "/save" or entradaMin == "/guardar" or
       entradaMin.startsWith("/save ") or entradaMin.startsWith("/guardar "):
      if historial.len == 0:
        escribirLinea(stderr, tr("Aún no hay respuestas para guardar.", "No responses to save yet."))
        continue
      let arg = if entradaMin.startsWith("/guardar"): entrada[8 .. ^1].strip() else: entrada[5 .. ^1].strip()
      let dest = pedirRutaGuardar(arg)
      if dest.len > 0:
        discard guardarArchivoSalida(dest, historial.join("\n"))
      continue
    var partes = pendientesAdj
    partes.add parteTexto(entrada)
    let nombresUsados = pendientesNombres
    let adjBackup = pendientesAdj
    pendientesAdj.setLen(0)
    pendientesNombres.setLen(0)
    turnos.add ("user", partes)
    let cuerpo = armarCuerpoChat(turnos, webActiva, sistema)
    try:
      let (resp, usado) = enviar(claveApi, modeloActual, cuerpo)
      modeloActual = usado
      let texto = mostrarRespuesta(resp, webActiva)
      turnos.add ("model", @[parteTexto(texto)])
      var textoHist = entrada
      if nombresUsados.len > 0:
        var pref = ""
        for n in nombresUsados:
          pref.add "[" & tr("Adjunto: ", "Attached: ") & n & "]\n"
        textoHist = pref & textoHist
      historial.add "## " & tr("Tú", "You") & "\n" & textoHist & "\n\n## Gemini\n" & limpiar(texto) & "\n"
      escribirLinea(stdout, "")
    except GemiError as e:
      escribirLinea(stderr, "Error: " & limpiar(e.msg))
      discard turnos.pop()
      pendientesAdj = adjBackup
      pendientesNombres = nombresUsados
      if nombresUsados.len > 0:
        escribirLinea(stderr, tr("Adjunto(s) conservado(s) para reintentar.", "Attachment(s) kept for retry."))
  if rutaSalida.len > 0 and historial.len > 0:
    discard guardarArchivoSalida(rutaSalida, historial.join("\n"), abortarSiFalla = true)

proc main() =
  var modelo, nuevoModelo, sistema, rutaImagen, rutaSalida: string
  var configurarClave = false
  var busquedaWeb = false
  var interactivo = false
  var mostrarVersion = false
  var pedirModelo = false
  var modeloManual = false
  var pedirSalidaAlFinal = false
  var archivos, palabras: seq[string]
  let (optsCrudas, literales) = separarArgs(commandLineParams())
  let opts = normalizarOpcionesM(optsCrudas)
  var p = initOptParser(opts,
    shortNoVal = {'h', 'v', 'w', 'c', 'i'},
    longNoVal = @["help", "version", "set-key", "web", "credits", "c", "models", "interactive"],
    mode = LaxMode)
  for tipo, clave, val in p.getopt():
    case tipo
    of cmdArgument:
      palabras.add clave
    of cmdShortOption, cmdLongOption:
      case clave
      of "i", "interactive":
        if val.len > 0: fallar(tr("-i no recibe argumentos", "-i does not take an argument"))
        interactivo = true
      of "s", "system":
        if val.len == 0: fallar(tr("-s necesita una instrucción", "-s requires a system instruction"))
        sistema = val
      of "img":
        if val.len == 0: fallar(tr("--img necesita una ruta de archivo", "--img requires an output file path"))
        rutaImagen = val
      of "o", "out":
        if val.len == 0: fallar(tr("-o necesita una ruta de archivo", "-o requires an output file path"))
        rutaSalida = val
      of "f", "file":
        if val.len == 0: fallar(tr("-f necesita un archivo", "-f requires a file"))
        archivos.add val
      of "m", "model":
        modeloManual = true
        if val.len == 0:
          pedirModelo = true
        else:
          modelo = val
      of "models":
        mostrarModelos(modeloActivo(modelo))
        quit 0
      of "w", "web":
        if val.len > 0: fallar(tr("-w no recibe argumentos", "-w does not take an argument"))
        busquedaWeb = true
      of "set-key":
        if val.len > 0:
          fallar(tr(
            "no pases la clave en el comando (queda en el historial); usa 'gemi --set-key' a secas",
            "do not pass the key on the command line (leaks in shell history); run 'gemi --set-key'"))
        configurarClave = true
      of "set-model":
        if val.len == 0:
          if isatty(stdin) and isatty(stderr):
            nuevoModelo = elegirModelo("", tr("Elige el modelo por defecto:", "Choose default model:"))
            if nuevoModelo.len == 0: quit 0
          else:
            fallar(tr("--set-model necesita un nombre de modelo", "--set-model requires a model name"))
        else:
          if not modeloValido(val): fallar(tr("nombre de modelo no válido", "invalid model name"))
          nuevoModelo = val
      of "v", "version":
        mostrarVersion = true
      of "c", "credits":
        mostrarCreditos()
        quit 0
      of "h", "help":
        escribirLinea(stdout, usoTexto())
        quit 0
      else:
        fallar(tr("opción desconocida: ", "unknown option: ") & clave)
    of cmdEnd:
      discard

  avisarPermisos(rutaConfigActiva())

  if mostrarVersion:
    mostrarVersionTexto(modelo)
    quit 0

  for lit in literales:
    palabras.add lit

  if not interactivo:
    pedirSalidaAlFinal = extraerAtajoGuardar(palabras, rutaSalida)

  var datosStdin = ""
  if not isatty(stdin):
    datosStdin = leerStdin()
    if interactivo or pedirModelo:
      discard reabrirTerminalEntrada()

  if nuevoModelo.len > 0:
    let destino = rutaConfigActiva()
    guardarConfig(destino, "GEMINI_MODEL", nuevoModelo)
    escribirLinea(stderr, tr("Modelo por defecto guardado (", "Default model saved (") &
      nuevoModelo & tr(") en ", ") to ") & destino)

  if configurarClave:
    discard pedirYGuardarClave(esPrimeraVez = false)

  if (nuevoModelo.len > 0 or configurarClave) and not interactivo and
     datosStdin.len == 0 and archivos.len == 0 and palabras.len == 0:
    quit 0

  if pedirModelo:
    if isatty(stdin) and isatty(stderr):
      modelo = elegirModelo("", tr("Elige un modelo para esta consulta:", "Choose a model for this query:"))
      if modelo.len == 0: quit 0
    else:
      fallar(tr("-m necesita un modelo", "-m requires a model"))

  if interactivo:
    if not isatty(stdin):
      fallar(tr("-i requiere una terminal interactiva", "-i requires an interactive terminal"))
    var claveApi = valor("GEMINI_API_KEY")
    if claveApi.len == 0:
      claveApi = pedirYGuardarClave(esPrimeraVez = true)
    modelo = modeloActivo(modelo)
    if not modeloValido(modelo):
      fallar(tr("nombre de modelo no válido", "invalid model name"))
    var remotos: seq[string]
    defer: borrarArchivosRemotos(claveApi, remotos)
    let partesIni = construirPartes(datosStdin, claveApi, archivos, palabras, remotos)
    var resumenIni = palabras.join(" ")
    if archivos.len > 0:
      var pref = ""
      for a in archivos:
        pref.add "[" & tr("Adjunto: ", "Attached: ") & nombreAdjuntoCorto(a) & "]\n"
      resumenIni = pref & resumenIni
    if datosStdin.len > 0:
      let bloquePipe = tr("### Entrada (stdin)\n", "### Input (stdin)\n") & datosStdin
      resumenIni = if resumenIni.len > 0: bloquePipe & "\n\n" & resumenIni else: bloquePipe
    ejecutarChat(claveApi, modelo, sistema, rutaSalida, busquedaWeb, partesIni, resumenIni)
    return

  if datosStdin.len == 0 and archivos.len == 0 and palabras.len == 0 and
     modeloManual and not interactivo and rutaImagen.len == 0 and isatty(stdin):
    let modActual = modeloActivo(modelo)
    let (entrada, eof) = leerEntradaInteractiva(tr(
      "Pregunta para " & modActual & " (o 'exit' para salir): ",
      "Prompt for " & modActual & " (or 'exit' to quit): "))
    if eof or entrada.len == 0 or entrada.toLowerAscii() in ["exit", "quit", "salir"]:
      quit 0
    palabras.add entrada

  if datosStdin.len == 0 and archivos.len == 0 and palabras.len == 0:
    when defined(windows):
      if consolaPropia() and isatty(stdin):
        esperarAlSalir = true
        var historialWin: seq[string]
        escribirLinea(stdout, "gemi-cli " & versionApp & tr(
          " (--help comandos, \"\"\" multilínea, /save guardar, exit salir)",
          " (--help commands, \"\"\" multi-line, /save export, exit quit)"))
        while true:
          let (entrada, eof) = leerEntradaInteractiva(tr(
            "¿Qué le quieres preguntar a Gemini? ",
            "What would you like to ask Gemini? "))
          if eof or entrada.toLowerAscii() in ["exit", "quit", "salir", "--exit", "--quit"]:
            quit 0
          if entrada.len == 0:
            continue
          let entradaMin = entrada.toLowerAscii()
          if entradaMin == "/save" or entradaMin == "/guardar" or
             entradaMin.startsWith("/save ") or entradaMin.startsWith("/guardar "):
            if historialWin.len == 0:
              escribirLinea(stderr, tr("Aún no hay respuestas para guardar.", "No responses to save yet."))
              continue
            let arg = if entradaMin.startsWith("/guardar"): entrada[8 .. ^1].strip() else: entrada[5 .. ^1].strip()
            let dest = pedirRutaGuardar(arg)
            if dest.len > 0:
              discard guardarArchivoSalida(dest, historialWin.join("\n"))
            continue
          case entrada
          of "--help", "-h", "--comandos":
            escribirLinea(stdout, "")
            escribirLinea(stdout, usoTexto())
            escribirLinea(stdout, "")
          of "--version", "-v":
            mostrarVersionTexto(modelo)
          of "--models":
            mostrarModelos(modeloActivo(modelo))
          of "-i", "--interactive":
            var claveApi = valor("GEMINI_API_KEY")
            if claveApi.len == 0:
              claveApi = pedirYGuardarClave(esPrimeraVez = true)
            let modActual = modeloActivo(modelo)
            if not modeloValido(modActual):
              fallar(tr("nombre de modelo no válido", "invalid model name"))
            ejecutarChat(claveApi, modActual, sistema, rutaSalida, busquedaWeb, @[], "")
            quit 0
          of "--credits", "-c":
            mostrarCreditos()
          of "--set-key":
            discard pedirYGuardarClave(esPrimeraVez = false)
          of "--set-model":
            let m = elegirModelo("", tr("Elige el modelo por defecto:", "Choose default model:"))
            if m.len > 0:
              let destino = rutaConfigActiva()
              guardarConfig(destino, "GEMINI_MODEL", m)
              escribirLinea(stderr, tr("Modelo por defecto guardado (", "Default model saved (") &
                m & tr(") en ", ") to ") & destino)
          else:
            if entrada.startsWith("--set-model "):
              let m = entrada[12 .. ^1].strip()
              if not modeloValido(m):
                escribirLinea(stderr, tr("Error: nombre de modelo no válido", "Error: invalid model name"))
              else:
                let destino = rutaConfigActiva()
                guardarConfig(destino, "GEMINI_MODEL", m)
                escribirLinea(stderr, tr("Modelo por defecto guardado (", "Default model saved (") &
                  m & tr(") en ", ") to ") & destino)
            else:
              try:
                var claveApi = valor("GEMINI_API_KEY")
                if claveApi.len == 0:
                  claveApi = pedirYGuardarClave(esPrimeraVez = true)
                let modActual = modeloActivo(modelo)
                if not modeloValido(modActual):
                  fallar(tr("nombre de modelo no válido", "invalid model name"))
                let respTxt = responderUnaVez(claveApi, modActual, sistema, "", "", busquedaWeb, "", @[], @[entrada])
                if respTxt.len > 0:
                  historialWin.add "## " & tr("Tú", "You") & "\n" & entrada & "\n\n## Gemini\n" & limpiar(respTxt) & "\n"
              except GemiError as e:
                escribirLinea(stderr, "Error: " & limpiar(e.msg))
              escribirLinea(stdout, "")
    if datosStdin.len == 0 and archivos.len == 0 and palabras.len == 0:
      escribirLinea(stderr, usoTexto())
      quit 1

  var claveApi = valor("GEMINI_API_KEY")
  if claveApi.len == 0:
    claveApi = pedirYGuardarClave(esPrimeraVez = true)

  if modelo.len == 0 and rutaImagen.len > 0:
    modelo = modeloImagenPorDefecto
  else:
    modelo = modeloActivo(modelo)
  if not modeloValido(modelo):
    fallar(tr("nombre de modelo no válido", "invalid model name"))

  let resp = responderUnaVez(claveApi, modelo, sistema, rutaImagen, rutaSalida, busquedaWeb, datosStdin, archivos, palabras)
  if pedirSalidaAlFinal and rutaSalida.len == 0 and resp.len > 0:
    let dest = if isatty(stdin): pedirRutaGuardar("") else: "gemi-chat.md"
    if dest.len > 0:
      discard guardarArchivoSalida(dest, limpiar(resp), abortarSiFalla = true)

try:
  main()
except GemiError as e:
  estado("")
  escribirLinea(stderr, "Error: " & limpiar(e.msg))
  when defined(windows):
    if esperarAlSalir:
      escribirLinea(stderr, "")
      escribirConsola(stderr, tr("Pulsa Enter para salir...", "Press Enter to exit..."))
      try:
        discard leerLineaConsola()
      except EOFError, IOError:
        discard
  quit 1
