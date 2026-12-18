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
  local app="$HOME/Applications/RackPorter.app" old_app="$HOME/Applications/iKVM Launcher.app" old_install="" stage=""
  managed_gui() {
    local bundle="$1"
    [[ -d "$bundle" && -O "$bundle" && ! -L "$bundle" && ! -L "$bundle/Contents" && ! -L "$bundle/Contents/MacOS" && ! -L "$bundle/Contents/Resources" && -f "$bundle/Contents/Info.plist" ]] &&
      grep -Eq '<string>com\.horps\.(ikvm-launcher|rackporter)</string>' "$bundle/Contents/Info.plist" || return 1
    for item in "$bundle/Contents/Info.plist" "$bundle/Contents/MacOS/iKVM" "$bundle/Contents/Resources/iKVM.jar"; do
      [[ ! -L "$item" ]] || return 1
    done
  }
  if [[ -e "$app" || -L "$app" ]]; then
    managed_gui "$app" || fail "Another app already exists at $app."
  elif managed_gui "$old_app"; then
    old_install="$old_app"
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
  <key>CFBundleIdentifier</key><string>com.horps.rackporter</string>
  <key>CFBundleName</key><string>RackPorter</string>
  <key>CFBundleDisplayName</key><string>RackPorter</string>
  <key>CFBundleExecutable</key><string>iKVM</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>CFBundleShortVersionString</key><string>0.3.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
APP_PLIST
  cat > "$stage/Contents/MacOS/iKVM" <<'APP_EXEC'
#!/bin/sh
app=$(cd "$(dirname "$0")/.." && pwd) || exit 1
unset JAVA_TOOL_OPTIONS _JAVA_OPTIONS JDK_JAVA_OPTIONS
exec /usr/bin/arch -x86_64 '/Library/Internet Plug-Ins/JavaAppletPlugin.plugin/Contents/Home/bin/java' '-Xdock:name=RackPorter' -jar "$app/Resources/iKVM.jar" --gui
APP_EXEC
  chmod 700 "$stage/Contents/MacOS/iKVM"
# BEGIN GENERATED DESKTOP APP
  base64 -D <<'DESKTOP_APP' > "$stage/Contents/Resources/iKVM.jar"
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
CAAIAO0BAADHWQAAAAA=
DESKTOP_APP
# END GENERATED DESKTOP APP
  if [[ -n "$old_install" ]]; then
    mv "$old_install" "$app"
  fi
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
  print 'RackPorter for macOS setup'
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
    printf '\n%s\n%s\n' '# RackPorter shortcuts' 'export PATH="$HOME/.local/bin:$PATH"' >> "$rc"
  fi
  install_gui
  print 'Setup complete. Open RackPorter from your Applications folder or run kvm in a new Terminal tab.'
  exit 0 ;;
security|settings) [[ -x "$jre/bin/jcontrol" ]] || fail 'Java Control Panel is missing.'; exec "$jre/bin/jcontrol" ;;
help|-h|--help)
  print -r -- "kvm             Launch latest compatible JNLP in Downloads
kvm FILE        Launch a specific JNLP
kvm add         Review the newest launch file's HTTPS site and confirm an exception
kvm add HOST    Review a specific HTTPS host or host:port
kvm check       Check the launch file and Java compatibility offline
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
# The desktop and terminal entry points share the Java descriptor validator.
# The private Insyde path retains its viewer-specific macOS workaround.
if [[ ${1:-} == add && $# == 2 ]]; then
  add_site "$2"
  exit 0
fi
if [[ ${1:-} != --insyde ]]; then
  jar="$HOME/Applications/RackPorter.app/Contents/Resources/iKVM.jar"
  [[ -f "$jar" ]] || fail 'Run Install-KVM.command again to restore the launcher.'
  unset JAVA_TOOL_OPTIONS _JAVA_OPTIONS JDK_JAVA_OPTIONS JAVAWS_VM_ARGS
  exec /usr/bin/arch -x86_64 "$jre/bin/java" "-Duser.home=$HOME" -jar "$jar" --cli "$@"
fi
shift
mode=launch
if [[ ${1:-} == check ]]; then mode=check; shift; fi
(( $# == 1 )) || fail 'Choose one Insyde JNLP file.'
src=${1:a}
[[ -f "$src" && ! -L "$src" && -O "$src" && "${src:l}" == *.jnlp && $(stat -f %z "$src") -lt 1048576 ]] || fail 'Choose your own regular JNLP file.'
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
