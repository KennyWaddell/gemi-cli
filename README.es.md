# Gemi-CLI

<p align="center">
  <b><a href="README.md">English Version</a></b> • <b>Español</b>
</p>

> **Cliente de Terminal Ultraligero para la API de Gemini (Linux y Windows)**  
> Compilado de forma nativa en Nim sin dependencias externas de paquetes. Pensado para equipos de bajos recursos (Intel Celeron, Atom, laptops antiguas y PCs con 2 GB de RAM).
> *Disponible para Linux y Windows (7 SP1, 8.1, 10 LTSB/LTSC y 11).*

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Platform: Linux & Windows](https://img.shields.io/badge/Platform-Linux%20%7C%20Windows-blue.svg)](#requisitos)
[![Language: Nim 2.x](https://img.shields.io/badge/Built%20with-Nim%202.x-yellow.svg)](#compilación-desde-el-código-fuente)

<p align="center">
  <img src="assets/gemi-linux.png" alt="Gemi-CLI en antiX Linux" width="750">
</p>
<p align="center">
  <img src="assets/gemi-win7.png" alt="Gemi-CLI funcionando de forma nativa en Windows 7 SP1 (800 MB RAM)" width="750">
</p>

---

## El Problema que Resuelve

Abrir la interfaz web de Gemini en un navegador moderno consume entre **600 MB y 900 MB de RAM** en una sola pestaña, y el cliente oficial `@google/gemini-cli` requiere **Node.js 20+**, dejando fuera sistemas antiguos y penalizando el arranque en discos duros mecánicos (HDD).

**Gemi-CLI (`gemi`)** es un único ejecutable compilado a código máquina nativo:
- **Peso del binario:** ~349 KB en Linux.
- **Consumo real de RAM:** ~10.1 MB en consultas de texto (~25.7 MB adjuntando una imagen PNG de 7 MB).
- **Arranque instantáneo:** sin máquinas virtuales, sin Node.js y sin Python.
- **Tuberías UNIX y soporte multimodal:** recibe texto por argumentos, `stdin` (`cat`, `git diff`, logs) y adjuntos con `-f` (código fuente, texto, `PNG`, `JPG`, `WEBP`, `PDF` y audio/vídeo).

| Métrica (medida en Intel Celeron N2805, 2 GB DDR3, antiX Linux) | Gemini en Navegador Web | `gemini-cli` (Node.js) | **Gemi-CLI (`gemi`)** |
| :--- | :--- | :--- | :--- |
| **Tamaño en disco** | > 300 MB (Navegador) | > 120 MB (Runtime Node + deps) | **~349 KB** |
| **Consumo de RAM (consulta de texto)** | 600 MB - 900 MB | 80 MB - 160 MB | **~10.1 MB** |
| **Dependencias de runtime** | Navegador moderno | Node.js 20+ | **Ninguna (solo libc + OpenSSL)** |
| **Privacidad** | Cookies y telemetría web | Telemetría configurable | **Cero telemetría (API REST directa)** |

---

## Características Principales

- **Configuración segura en el primer uso (*First-run setup*):** si aún no tienes configurada tu clave de [Google AI Studio](https://aistudio.google.com/apikey), `gemi` te la solicita con entrada oculta en consola (sin dejar rastro en el historial) y la guarda en `~/.config/gemi-cli/config` con permisos `0600` en Linux, o cifrada con **Windows DPAPI** (`CryptProtectData`) en `%APPDATA%\gemi-cli\config` en Windows.
- **Soporte nativo en Windows 7+:** entrada/salida de consola en UTF-16 (`WriteConsoleW` / `ReadConsoleW`), detección automática del idioma del sistema, `cacert.pem` + OpenSSL 1.1.1k incluidos y prompt interactivo al abrir con doble clic desde el Explorador.
- **Chat multi-turno opcional (`-i`) e instrucción de sistema (`-s`):** usa `gemi -i` para conversar en varios turnos manteniendo el contexto solo en RAM (sin guardar nada en disco), con bloques `"""`, detección automática de pegado multilínea (`Enter` para enviar, `e` para añadir texto, `n` para cancelar) y `-s "..."` para fijar una `systemInstruction`.
- **Adjuntos multimodales y File API (`-f`):** adjunta código/texto (hasta 1 MB) o `PNG`, `JPG`, `WEBP`, `PDF` (hasta 8 MB inline), y sube automáticamente en bloques de 1 MB PDFs pesados (`> 8 MB` hasta `100 MB`) y audio/vídeo (`MP3`, `WAV`, `OGG`, `M4A`, `FLAC`, `MP4`, `WEBM`) mediante la File API (borrado remoto automático al terminar).
- **Selector de modelos y respaldo ante `503`/`429`:** ejecuta `gemi --models` (o `-m` / `--set-model` sin nombre) para elegir entre 5 modelos ligeros recomendados (`gemini-3.5-flash-lite`, `gemini-3.1-flash-lite`, `gemini-3.8-flash`, `gemma-4-31b-it`, `gemma-4-26b-a4b-it`); si un modelo se satura (`503`/`429`), te ofrece reintentar con otro al instante.
- **Generación de imágenes (`--img`):** opción `--img salida.png "prompt"` usando `gemini-3.1-flash-image` (requiere cuota/facturación para modelos `*-image` en AI Studio).
- **Formato limpio en terminal:** ajusta automáticamente el texto al ancho de tu ventana sin cortar palabras por la mitad, alinea listas, simplifica fórmulas LaTeX simples para lectura en terminal y respeta intactos los bloques de código y las redirecciones a archivos (`>`).
- **Búsqueda web en tiempo real opcional (`-w` / `--web`):** conecta la consulta a Google Search Grounding cuando necesitas datos actuales e imprime las fuentes/URLs al final (o avisa si respondió sin búsqueda), manteniéndolo apagado por defecto para cuidar tu velocidad y tu cuota diaria.
- **Interfaz bilingüe automática:** detecta `LC_ALL` / `LC_MESSAGES` / `LANG` para mostrar ayuda, avisos y errores en español o en inglés por defecto.
- **Tolerancia a fallos de red:** reintentos automáticos ante saturación temporal del servidor (`HTTP 429`, `500`, `503`) y corte limpio a los 60 segundos si un modelo no responde.
- **Seguridad defensiva:** autenticación exclusiva por cabecera HTTP (`x-goog-api-key`), redirecciones desactivadas (`maxRedirects = 0`), validación estricta de certificados TLS y filtrado de secuencias de escape ANSI.

---

## Instalación en Linux

No modifica `.bashrc`, `/etc` ni configuraciones previas del sistema; únicamente instala el ejecutable en `~/.local/bin/gemi`.

### Requisitos
- `openssl` (`libssl.so.3` o `libssl.so.1.1`, preinstalado en casi cualquier distribución Linux).
- Compilador **Nim 2.x** y `gcc` (solo si compilas desde el código fuente).

```bash
git clone https://github.com/KennyWaddell/gemi-cli.git
cd gemi-cli
chmod +x build.sh install.sh uninstall.sh
./install.sh
```

Para desinstalar:
```bash
./uninstall.sh
```

---

## Instalación en Windows (Portable)

Probado de forma nativa en **Windows 7 SP1** (sin capas de compatibilidad) y compatible con **Windows 8.1, 10 (LTSB/LTSC) y 11**.

1. Descarga `gemi-cli-v1.1.1-win64.zip` desde [GitHub Releases](https://github.com/KennyWaddell/gemi-cli/releases) y verifica su suma con `SHA256.txt`.
2. Descomprime la carpeta `Gemi-CLI Windows` (mantén juntos `gemi.exe`, `cacert.pem`, `libcrypto-1_1-x64.dll` y `libssl-1_1-x64.dll`).
3. **Haz doble clic en `gemi.exe`** para preguntar directamente (acepta `--help`, `--set-key`, `--set-model` y `exit`/`salir` para cerrar), **o** abre `cmd.exe` / PowerShell:
   ```cmd
   systeminfo | gemi "Analiza este hardware y dime qué tal es mi PC"
   ```
   *(Opcional: ejecuta `install.bat` para añadir la carpeta al `PATH` de tu usuario sin permisos de administrador y poder usar `gemi` desde cualquier terminal.)*

---

## Uso Rápido

```bash
# Consulta directa (en la primera ejecución te pedirá pegar tu API key de forma oculta)
gemi "Explica en dos líneas qué es una llamada al sistema (syscall)"

# Analizar salida de comandos por tubería (pipe)
uname -a | gemi "¿Qué arquitectura y kernel tengo?"
git diff | gemi "Revisa si hay algún bug en estos cambios"

# Adjuntar código, imágenes o PDFs (puedes repetir -f varias veces)
gemi -f main.c "¿Hay alguna fuga de memoria en este archivo?"
gemi -f captura_error.png "¿Qué significa este error y cómo lo corrijo?"
gemi -f manual.pdf "Resume los puntos clave en 5 viñetas"

# Consulta con acceso a Internet en tiempo real (Google Search)
gemi -w "¿Cuál es la última versión estable del kernel Linux publicada hoy?"

# Elegir otro modelo de Gemini
gemi -m gemini-2.5-flash "Hola"

# Preguntas que empiezan con guion (usar --)
gemi -- "-O2 vs -O3 en gcc"

# Cambiar o actualizar tu API key guardada
gemi --set-key
```

Para fijar un modelo distinto de forma permanente sin escribir `-m` cada vez, ejecuta `gemi --set-model nombre_del_modelo`. Puedes verificar qué modelo está activo en cualquier momento con `gemi -v`.

### Recetas Prácticas (Tuberías y Comandos)

¿Por qué usar `gemi` con tuberías (`|`) en vez del navegador? Porque envías la salida de cualquier comando al instante sin copiar y pegar:

```bash
# 1. Windows: analizar tu PC y guardar un informe limpio en .txt (CRLF)
systeminfo | gemi -o informe-pc.txt "Analiza este hardware y dime qué tal es"

# 2. Linux: revisar cambios sin commitear con un rol estricto
git diff | gemi -s "Lista solo bugs reales o riesgos, máximo 5 puntos" "Revisa"

# 3. Transcribir una nota de voz o resumir un PDF pesado (>8 MB vía File API)
gemi -f nota_voz.ogg "Transcribe y resume los puntos clave"

# 4. Abrir un chat en memoria y guardarlo al terminar con /save
gemi -i -s "Explica paso a paso con respuestas cortas"
```

---

## Opciones de Línea de Comandos

| Opción | Descripción |
| :--- | :--- |
| `-i`, `--interactive` | Inicia un chat multi-turno en memoria (sin historial en disco). |
| `-s`, `--system <regla>` | Fija una instrucción de sistema (`systemInstruction`) para el modelo. |
| `-w`, `--web` | Activa búsqueda en vivo con Google Search Grounding para datos actuales. |
| `-m`, `--model <id>` | Usa otro modelo (si omites `<id>` en terminal interactiva abre el selector de 5 modelos). |
| `--models` | Muestra los 5 modelos ligeros recomendados e indica cuál está activo. |
| `-f`, `--file <ruta>` | Adjunta texto (`<=1 MB`), `PNG`/`JPG`/`WEBP`/`PDF` (`<=8 MB` inline), o PDFs pesados (`<=100 MB`) y audio/vídeo (`MP3`, `WAV`, `OGG`, `M4A`, `FLAC`, `MP4`, `WEBM`) por bloques vía File API. |
| `-o`, `--out <ruta>` | Guarda la respuesta (o charla `-i`) en `.md` o `.txt` CRLF para Windows (en la carpeta actual o ruta indicada). |
| `--img <ruta>` | Genera una imagen (`PNG`/`JPG`/`WEBP`) con `gemini-3.1-flash-image` (requiere cuota `*-image`). |
| `--set-key` | Solicita y guarda tu `GEMINI_API_KEY` con entrada oculta (`0600` en Linux, DPAPI en Windows). |
| `--set-model <id>` | Cambia y guarda de forma permanente tu modelo por defecto en `config`. |
| `-v`, `--version` | Muestra la versión instalada y el modelo activo actual. |
| `-c`, `--credits` | Muestra los créditos de autoría, licencia y URL del repositorio. |
| `-h`, `--help` | Muestra la ayuda rápida y el orden de prioridad de configuración. |
| `--` | Trata todo lo que sigue como texto literal (útil si tu pregunta empieza con `-`). |

---

## Alcance y Limitaciones Conocidas

Para mantener el ejecutable en ~349 KB, sin dependencias externas y apto para PCs con 2 GB de RAM, Gemi-CLI aplica decisiones de diseño deliberadas:

- **Modelo BYOK (*Bring Your Own Key*):** no incluye claves preconfiguradas. Requiere tu propia clave gratuita o de pago de [Google AI Studio](https://aistudio.google.com/apikey) y está sujeto a los límites de peticiones (RPM/RPD) de tu proyecto en Google Cloud.
- **Sin historial en disco (modo `-i` opcional en RAM):** las consultas normales son independientes; `-i` conserva los turnos solo en memoria durante la sesión y nunca guarda historiales en disco.
- **Respuesta completa (sin *streaming* token a token):** utiliza el cliente HTTPS estándar de Nim (`std/httpclient`), por lo que imprime la respuesta formateada una vez recibida completa.
- **Límites estrictos de memoria:** hasta `1 MB` para texto/tuberías (`stdin`), `8 MB` por imagen o PDF inline (`16 MB` combinados), y hasta `100 MB` para PDFs pesados o audio/vídeo subidos en bloques de `1 MB` vía File API para evitar desbordamientos de RAM en equipos de 2 GB.
- **Generación de imágenes (`--img`):** actualmente la capa gratuita de Google AI Studio tiene cuota `0` en modelos `*-image`, por lo que `--img` requiere una API key con facturación activa y queda listo por si Google habilita cuota gratuita más adelante.

---

## Compilación desde el Código Fuente

```bash
./build.sh          # Compila el binario de Linux (./gemi)
./build.sh test     # Ejecuta la suite de pruebas unitarias y de pipe
./build.sh win      # Compilación cruzada a Windows x86_64 (windows/gemi.exe, requiere mingw-w64)
```

---

## Créditos

Hecho por **Kenny Waddell**.

## Licencia

Distribuido bajo la licencia **GNU GPLv3**. Consulta el archivo [LICENSE](LICENSE) para más detalles.
