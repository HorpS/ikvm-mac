$ErrorActionPreference = 'Stop'
# @RUNTIME_FUNCTIONS@

function Get-OracleDownloadLink {
    param([string]$Html)
    $pattern = '<a\s+[^>]*href="(https://javadl\.oracle\.com/webapps/download/AutoDL\?BundleId=[0-9]+_[a-f0-9]+)"[^>]*>\s*Windows Offline\s*\(64-bit\)\s*</a>'
    $links = [regex]::Matches($Html, $pattern, 'IgnoreCase')
    if ($Html -notmatch 'Version\s+8\s+Update\s+\d+' -or $links.Count -ne 1) {
        throw 'The official Java 8 x64 download link could not be found.'
    }
    return $links[0].Groups[1].Value
}

function Install-OracleJava {
    Write-Host 'Oracle Java 8 x64 with Web Start is required.'
    Write-Host 'Review the Oracle Java SE license: https://www.java.com/otnlicense/'
    Write-Host 'Confirm that your use is covered by the applicable Oracle license.'
    if ((Read-Host 'Accept the applicable license and install Java? [y/N]') -notmatch '^(y|yes)$') {
        throw 'Java installation cancelled.'
    }
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('ikvm-setup-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp | Out-Null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Write-Host 'Finding the Windows x64 Java 8 installer from Oracle...'
        $page = Invoke-WebRequest -UseBasicParsing -Uri 'https://www.java.com/en/download/manual.jsp' -TimeoutSec 60
        $url = Get-OracleDownloadLink $page.Content
        $installer = Join-Path $temp 'java8-x64.exe'
        Write-Host 'Downloading Java 8 x64 (about 75 MB)...'
        $oldProgress = $ProgressPreference
        try {
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $installer -TimeoutSec 1200
        } finally { $ProgressPreference = $oldProgress }
        $signature = Get-AuthenticodeSignature -LiteralPath $installer
        if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate -or
            $signature.SignerCertificate.Subject -notmatch '(?i)(?:^|,\s*)O="?Oracle America, Inc\."?(?:,|$)') {
            throw 'The downloaded Java installer signature is not trusted or does not belong to Oracle.'
        }
        Write-Host 'Installing Oracle Java. Approve the Windows administrator prompt if requested.'
        $result = Start-Process -FilePath $installer -ArgumentList @('/s','REBOOT=Disable') -Verb RunAs -Wait -PassThru
        if ($result.ExitCode -ne 0) { throw "Java installation failed (exit $($result.ExitCode)). Run setup again." }
    } finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}

