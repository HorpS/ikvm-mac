# Shared Windows Java discovery. Java Web Start must come from the Intel Java 8 runtime.
function Get-JavaCandidates {
    $locations = @()
    $registry = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
    try {
        foreach ($name in @('SOFTWARE\JavaSoft\Java Runtime Environment', 'SOFTWARE\JavaSoft\JRE')) {
            $key = $registry.OpenSubKey($name)
            if ($null -eq $key) { continue }
            try {
                foreach ($version in $key.GetSubKeyNames()) {
                    $entry = $key.OpenSubKey($version)
                    try { $locations += $entry.GetValue('JavaHome') } finally { $entry.Dispose() }
                }
            } finally { $key.Dispose() }
        }
    } finally { $registry.Dispose() }
    $programFiles = $env:ProgramW6432
    if (-not $programFiles) { $programFiles = $env:ProgramFiles }
    $javaDir = Join-Path $programFiles 'Java'
    if (Test-Path -LiteralPath $javaDir -PathType Container) {
        $locations += @(Get-ChildItem -LiteralPath $javaDir -Directory | ForEach-Object FullName)
    }
    if ($env:JAVA_HOME) { $locations += $env:JAVA_HOME }
    return @($locations | Where-Object { $_ } | Select-Object -Unique)
}

function Get-CompatibleJava {
    param([string[]]$Candidates = (Get-JavaCandidates))
    $compatible = foreach ($candidate in $Candidates) {
        $required = @('release', 'bin\java.exe', 'bin\javaw.exe', 'bin\javaws.exe',
                      'bin\javacpl.exe', 'lib\security\java.security')
        if (@($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $candidate $_) -PathType Leaf) }).Count) { continue }
        $release = Get-Content -Raw -LiteralPath (Join-Path $candidate 'release')
        if ($release -notmatch '(?m)^JAVA_VERSION="(1\.8\.0_(\d+))"\s*$') { continue }
        $version = $Matches[1]
        $update = [int]$Matches[2]
        if ($release -notmatch '(?m)^OS_ARCH="(amd64|x86_64)"\s*$') { continue }
        if (-not (Select-String -LiteralPath (Join-Path $candidate 'lib\security\java.security') -SimpleMatch 'TLS_RSA_*' -Quiet)) { continue }
        [pscustomobject]@{ Home = (Resolve-Path -LiteralPath $candidate).Path; Version = $version; Update = $update }
    }
    return $compatible | Sort-Object Update -Descending | Select-Object -First 1
}

function Get-DownloadsPath {
    $default = Join-Path $env:USERPROFILE 'Downloads'
    try {
        $folders = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
        $property = $folders.PSObject.Properties['{374DE290-123F-4565-9164-39C4925E467B}']
        if ($null -ne $property -and $property.Value) { return [Environment]::ExpandEnvironmentVariables($property.Value) }
    } catch { }
    return $default
}
