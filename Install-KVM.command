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
install_gui() (
  local app="$HOME/Applications/iKVM Launcher.app" stage=""
  if [[ -e "$app" || -L "$app" ]]; then
    [[ -d "$app" && ! -L "$app" && ! -L "$app/Contents" && ! -L "$app/Contents/MacOS" && ! -L "$app/Contents/Resources" && -f "$app/Contents/Info.plist" ]] &&
      grep -Fq '<string>com.horps.ikvm-launcher</string>' "$app/Contents/Info.plist" || fail "Another app already exists at $app."
    for item in "$app/Contents/Info.plist" "$app/Contents/MacOS/iKVM" "$app/Contents/Resources/iKVM.jar"; do
      [[ ! -L "$item" ]] || fail "Unexpected link at $item."
    done
  fi
  mkdir -p "$HOME/Applications"
  stage=$(mktemp -d "$HOME/Applications/.ikvm-app.XXXXXXXX")
  cleanup_app() {
    if [[ -n "$stage" ]]; then
      rm -f "$stage/Contents/Info.plist" "$stage/Contents/MacOS/iKVM" "$stage/Contents/Resources/iKVM.jar"
      rmdir "$stage/Contents/MacOS" "$stage/Contents/Resources" "$stage/Contents" "$stage" 2>/dev/null || true
    fi
  }
  trap cleanup_app EXIT
  mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
  cat > "$stage/Contents/Info.plist" <<'APP_PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.horps.ikvm-launcher</string>
  <key>CFBundleName</key><string>iKVM Launcher</string>
  <key>CFBundleDisplayName</key><string>iKVM Launcher</string>
  <key>CFBundleExecutable</key><string>iKVM</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
APP_PLIST
  cat > "$stage/Contents/MacOS/iKVM" <<'APP_EXEC'
#!/bin/sh
app=$(cd "$(dirname "$0")/.." && pwd) || exit 1
unset JAVA_TOOL_OPTIONS _JAVA_OPTIONS JDK_JAVA_OPTIONS
exec /usr/bin/arch -x86_64 '/Library/Internet Plug-Ins/JavaAppletPlugin.plugin/Contents/Home/bin/java' '-Xdock:name=iKVM Launcher' -jar "$app/Resources/iKVM.jar" --gui
APP_EXEC
  chmod 700 "$stage/Contents/MacOS/iKVM"
# BEGIN GENERATED DESKTOP APP
  base64 -D <<'DESKTOP_APP' > "$stage/Contents/Resources/iKVM.jar"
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
AAgA7QEAAMFPAAAAAA==
DESKTOP_APP
# END GENERATED DESKTOP APP
  if [[ ! -e "$app" ]]; then
    mv "$stage" "$app"
    stage=""
  else
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    /usr/bin/install -m 600 "$stage/Contents/Info.plist" "$app/Contents/Info.plist"
    /usr/bin/install -m 700 "$stage/Contents/MacOS/iKVM" "$app/Contents/MacOS/iKVM"
    /usr/bin/install -m 600 "$stage/Contents/Resources/iKVM.jar" "$app/Contents/Resources/iKVM.jar"
  fi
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
  install_gui
  print 'Setup complete. Open iKVM Launcher from your Applications folder or run kvm in a new Terminal tab.'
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
