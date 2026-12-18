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
  <key>CFBundleVersion</key><string>3</string>
  <key>CFBundleShortVersionString</key><string>0.2.1</string>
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
BQYAAAAACAAIAO0BAADITwAAAAA=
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
