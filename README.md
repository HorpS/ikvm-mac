# iKVM for Mac

Launch the Insyde Java iKVM Viewer from a downloaded JNLP. The launcher selects the newest `launch*.jnlp` in Downloads, checks its format and shows the HTTPS address for confirmation before starting Java Web Start.

## Setup

This launcher targets the Insyde AES-256 console profile with six arguments and a root HTTPS codebase. It requires an approved Oracle Java 8 x64 runtime with Web Start, tested with 8u513. The viewer uses Intel native libraries. Apple silicon Macs also need Rosetta. Check [Oracle's terms and downloads](https://www.java.com/en/download/manual.jsp) for your use case.

Download or clone the repository, review [Install-KVM.command](Install-KVM.command) and run the following from the repository directory.

```sh
/bin/zsh -f Install-KVM.command install
```

Open a new Terminal or iTerm tab running zsh. Setup installs `kvm` and `jsec` in `~/.local/bin` and adds that directory to your zsh PATH if needed. It does not install Java. To update an existing installation, run the same install command using the latest installer. If `kvm` reports `command not found`, run the installer before opening a new terminal tab.

## Usage

Download a fresh JNLP from a BMC you administer. Run `kvm check` to validate it locally, then `kvm` to launch. Check the displayed host before confirming. Keep the terminal open during the session.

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

With Python 3 and the x64 Java 8 runtime installed, run `python3 tests/offline.py`. The tests use a temporary home directory and synthetic launch files, and verify that the embedded compatibility agent loads into Java. They do not initiate a KVM connection.

## Uninstall

Remove the installed `kvm` and `jsec` scripts from `~/.local/bin`. If setup added a PATH line to `~/.zshrc`, remove that line only if no other commands need it. Review saved site exceptions separately.
