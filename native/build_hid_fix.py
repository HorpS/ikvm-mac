"""Rebuild the embedded x86_64 Java agent with the macOS command line tools."""
import base64
import gzip
from pathlib import Path
import subprocess
import tempfile
import textwrap

NATIVE = Path(__file__).resolve().parent
INSTALLER = NATIVE.parent / "Install-KVM.command"
BEGIN = "# BEGIN GENERATED HID FIX"
END = "# END GENERATED HID FIX"

with tempfile.TemporaryDirectory() as folder:
    library = Path(folder) / "hid-fix.dylib"
    subprocess.run([
        "clang", "-arch", "x86_64", "-mmacosx-version-min=10.15", "-dynamiclib",
        "-Os", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden",
        "-framework", "IOKit", "-framework", "CoreFoundation",
        "-Wl,-install_name,@rpath/ikvm-hid-fix.dylib", "-o", str(library),
        str(NATIVE / "hid_fix.c"),
    ], check=True)
    encoded = base64.b64encode(gzip.compress(library.read_bytes(), mtime=0)).decode()

script = INSTALLER.read_text()
start = script.index(BEGIN) + len(BEGIN)
end = script.index(END, start)
payload = "\n".join([
    "base64 -D <<'HID_FIX' | gzip -dc > \"$work/hid-fix.dylib\"",
    textwrap.fill(encoded, 76),
    "HID_FIX",
])
installer = script[:start] + "\n" + payload + "\n" + script[end:]
INSTALLER.write_text(installer)
