#!/bin/zsh -f
# Insyde iKVM shortcuts v1 (macOS)
set -eu
set -o pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
fail() { print -u2 -r -- "$*"; exit 1; }
jre='/Library/Internet Plug-Ins/JavaAppletPlugin.plugin/Contents/Home'
javaws="$jre/bin/javaws"
if [[ ${0:t} == Install-KVM.command && $# == 0 ]]; then
  set -- install
fi
if [[ ${0:t} == jsec ]]; then set -- security; fi
case ${1:-} in
install)
  dest="$HOME/.local/bin"
  mkdir -p "$dest"
  for name in kvm jsec; do
    target="$dest/$name"
    [[ ! -L "$target" ]] || fail "Existing link at $target. Left it unchanged."
    if [[ -e "$target" ]]; then
      [[ -f "$target" && -O "$target" ]] && grep -q '^# Insyde iKVM shortcuts v1 (macOS)$' "$target" || fail "Existing command at $target. Left it unchanged."
    fi
  done
  for name in kvm jsec; do
    /usr/bin/install -m 700 "${0:a}" "$dest/$name"
  done
  rc="${ZDOTDIR:-$HOME}/.zshrc"
  if ! grep -Eq '^[[:space:]]*(export[[:space:]]+)?PATH=.*(\$HOME|~)/\.local/bin(:|$|")' "$rc" 2>/dev/null && ! grep -Fq "$dest:" "$rc" 2>/dev/null; then
    printf '\n%s\n%s\n' '# Insyde iKVM shortcuts' 'export PATH="$HOME/.local/bin:$PATH"' >> "$rc"
  fi
  print 'Installed kvm, kvm add and jsec. Open a new Terminal tab after setup.'
  if [[ -x "$javaws" && -x "$jre/bin/jcontrol" ]] && grep -q '^OS_ARCH="x86_64"' "$jre/release" 2>/dev/null; then
    print 'Oracle Java 8 x64 Web Start is present. You can close this window.'
    exit 0
  fi
  if [[ "$(/usr/bin/uname -m)" == arm64 ]] && ! /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; then
    print 'This viewer uses Intel libraries. When macOS offers Rosetta, install it if approved.'
  fi
  if [[ -f "$jre/release" ]]; then
    print 'A different Java plug-in is installed. The Oracle x64 installer may replace it.'
    print 'Check with your administrator if other applications depend on that runtime.'
  fi
  print 'This Insyde viewer needs Oracle Java 8 for macOS x64 with Java Web Start.'
  print 'Check your Java license for business use before installing.'
  print 'Use the macOS x64 installer from your organization or https://www.java.com/en/download/manual.jsp'
  exit 0 ;;
security|settings) [[ -x "$jre/bin/jcontrol" ]] || fail 'Java Control Panel is missing.'; exec "$jre/bin/jcontrol" ;;
help|-h|--help)
  print -r -- "kvm             Launch latest Downloads/launch*.jnlp
kvm FILE        Launch a specific Insyde JNLP
kvm add         Review the newest launch file's HTTPS site and confirm an exception
kvm add HOST    Review a specific HTTPS host or host:port
kvm check       Check the launch file and Java ciphers offline
jsec            Open Java Control Panel"
  exit 0 ;;
