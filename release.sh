#!/bin/sh
set -eu
cd "$(dirname "$0")"

VERSION=$(sed -n 's/^[[:space:]]*versionApp = "\([^"]*\)"/\1/p' src/gemi.nim | head -n 1)
if [ -z "$VERSION" ]; then
  echo "Error: no se pudo leer versionApp de src/gemi.nim" >&2
  exit 1
fi

./build.sh test
./build.sh
./build.sh win

ZIP="gemi-cli-v${VERSION}-win64.zip"
python3 - "$ZIP" <<'PY'
import os, sys, zipfile, hashlib

zip_name = sys.argv[1]
win_dir = "windows"
files = [
    "install.bat",
    "README.txt",
    "libssl-1_1-x64.dll",
    "libcrypto-1_1-x64.dll",
    "cacert.pem",
    "gemi.exe",
]
with zipfile.ZipFile(zip_name, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
    d = zipfile.ZipInfo("Gemi-CLI Windows/")
    d.external_attr = (0o40755 << 16) | 0x10
    zf.writestr(d, b"")
    for fname in files:
        zf.write(os.path.join(win_dir, fname), arcname=f"Gemi-CLI Windows/{fname}")

h = hashlib.sha256()
with open(zip_name, "rb") as f:
    for chunk in iter(lambda: f.read(65536), b""):
        h.update(chunk)
digest = h.hexdigest()
with open("SHA256.txt", "w") as f:
    f.write(f"{digest}  {zip_name}\n")
PY

unzip -t "$ZIP" >/dev/null
sha256sum -c SHA256.txt
echo "Release lista: ./gemi, ./windows/gemi.exe, ./$ZIP y ./SHA256.txt"
