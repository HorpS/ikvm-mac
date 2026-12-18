# iKVM for Mac

Launch the Insyde Java iKVM Viewer from a downloaded JNLP. The launcher selects the newest `launch*.jnlp` in Downloads, checks its format and shows the HTTPS address for confirmation before starting Java Web Start.

## Setup

Download [Install-KVM.zip](https://github.com/HorpS/ikvm-mac/releases/latest/download/Install-KVM.zip), extract it, and double-click `Install-KVM.command` in Finder. You can also run the installer from Terminal.

```sh
/bin/zsh -f Install-KVM.command
```

Setup installs the following automatically.

- Rosetta on Apple silicon Macs if required by the Intel viewer libraries.
- Oracle Java 8 x64 with Java Web Start if a compatible runtime is missing. Java comes directly from Oracle, and its installer signature is checked before installation.
- The `kvm` and `jsec` commands in `~/.local/bin`, with the PATH entry for zsh.

When a dependency is missing, follow the Apple license prompt, confirm the applicable [Oracle Java SE license](https://www.java.com/otnlicense/), and enter your macOS administrator password if prompted. An existing incompatible Oracle Java plug-in may be replaced. Business users need the appropriate Oracle Java license. The launcher was developed and tested locally with Java 8u513. Fresh dependency installation was exercised with simulated system tools.

When setup completes, open a new Terminal or iTerm tab. To update, run the latest installer again. A compatible installed Java runtime and Rosetta are reused.

## Usage

Download a fresh JNLP from a BMC you administer and run `kvm`. The launcher validates the file and Java cipher configuration automatically. The temporary JNLP requests the exact installed Intel Java 8 runtime to avoid selecting a competing Java version. Check the displayed host before confirming. Keep the terminal open during the session.

| Command | Action |
| --- | --- |
| `kvm` | Open the latest matching download after confirmation |
| `kvm "/path/to/launch.jnlp"` | Choose one file explicitly |
| `kvm check` | Test the file and Java cipher configuration offline |
| `kvm add` | Review the latest file's HTTPS site and confirm a Java exception |
| `kvm add bmc.example:8443` | Review a specific host and port |
| `jsec` | Open the Java Control Panel |
| `kvm help` | List the commands |

## macOS keyboard compatibility

The launcher includes a small Java VM agent that automatically compensates for the keyboard lock LED memory-management defect in the inspected Insyde 2.5.14 macOS native library. It recognizes that specific build and adjusts one library import at runtime. The fix runs automatically during the usual `kvm` launch and requires no additional setup. The agent source is in [native/hid_fix.c](native/hid_fix.c); maintainers can regenerate the embedded payload with `python3 native/build_hid_fix.py` and the Xcode command line tools.

## Security

- Obtain JNLP files only from trusted management interfaces. The launcher checks the descriptor format and resource names. Java downloads executable code and native libraries from the BMC. Check the publisher and certificate prompts. File validation cannot establish the safety of that code.
- The compatibility setting permits legacy RSA AES-256 CBC and, if requested for virtual media, RSA AES-128 CBC in the viewer process tree. These suites lack forward secrecy. The installed Java security policy stays unchanged. See [Oracle's release notes](https://www.oracle.com/java/technologies/javase/8u481-relnotes.html).
- Use `kvm add` only if your organization allows it and Java blocks a trusted site. Close the Java Control Panel before adding an exception. Exceptions persist for the current Java user and may let applications run that would otherwise be blocked. Use `jsec` → **Security → Edit Site List** to remove them.
- Treat launch files, Java logs and terminal output as sensitive. The filter for session values is best effort. Temporary launcher files are removed on normal exit. Java Web Start may keep its own cache.
- The repository contains no Java runtime, vendor viewer binaries, live connection files, or exception list. The embedded compatibility agent is built from the included source.

## Offline tests

With Python 3, run `python3 tests/installer.py` to exercise first-time dependency installation, signature checks, and repeat installs using simulated system tools. With the x64 Java 8 runtime installed, run `python3 tests/offline.py` to verify command setup, launch validation, Java Web Start runtime selection with competing JRE entries, and the embedded agent with a temporary home directory and synthetic launch files.

## Uninstall

Remove the installed `kvm` and `jsec` scripts from `~/.local/bin`. If setup added a PATH line to `~/.zshrc`, remove that line only if no other commands need it. Review saved site exceptions separately.

## License

The source code is available under the [MIT License](LICENSE). Oracle Java and the Insyde viewer are governed by their respective licenses. The launcher downloads Java from Oracle and the viewer from the user’s management interface.