esac
[[ -x "$javaws" && -r "$jre/lib/security/java.security" ]] && grep -q '^OS_ARCH="x86_64"' "$jre/release" || fail 'Install Oracle Java 8 x64 with Web Start first.'
add_site() {
  local raw="$1" site hostname portnum answer
  raw=${raw#https://}
  raw=${raw%/}
  [[ "$raw" =~ '^([A-Za-z0-9.-]+)(:([0-9]{1,5}))?$' ]] || fail 'Use a single HTTPS hostname or IPv4 address, optionally with a port.'
  hostname=${(L)match[1]}
  portnum=${match[3]:-443}
  [[ "$portnum" == <1-65535> && "$hostname" != *..* && "$hostname" != .* && "$hostname" != *. ]] || fail 'Invalid site.'
  site="https://$hostname:$portnum"
  local root="$HOME/Library/Application Support/Oracle/Java/Deployment"
  local list="$root/security/exception.sites"
  if grep -Eq '^[[:space:]]*deployment.user.security.exception.sites[=: ]' "$root/deployment.properties" 2>/dev/null; then
    fail 'Your exception list uses a custom location. Use jsec to manage it.'
  fi
  [[ ! -L "$list" ]] || fail 'Use jsec to manage a linked list.'
  local alt="$site"
  [[ "$portnum" != 443 ]] || alt="https://$hostname"
  if [[ -f "$list" ]] && tr -d '\r' < "$list" | grep -Fxi -e "$site" -e "$site/" -e "$alt" -e "$alt/" >/dev/null; then
    print -r -- "Already listed: $site"; return 0
  fi
  print -r -- "This site may run Java apps that would otherwise be blocked."
  printf 'Add %s to your Java exceptions? [y/N] ' "$site"
  read -r answer || return 1
  [[ "$answer" == [Yy] || "${answer:l}" == yes ]] || { print 'Unchanged.'; return 0; }
  mkdir -p "$root/security"
  /usr/bin/perl -MFcntl=:DEFAULT,:flock -e '
    my ($path,$site,$alt)=@ARGV;
    sysopen(my $fh,$path,O_RDWR|O_APPEND|O_CREAT|O_NOFOLLOW,0600) or die "$path: $!\n";
    flock($fh, LOCK_EX) or die "$!\n";
    seek($fh, 0, 0) or die "$!\n"; my $last="";
    while(<$fh>){$last=$_; s/[\r\n]+$//; s{/$}{}; exit 0 if lc($_) eq $site or lc($_) eq $alt;}
    print $fh (($last ne "" && $last !~ /\n$/)?"\n":""),$site,"\n" or die "$!\n";
    close($fh) or die "$!\n";
  ' "$list" "$site" "$alt"
  print -r -- "Added $site. Run kvm to launch."
}
mode=launch
case ${1:-} in
  add) mode=add; shift; (( $# <= 1 )) || fail 'Use kvm add or kvm add HOST.'; if (( $# )); then add_site "$1"; exit 0; fi ;;
  --check|check) mode=check; shift ;;
esac
if (( $# )); then
  src=${1:a}
else
  files=( "$HOME"/Downloads/launch*.jnlp(N.om) )
  (( ${#files} )) || fail 'Download launch.jnlp from your BMC first.'
  src=$files[1]
fi
[[ -f "$src" && ! -L "$src" && -O "$src" && "$src" == *.jnlp && $(stat -f %z "$src") -lt 1048576 ]] || fail 'Choose your own regular JNLP file.'
work=$(mktemp -d /tmp/insyde-ikvm.XXXXXXXX)
trap 'rm -f "$work/launch.jnlp" "$work/viewer.security" "$work/check.js"; rmdir "$work"' EXIT
cat "$src" > "$work/launch.jnlp"
jnlp="$work/launch.jnlp"
if LC_ALL=C /usr/bin/perl -0777 -ne 'exit(/<!DOCTYPE|\x00/i ? 0 : 1)' "$jnlp"; then fail 'Unexpected JNLP document type.'; fi
query() { xmllint --nonet --xpath "$1" "$jnlp"; }
# Restrict resources before Web Start sees the local copy.
rules=(
  'boolean(/jnlp[starts-with(@codebase,"https://") and not(@href) and information/title="Insyde Java iKVM Viewer" and count(//jar)=1 and resources/jar[@href="iKVM.jar"]])'
  'boolean(/jnlp[count(//application-desc)=1 and application-desc[@main-class="tw.com.insyde.ikvm.KVMMain" and argument[2]="2" and (argument[3]="1" or argument[3]="2") and count(argument)=6]])'
  'boolean(/jnlp[not(//extension | //installer-desc | //applet-desc | //component-desc | //java | //jre | //update | //icon | //shortcut | //association | //related-content | //@java-vm-args | //@xml:base)])'
  'boolean(/jnlp[not(//*[@href and not(self::jar or self::nativelib)]) and not(//nativelib[not(parent::resources) or not(@href="libwin_x86.jar" or @href="libwin_x86_64.jar" or @href="liblinux_x86.jar" or @href="liblinux_x86_64.jar" or @href="libmac_x86_64.jar")])])'
  'boolean(/jnlp[not(//property[not((@name="jnlp.packEnabled" or @name="jnlp.versionEnabled") and (@value="true" or @value="false"))]) and not(//resources/*[not(self::j2se or self::jar or self::nativelib or self::property)])])'
)
for rule in "${rules[@]}"; do
  [[ "$(query "$rule")" == true ]] || fail 'Unexpected Insyde launch file or unsupported resource.'
done
host=$(query 'string(/jnlp/application-desc/argument[1])')
port=$(query 'string(/jnlp/application-desc/argument[4])')
vm_mode=$(query 'string(/jnlp/application-desc/argument[3])')
vm_port=$(query 'string(/jnlp/application-desc/argument[5])')
[[ "$vm_port" == <1-65535> ]] || fail 'Unexpected virtual media port.'
base=$(query 'string(/jnlp/@codebase)')
[[ "$host" =~ '^[a-zA-Z0-9.-]+$' && "$port" == <1-65535> ]] || fail 'Unexpected BMC address.'
[[ "$base" == "https://$host" || "$base" == "https://$host/" || "$base" == "https://$host:"<1-65535> || "$base" == "https://$host:"<1-65535>/ ]] || fail 'Unexpected BMC codebase.'
if [[ "$mode" == add ]]; then
  origin=${base#https://}
  add_site "${origin%%/*}"
  exit 0
fi
# Retain all other disabled algorithms, including TLS 1.0 and TLS 1.1.
# Replace the RSA wildcard with all other usable static RSA suites on this JRE.
IKVM_MEDIA_MODE="$vm_mode" perl -0777 -ne '
 s/\\\r?\n\s*/ /g;
 /^jdk\.tls\.disabledAlgorithms\s*=([^\r\n]+)/m or die "Missing Java TLS policy\n";
 my $list=$1;
 my $other=join(", ",map {"TLS_RSA_WITH_AES_".$_} qw(256_GCM_SHA384 128_GCM_SHA256 256_CBC_SHA256 128_CBC_SHA256));
 $other .= ", TLS_RSA_WITH_AES_128_CBC_SHA" unless $ENV{IKVM_MEDIA_MODE} eq "1";
 $list =~ s/\bTLS_RSA_\*(?=\s*,|\s*$)/$other/ or die "Java TLS policy changed. Recheck compatibility.\n";
 print "jdk.tls.disabledAlgorithms=$list\n";
' "$jre/lib/security/java.security" > "$work/viewer.security"
export JAVA_TOOL_OPTIONS="-Djava.security.properties=$work/viewer.security"
cat > "$work/check.js" <<'JS'
var sock = javax.net.ssl.SSLContext.getDefault().getSocketFactory().createSocket();
var rsa = Java.from(sock.getEnabledCipherSuites()).filter(function(s){return s.indexOf("TLS_RSA_")===0;});
var allowed = ["TLS_RSA_WITH_AES_256_CBC_SHA"];
if (String(java.lang.System.getenv("IKVM_MEDIA_MODE")) === "1") allowed.push("TLS_RSA_WITH_AES_128_CBC_SHA");
if(rsa.map(String).sort().join(",") !== allowed.slice().sort().join(",")) throw Error("Incompatible Java TLS configuration");
allowed.forEach(function(s) {
  sock.setEnabledCipherSuites(Java.to([s],"java.lang.String[]"));
  if(String(sock.getEnabledCipherSuites()[0]) !== s) throw Error("Cannot select " + s);
});
sock.close();
print("Java cipher check passed: " + allowed.join(", "));
JS
IKVM_MEDIA_MODE="$vm_mode" "$jre/bin/jjs" "$work/check.js" || fail 'Java compatibility check failed.'
print -r -- "KVM port $port, virtual media port $vm_port"
[[ "$mode" == check ]] && exit 0
printf 'Run viewer code from %s? [y/N] ' "$base"
read -r answer || exit 1
[[ "${answer:l}" == y || "${answer:l}" == yes ]] || exit 0
print -r -- "Opening $host. Keep this window open while using the viewer."
export JAVAWS_HOME="$jre"
"$javaws" -Xnosplash -wait "-J-Djava.security.properties=$work/viewer.security" "$jnlp" 2>&1 |
  perl -ne 'BEGIN { $| = 1 } next if /(?:session(?:\s*id)?|one[- ]time token|password|authorization|cookie)\s*[:=]/i; print'
