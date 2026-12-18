param([switch]$Cli, [Parameter(ValueFromRemainingArguments=$true)][string[]]$Arguments)
$ErrorActionPreference = 'Stop'
# @RUNTIME_FUNCTIONS@
try {
    $java = Get-CompatibleJava
    if (-not $java) { throw 'Run the KVMFuse Windows installer again to set up Oracle Java 8 x64.' }
    $env:JAVA_HOME = $java.Home
    $env:JAVAWS_HOME = $java.Home
    $env:IKVM_DOWNLOADS = Get-DownloadsPath
    foreach ($name in @('JAVA_TOOL_OPTIONS','_JAVA_OPTIONS','JDK_JAVA_OPTIONS','JAVAWS_VM_ARGS')) {
        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
    }
    $jar = Join-Path $PSScriptRoot 'iKVM.jar'
    if ($Cli) {
        & (Join-Path $java.Home 'bin\java.exe') -jar $jar --cli @Arguments
        exit $LASTEXITCODE
    }
    Start-Process -FilePath (Join-Path $java.Home 'bin\javaw.exe') -ArgumentList @('-Dsun.java2d.dpiaware=true', '-jar', ('"' + $jar + '"'), '--gui')
} catch {
    if ($Cli) { Write-Error $_.Exception.Message } else {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'KVMFuse')
    }
    exit 1
}
