"""Exercise the launcher without a network connection or real Java preferences."""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / "Install-KVM.command"
DOC = """<jnlp codebase="https://bmc.example:8443/">
  <information><title>Insyde Java iKVM Viewer</title></information>
  <resources><jar href="iKVM.jar"/><nativelib href="libmac_x86_64.jar"/></resources>
  <application-desc main-class="tw.com.insyde.ikvm.KVMMain">
    <argument>bmc.example</argument><argument>2</argument><argument>1</argument>
    <argument>5902</argument><argument>627</argument><argument>en</argument>
  </application-desc>
</jnlp>"""


def test(home, command, exceptions):
    env = dict(os.environ, HOME=str(home), ZDOTDIR=str(home))

    def run(*args, answer="", valid=True):
        p = subprocess.run([*command, *args], input=answer, capture_output=True,
                           text=True, timeout=30, env=env)
        assert (p.returncode == 0) == valid, (args, p.stdout, p.stderr)
        return p.stdout

    run("install")
    run("install")
    assert (home / ".zshrc").read_text().count("export PATH") == 1
    assert (home / ".local/bin/jsec").read_bytes() == MAC.read_bytes()
    command = [home / ".local/bin/kvm"]

    file = home / "Downloads/launch(1).jnlp"
    file.parent.mkdir()
    file.write_text(DOC)
    assert "passed" in run("check")
    assert "Run viewer code from https://bmc.example:8443/" in run(answer="n\n")
    run("add", answer="n\n")
    assert not exceptions.exists()
    run("add", answer="y\n")
    assert exceptions.read_text().splitlines() == ["https://bmc.example:8443"]
    assert "Already listed" in run("add")
    exceptions.write_text("https://existing.example")
    run("add", "second.example", answer="y\n")
    assert exceptions.read_text().splitlines() == [
        "https://existing.example", "https://second.example:443"]
    for value in ("http://bmc.example", "*.example", "host:65536", "a.example/path"):
        run("add", value, valid=False)
    for invalid in (
        DOC.replace("https://bmc", "https://other"),
        DOC.replace("libmac_x86_64.jar", "external.jar"),
        DOC.replace("</resources>", '<extension href="other.jnlp"/></resources>'),
        DOC.replace("</resources>", '<java java-vm-args="extra"/></resources>'),
        DOC.replace("<jnlp ", '<jnlp href="other.jnlp" '),
        "<!DOCTYPE jnlp>" + DOC,
    ):
        file.write_text(invalid)
        run("check", valid=False)
    file.write_text(DOC.replace("<argument>1</argument>", "<argument>2</argument>"))
    assert "passed" in run("check")
    original = home / ".local/bin/kvm"
    original.write_text("unrelated program\n")
    command = [MAC]
    run("install", valid=False)
    assert original.read_text() == "unrelated program\n"


with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    mac = root / "Mac home"
    mac.mkdir()
    test(mac, [MAC], mac / "Library/Application Support/Oracle/Java/Deployment/security/exception.sites")
    print("macOS offline checks passed")
