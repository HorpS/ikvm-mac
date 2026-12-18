"""Rebuild the embedded x86_64 Retina fix agent for the macOS launcher window."""
import base64
import gzip
from pathlib import Path
import subprocess
import tempfile
import textwrap

NATIVE = Path(__file__).resolve().parent
INSTALLER = NATIVE.parent / "Install-KVM.command"
BEGIN = "# BEGIN GENERATED RETINA FIX"
END = "# END GENERATED RETINA FIX"

with tempfile.TemporaryDirectory() as folder:
    library = Path(folder) / "retina-fix.dylib"
    subprocess.run([
        "clang", "-arch", "x86_64", "-mmacosx-version-min=10.15", "-dynamiclib",
        "-Os", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden", "-fobjc-arc",
        "-framework", "Foundation",
        "-Wl,-install_name,@rpath/kvmfuse-retina-fix.dylib", "-o", str(library),
        str(NATIVE / "retina_fix.m"),
    ], check=True)
    encoded = base64.b64encode(gzip.compress(library.read_bytes(), mtime=0)).decode()

script = INSTALLER.read_text()
start = script.index(BEGIN) + len(BEGIN)
end = script.index(END, start)
payload = "\n".join([
    "  base64 -D <<'RETINA_FIX' | gzip -dc > \"$stage/Contents/Resources/retina-fix.dylib\"",
    textwrap.fill(encoded, 76),
    "RETINA_FIX",
])
INSTALLER.write_text(script[:start] + "\n" + payload + "\n" + script[end:])