function Test-ManagedInstallation {
    param([string]$Directory)
    $marker = Join-Path $Directory '.ikvm-launcher'
    if (-not (Test-Path -LiteralPath $Directory -PathType Container) -or -not (Test-Path -LiteralPath $marker -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $Directory
    $markerItem = Get-Item -LiteralPath $marker
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or ($markerItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    return ([IO.File]::ReadAllText($marker) -in @('Insyde iKVM Launcher', 'RackPorter', 'KVMFuse'))
}

function Get-InstallDirectory {
    param([string]$ProgramsDirectory)
    $directory = Join-Path $ProgramsDirectory 'KVMFuse'
    if (Test-Path -LiteralPath $directory) {
        if (-not (Test-ManagedInstallation $directory)) { throw "An unrelated installation already exists at $directory." }
        return $directory
    }
    foreach ($legacyName in @('RackPorter', 'Insyde-iKVM')) {
        $legacy = Join-Path $ProgramsDirectory $legacyName
        if (Test-ManagedInstallation $legacy) { return $legacy }
    }
    return $directory
}

function Install-Shortcut {
    param([string]$Path, [string]$Launcher, [string]$IconPath)
    $shell = New-Object -ComObject WScript.Shell
    if (Test-Path -LiteralPath $Path) {
        $previous = $shell.CreateShortcut($Path)
        if ($previous.Arguments.IndexOf($Launcher, [StringComparison]::OrdinalIgnoreCase) -lt 0) { throw "A different shortcut already exists at $Path." }
    }
    $shortcut = $shell.CreateShortcut($Path)
    $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $Launcher + '"'
    $shortcut.WorkingDirectory = Split-Path -Parent $Launcher
    $shortcut.IconLocation = $IconPath + ',0'
    $shortcut.Save()
    foreach ($oldName in @('RackPorter.lnk', 'iKVM Launcher.lnk')) {
        $oldPath = Join-Path (Split-Path -Parent $Path) $oldName
        if (Test-Path -LiteralPath $oldPath -PathType Leaf) {
            $old = $shell.CreateShortcut($oldPath)
            if ($old.TargetPath -ieq $shortcut.TargetPath -and $old.Arguments.IndexOf('"' + $Launcher + '"', [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                Remove-Item -LiteralPath $oldPath
            }
        }
    }
}

function Assert-CompatibleWindows {
    param(
        [bool]$Is64Bit = [Environment]::Is64BitOperatingSystem,
        [string]$Architecture = $env:PROCESSOR_ARCHITECTURE,
        [string]$NativeArchitecture = $env:PROCESSOR_ARCHITEW6432,
        [int]$BuildNumber = 0
    )
    if (-not $Is64Bit) {
        throw 'KVMFuse requires 64-bit Windows.'
    }
    if ($Architecture -eq 'ARM64' -or $NativeArchitecture -eq 'ARM64') {
        if (-not $BuildNumber) {
            $BuildNumber = [int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber).CurrentBuildNumber
        }
        if ($BuildNumber -lt 22000) {
            throw 'Windows on ARM requires Windows 11 for Intel x64 Java emulation.'
        }
        Write-Host 'Windows on ARM detected. Setup will use Intel x64 Java through Windows emulation.'
    }
}

Assert-CompatibleWindows
Write-Host 'KVMFuse for Windows setup'
$java = Get-CompatibleJava
if (-not $java) {
    Install-OracleJava
    $java = Get-CompatibleJava
    if (-not $java) { throw 'Compatible Oracle Java 8 x64 could not be verified after installation.' }
} else { Write-Host "Oracle Java $($java.Version) x64 is already installed." }
$verify = Start-Process -FilePath (Join-Path $java.Home 'bin\java.exe') -ArgumentList '-version' -NoNewWindow -Wait -PassThru
if ($verify.ExitCode -ne 0) { throw 'The selected Java runtime did not start.' }

$directory = Get-InstallDirectory (Join-Path $env:LOCALAPPDATA 'Programs')
$marker = Join-Path $directory '.ikvm-launcher'
New-Item -ItemType Directory -Path $directory -Force | Out-Null
[IO.File]::WriteAllText($marker, 'KVMFuse')
$jar = Join-Path $directory 'iKVM.jar'
$launcher = Join-Path $directory 'Launcher.ps1'
$icon = Join-Path $directory 'KVMFuse.ico'
[IO.File]::WriteAllBytes($jar, [Convert]::FromBase64String('@JAR_BASE64@'))
[IO.File]::WriteAllBytes($launcher, [Convert]::FromBase64String('@LAUNCHER_BASE64@'))
[IO.File]::WriteAllBytes($icon, [Convert]::FromBase64String('@ICON_BASE64@'))
$command = '@echo off' + "`r`n" + '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Launcher.ps1" -Cli '
[IO.File]::WriteAllText((Join-Path $directory 'kvm.cmd'), $command + '%*' + "`r`n", [Text.Encoding]::ASCII)
[IO.File]::WriteAllText((Join-Path $directory 'jsec.cmd'), $command + 'security' + "`r`n", [Text.Encoding]::ASCII)

$programs = [Environment]::GetFolderPath('Programs')
$desktop = [Environment]::GetFolderPath('DesktopDirectory')
Install-Shortcut (Join-Path $programs 'KVMFuse.lnk') $launcher $icon
if ($desktop) { Install-Shortcut (Join-Path $desktop 'KVMFuse.lnk') $launcher $icon }
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$entries = @($userPath -split ';' | Where-Object { $_ })
if ($entries -notcontains $directory) {
    [Environment]::SetEnvironmentVariable('Path', (($entries + $directory) -join ';'), 'User')
}
Write-Host 'Setup complete. Open KVMFuse from your desktop or Start menu.'
& $launcher
