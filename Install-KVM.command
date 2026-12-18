#!/bin/zsh -f
# Insyde iKVM shortcuts v1 (macOS)
set -eu
set -o pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
fail() { print -u2 -r -- "$*"; exit 1; }
jre='/Library/Internet Plug-Ins/JavaAppletPlugin.plugin/Contents/Home'
javaws="$jre/bin/javaws"
java_ready() {
  [[ -x "$jre/bin/java" && -x "$javaws" && -x "$jre/bin/jcontrol" && -x "$jre/bin/jjs" && -r "$jre/lib/security/java.security" ]] &&
    grep -Eq '^JAVA_VERSION="1\.8\.0_[0-9]+"$' "$jre/release" 2>/dev/null &&
    grep -q '^OS_ARCH="x86_64"' "$jre/release" 2>/dev/null &&
    grep -Fq 'TLS_RSA_*' "$jre/lib/security/java.security"
}
ensure_rosetta() {
  if [[ "$(uname -m)" == arm64 ]] && ! arch -x86_64 /usr/bin/true 2>/dev/null; then
    print 'Installing Rosetta for the Intel iKVM viewer. Follow the Apple license prompt.'
    softwareupdate --install-rosetta || fail 'Rosetta installation failed. Run this installer again to retry.'
    arch -x86_64 /usr/bin/true 2>/dev/null || fail 'Rosetta is not available on this Mac.'
  fi
}
oracle_x64_url() {
  perl -0777 -ne '
    my @urls = m{<a\s+[^>]*href="(https://javadl\.oracle\.com/webapps/download/AutoDL\?BundleId=[0-9]+_[a-f0-9]+)"[^>]*>\s*macOS\s+x64\s*</a>}ig;
    die "Could not find the official Java 8 x64 download.\n" unless /Version\s+8\s+Update\s+\d+/i && @urls == 1;
    print $urls[0];
  ' "$1"
}
install_java() (
  local answer setup_dir mount_point package signature url
  local mounted=0
  print 'A compatible Oracle Java 8 x64 runtime with Web Start is required.'
  if [[ -d "$jre" ]]; then
    print 'The x64 installer may replace the existing Oracle Java plug-in.'
  fi
  print 'Review the Oracle Java SE license: https://www.java.com/otnlicense/'
  print 'For business use, confirm your organization has the appropriate Java license.'
  printf 'Accept the applicable Oracle license and install Java? [y/N] '
  read -r answer || fail 'Java installation cancelled.'
  [[ "${answer:l}" == y || "${answer:l}" == yes ]] || fail 'Java installation cancelled.'
  setup_dir=$(mktemp -d /tmp/ikvm-setup.XXXXXXXX)
  mount_point="$setup_dir/mount"
  cleanup_java() {
    if (( mounted )); then
      hdiutil detach "$mount_point" >/dev/null || print -u2 'The Java disk image could not be ejected automatically.'
    fi
    rm -f "$setup_dir/download.html" "$setup_dir/java.dmg"
    rmdir "$mount_point" 2>/dev/null || true
    rmdir "$setup_dir" 2>/dev/null || true
  }
  trap cleanup_java EXIT
  mkdir "$mount_point"
  print 'Finding the latest Java 8 x64 installer from Oracle...'
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 15 --max-time 60 --retry 2 \
    https://www.java.com/en/download/manual.jsp -o "$setup_dir/download.html" || fail 'Could not reach the Oracle download page.'
  url=$(oracle_x64_url "$setup_dir/download.html") || fail 'Java download unavailable. Run the installer again later.'
  print 'Downloading Java 8 x64 (about 100 MB)...'
  curl --fail --show-error --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 15 --max-time 1200 --retry 2 \
    "$url" -o "$setup_dir/java.dmg" || fail 'Java download failed. Run this installer again to retry.'
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount_point" "$setup_dir/java.dmg" >/dev/null || fail 'Could not open the Java installer disk image.'
  mounted=1
  local -a packages=( "$mount_point"/*.app/Contents/Resources/JavaAppletPlugin.pkg(N) "$mount_point"/JavaAppletPlugin.pkg(N) )
  (( ${#packages} == 1 )) || fail 'Unexpected Oracle Java installer layout.'
  package=$packages[1]
  [[ -f "$package" && ! -L "$package" ]] || fail 'Unexpected Oracle Java installer package.'
  signature=$(LC_ALL=C pkgutil --check-signature "$package") || fail 'The Java package signature could not be verified.'
  if ! print -r -- "$signature" | grep -Eq '^[[:space:]]*1\. Developer ID Installer: Oracle America, Inc\. \(VB5E2TV963\)[[:space:]]*$' ||
     ! print -r -- "$signature" | grep -Eq '^[[:space:]]*Status: signed by a (developer certificate issued by Apple for distribution|certificate trusted by (macOS|Mac OS X))[[:space:]]*$'; then
    fail 'The Java package signature is not trusted or does not belong to Oracle.'
  fi
  print 'Installing Oracle Java. Enter your macOS administrator password if prompted.'
  sudo /usr/sbin/installer -pkg "$package" -target / || fail 'Java installation did not complete. Run this installer again to retry.'
)
if [[ ${0:t} != kvm && ${0:t} != jsec && $# == 0 ]]; then
  set -- install
fi
if [[ ${0:t} == jsec ]]; then set -- security; fi
case ${1:-} in
install)
  (( EUID != 0 )) || fail 'Open this file using your normal macOS account. Setup requests administrator access for Java.'
  print 'iKVM for Mac setup'
  dest="$HOME/.local/bin"
  mkdir -p "$dest"
  for name in kvm jsec; do
    target="$dest/$name"
    [[ ! -L "$target" ]] || fail "Existing link at $target. Left it unchanged."
    if [[ -e "$target" ]]; then
      [[ -f "$target" && -O "$target" ]] && grep -q '^# Insyde iKVM shortcuts v1 (macOS)$' "$target" || fail "Existing command at $target. Left it unchanged."
    fi
  done
  ensure_rosetta
  if java_ready && "$jre/bin/java" -version >/dev/null 2>&1; then
    print 'Oracle Java 8 x64 is already installed.'
  else
    install_java
    java_ready && "$jre/bin/java" -version >/dev/null 2>&1 || fail 'Java 8 x64 with Web Start could not be verified after installation.'
  fi
  for name in kvm jsec; do
    /usr/bin/install -m 700 "${0:a}" "$dest/$name"
  done
  rc="${ZDOTDIR:-$HOME}/.zshrc"
  if ! grep -Eq '^[[:space:]]*(export[[:space:]]+)?PATH=.*(\$HOME|~)/\.local/bin(:|$|")' "$rc" 2>/dev/null && ! grep -Fq "$dest:" "$rc" 2>/dev/null; then
    printf '\n%s\n%s\n' '# Insyde iKVM shortcuts' 'export PATH="$HOME/.local/bin:$PATH"' >> "$rc"
  fi
  print 'Setup complete. Open a new Terminal tab, download a console JNLP, and run kvm.'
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
java_ready || fail 'Run Install-KVM.command to install Oracle Java 8 x64 with Web Start.'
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
trap 'rm -f "$work/launch.jnlp" "$work/viewer.security" "$work/check.js" "$work/hid-fix.dylib" "$work/runtime.xsl" "$work/launch-pinned.jnlp"; rmdir "$work"' EXIT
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
# Pin the local descriptor to the specific installed Intel JRE. The vendor's
# usual 1.6.0+ request can match a different registered Java installation.
runtime_version=$(sed -nE 's/^JAVA_VERSION="(1\.8\.0_[0-9]+)"$/\1/p' "$jre/release")
[[ "$runtime_version" =~ '^1\.8\.0_[0-9]+$' ]] || fail 'Could not identify the installed Java 8 update.'
cat > "$work/runtime.xsl" <<'RUNTIME_XSL'
<xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
  <xsl:param name="runtime"/>
  <xsl:output method="xml" encoding="UTF-8"/>
  <xsl:template match="@*|node()">
    <xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy>
  </xsl:template>
  <xsl:template match="jnlp/resources[jar[@href='iKVM.jar']]">
    <xsl:copy>
      <xsl:apply-templates select="@*[name()!='arch']"/>
      <xsl:attribute name="arch">x86_64</xsl:attribute>
      <xsl:if test="not(/jnlp/resources/j2se)">
        <j2se version="{$runtime}" href="http://java.sun.com/products/autodl/j2se"/>
      </xsl:if>
      <xsl:apply-templates select="node()"/>
    </xsl:copy>
  </xsl:template>
  <xsl:template match="j2se">
    <xsl:copy>
      <xsl:apply-templates select="@*[name()!='version' and name()!='href']"/>
      <xsl:attribute name="version"><xsl:value-of select="$runtime"/></xsl:attribute>
      <xsl:attribute name="href">http://java.sun.com/products/autodl/j2se</xsl:attribute>
      <xsl:apply-templates select="node()"/>
    </xsl:copy>
  </xsl:template>
</xsl:stylesheet>
RUNTIME_XSL
xsltproc --nonet --stringparam runtime "$runtime_version" "$work/runtime.xsl" "$jnlp" > "$work/launch-pinned.jnlp" || fail 'Could not prepare the Java 8 launch descriptor.'
mv "$work/launch-pinned.jnlp" "$jnlp"
print -r -- "Requested Oracle Java $runtime_version (Intel x86_64)."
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
# The embedded Java agent balances the invalid HID release in the known viewer build.
# Decode it in the private per-launch directory so installation remains a single script.
# BEGIN GENERATED HID FIX
base64 -D <<'HID_FIX' | gzip -dc > "$work/hid-fix.dylib"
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
HID_FIX
# END GENERATED HID FIX
export JAVA_TOOL_OPTIONS="$JAVA_TOOL_OPTIONS -agentpath:$work/hid-fix.dylib"
export JAVA_HOME="$jre" JAVAWS_HOME="$jre"
arch -x86_64 "$javaws" -Xnosplash -wait "-J-Djava.security.properties=$work/viewer.security" "$jnlp" 2>&1 |
  perl -ne 'BEGIN { $| = 1 } next if /(?:session(?:\s*id)?|one[- ]time token|password|authorization|cookie)\s*[:=]/i; print'
