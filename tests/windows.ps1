$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'windows\runtime.ps1')

function Assert-True($Condition, $Message) {
    if (-not $Condition) { throw $Message }
}

function Parse-Script($Source) {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$tokens, [ref]$errors)
    Assert-True ($errors.Count -eq 0) ($errors | Out-String)
    return $ast
}

function New-FakeJava($Path, $Version, $Arch, $Compatible) {
    New-Item -ItemType Directory -Path (Join-Path $Path 'bin'), (Join-Path $Path 'lib\security') -Force | Out-Null
    foreach ($name in @('java.exe','javaw.exe','javaws.exe','javacpl.exe')) {
        New-Item -ItemType File -Path (Join-Path $Path "bin\$name") | Out-Null
    }
    Set-Content -LiteralPath (Join-Path $Path 'release') -Value @("JAVA_VERSION=`"1.8.0_$Version`"", "OS_ARCH=`"$Arch`"")
    $policy = 'jdk.tls.disabledAlgorithms=SSLv3'
    if ($Compatible) { $policy += ', TLS_RSA_*' }
    Set-Content -LiteralPath (Join-Path $Path 'lib\security\java.security') -Value $policy
}

$temp = Join-Path ([IO.Path]::GetTempPath()) ('ikvm-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
try {
    $good = Join-Path $temp 'x64'
    $older = Join-Path $temp 'older'
    $arm = Join-Path $temp 'arm'
    $wrongPolicy = Join-Path $temp 'wrong-policy'
    New-FakeJava $good 513 'amd64' $true
    New-FakeJava $older 481 'x86_64' $true
    New-FakeJava $arm 999 'aarch64' $true
    New-FakeJava $wrongPolicy 999 'amd64' $false
    $chosen = Get-CompatibleJava -Candidates @($older,$arm,$wrongPolicy,$good)
    Assert-True ($chosen.Home -eq $good -and $chosen.Version -eq '1.8.0_513') 'Incorrect Java selected.'

    # Check the actual one-file installer and its embedded application.
    $generated = [IO.File]::ReadAllText((Join-Path $root 'Install-KVM.cmd'))
    $marker = '##IKVM-POWERSHELL##'
    $offset = $generated.LastIndexOf($marker) + $marker.Length
    Assert-True ($offset -ge $marker.Length) 'Installer payload missing.'
    $payload = $generated.Substring($offset)
    $setupAst = Parse-Script $payload
    $jarMatch = [regex]::Match($payload, "FromBase64String\('([A-Za-z0-9+/=]+)'\)")
    Assert-True $jarMatch.Success 'Missing embedded desktop application.'
    $jar = Join-Path $temp 'iKVM.jar'
    [IO.File]::WriteAllBytes($jar, [Convert]::FromBase64String($jarMatch.Groups[1].Value))
    & java -jar $jar --cli help
    Assert-True ($LASTEXITCODE -eq 0) 'Packaged Java application failed.'
    $launcherMatches = [regex]::Matches($payload, "FromBase64String\('([A-Za-z0-9+/=]+)'\)")
    $launcherSource = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($launcherMatches[1].Groups[1].Value))
    $null = Parse-Script $launcherSource
    Assert-True ($launcherMatches.Count -eq 3) 'Missing embedded Windows icon.'
    $icon = Join-Path $temp 'KVMFuse.ico'
    [IO.File]::WriteAllBytes($icon, [Convert]::FromBase64String($launcherMatches[2].Groups[1].Value))
    Assert-True ((Get-FileHash $icon).Hash -eq (Get-FileHash (Join-Path $root 'app\icon.ico')).Hash) 'Embedded icon does not match the source asset.'
    $jarEntries = & jar tf $jar
    Assert-True ($LASTEXITCODE -eq 0 -and $jarEntries -contains 'icon.png') 'Application icon missing from desktop JAR.'

    # Exercise the architecture guard extracted from the actual installer.
    $guard = $setupAst.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Assert-CompatibleWindows'}, $true)
    Assert-True ($null -ne $guard) 'Windows architecture check missing.'
    . ([scriptblock]::Create($guard.Extent.Text))
    Assert-CompatibleWindows -Is64Bit $true -Architecture AMD64 -NativeArchitecture '' -BuildNumber 19045
    Assert-CompatibleWindows -Is64Bit $true -Architecture ARM64 -BuildNumber 22000
    Assert-CompatibleWindows -Is64Bit $true -Architecture x86 -NativeArchitecture ARM64 -BuildNumber 26100
    $rejected = $false
    try { Assert-CompatibleWindows -Is64Bit $true -Architecture ARM64 -BuildNumber 19045 } catch { $rejected = $true }
    Assert-True $rejected 'Windows 10 ARM was accepted without x64 emulation.'
    $rejected = $false
    try { Assert-CompatibleWindows -Is64Bit $false -Architecture x86 -BuildNumber 19045 } catch { $rejected = $true }
    Assert-True $rejected '32-bit Windows was accepted.'

    # Run the batch loader and the real guard on the current Windows machine.
    $probe = Join-Path $temp 'Windows Installer Probe.cmd'
    $probePayload = "`r`n`$ErrorActionPreference = 'Stop'`r`n" + $guard.Extent.Text + "`r`nAssert-CompatibleWindows`r`nWrite-Output 'Installer bootstrap OK'`r`n"
    [IO.File]::WriteAllText($probe, $generated.Substring(0, $offset) + $probePayload)
    $output = & cmd.exe /d /c "`"$probe`""
    Assert-True ($LASTEXITCODE -eq 0 -and ($output -match 'Installer bootstrap OK')) 'Batch installer could not execute its payload.'

    # The real Oracle link parser and installer flow, with network, signature and UAC mocked.
    foreach ($name in @('Get-OracleDownloadLink', 'Install-OracleJava', 'Test-ManagedInstallation', 'Get-InstallDirectory', 'Install-Shortcut')) {
        $definition = $setupAst.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name}, $true)
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    # Upgrade an existing managed installation and replace only its old shortcut.
    $programs = Join-Path $temp 'Programs'
    $freshDirectory = Join-Path $programs 'KVMFuse'
    Assert-True ((Get-InstallDirectory $programs) -eq $freshDirectory) 'Incorrect fresh install location.'
    $legacy = Join-Path $programs 'Insyde-iKVM'
    New-Item -ItemType Directory -Path $legacy -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $legacy '.ikvm-launcher'), 'Insyde iKVM Launcher')
    Assert-True ((Get-InstallDirectory $programs) -eq $legacy) 'Existing managed install was not reused.'
    $rackporter = Join-Path $programs 'RackPorter'
    New-Item -ItemType Directory -Path $rackporter -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $rackporter '.ikvm-launcher'), 'RackPorter')
    Assert-True ((Get-InstallDirectory $programs) -eq $rackporter) 'RackPorter installation was not reused.'
    $launcher = Join-Path $rackporter 'Launcher.ps1'
    $oldLinks = @((Join-Path $temp 'iKVM Launcher.lnk'), (Join-Path $temp 'RackPorter.lnk'))
    $newLink = Join-Path $temp 'KVMFuse.lnk'
    $shell = New-Object -ComObject WScript.Shell
    foreach ($oldLink in $oldLinks) {
        $old = $shell.CreateShortcut($oldLink)
        $old.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $old.Arguments = '-NoProfile -File "' + $launcher + '"'
        $old.Save()
    }
    Install-Shortcut $newLink $launcher $icon
    Assert-True (Test-Path -LiteralPath $newLink) 'New shortcut missing.'
    foreach ($oldLink in $oldLinks) {
        Assert-True (-not (Test-Path -LiteralPath $oldLink)) 'Shortcut rebranding failed.'
    }
    $installedShortcut = $shell.CreateShortcut($newLink)
    Assert-True (($installedShortcut.IconLocation -replace ',\s*0$', ',0') -ieq ($icon + ',0')) 'Shortcut icon was not set.'

    $page = '<h2>Version 8 Update 513</h2><a href="https://javadl.oracle.com/webapps/download/AutoDL?BundleId=123_abcdef">Windows Offline (64-bit)</a>'
    Assert-True ((Get-OracleDownloadLink $page) -eq 'https://javadl.oracle.com/webapps/download/AutoDL?BundleId=123_abcdef') 'Wrong Oracle download URL.'
    $script:accepted = 'yes'
    $script:trusted = $true
    $script:installed = $false
    function Read-Host($Prompt) { return $script:accepted }
    function Invoke-WebRequest {
        param([switch]$UseBasicParsing, $Uri, $TimeoutSec, $OutFile)
        if ($OutFile) { Set-Content -LiteralPath $OutFile -Value 'fixture' }
        else { return [pscustomobject]@{ Content = $page } }
    }
    function Get-AuthenticodeSignature($LiteralPath) {
        $publisher = if ($script:trusted) { 'CN=Oracle America, Inc., O="Oracle America, Inc.", C=US' } else { 'O=Other vendor' }
        return [pscustomobject]@{Status='Valid'; SignerCertificate=[pscustomobject]@{Subject=$publisher}}
    }
    function Start-Process {
        param($FilePath,$ArgumentList,$Verb,[switch]$Wait,[switch]$PassThru)
        Assert-True ($Verb -eq 'RunAs' -and ($ArgumentList -contains '/s')) 'Expected administrator Java install.'
        $script:installed = $true
        return [pscustomobject]@{ ExitCode = 0 }
    }
    Install-OracleJava
    Assert-True $script:installed 'Java installer was not invoked.'
    $script:installed = $false
    $script:trusted = $false
    $rejected = $false
    try { Install-OracleJava } catch { $rejected = $true }
    Assert-True ($rejected -and -not $script:installed) 'Untrusted package was not rejected.'
    Write-Host 'Windows installer offline checks passed.'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}
