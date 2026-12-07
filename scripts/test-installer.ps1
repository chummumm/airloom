# Exercise the packaged installer in the disposable Windows build environment.
$ErrorActionPreference = 'Stop'
$registration = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{932A385B-F82E-4F87-986A-4D33FF37C5D1}_is1'
if (Test-Path -LiteralPath $registration) { throw 'The installer test needs a user without an existing Airloom installation.' }
$packages = @(Get-ChildItem (Join-Path $PSScriptRoot '../dist/Airloom-*-setup-x64.exe'))
if ($packages.Count -ne 1) { throw 'Expected one packaged Airloom installer.' }
$setup = $packages[0].FullName
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('Airloom-' + [guid]::NewGuid())
$target = Join-Path $testRoot '程序 Files'
$other = Join-Path $testRoot 'Other'
$silent = '/VERYSILENT /SP- /SUPPRESSMSGBOXES /NORESTART'

function Run-Setup([string]$executable, [string]$arguments) {
    $process = Start-Process -FilePath $executable -ArgumentList $arguments -PassThru
    if (-not $process.WaitForExit(90000)) { $process.Kill($true); throw "Setup timed out: $executable" }
    $process.ExitCode
}

if ((Run-Setup $setup ($silent + ' /DIR="' + $target + '"')) -ne 0) { throw 'Fresh install failed.' }
$record = Get-ItemProperty -LiteralPath $registration
if ($record.'Inno Setup: App Path' -ne $target) { throw 'Fresh install used the wrong folder.' }
$uninstaller = $record.UninstallString.Trim('"')
if ((Split-Path -Parent $uninstaller) -ne $target) { throw 'Uninstaller was registered in another folder.' }
$marker = Join-Path $target 'user-file.txt'
[IO.File]::WriteAllText($marker, 'keep')

try {
    if ((Run-Setup $setup ($silent + ' /DIR="' + $other + '"')) -eq 0 -or (Test-Path -LiteralPath $other)) {
        throw 'A conflicting upgrade destination was accepted.'
    }
    if ((Run-Setup $setup $silent) -ne 0) { throw 'In-place update failed.' }
    $after = Get-ItemProperty -LiteralPath $registration
    if ($after.'Inno Setup: App Path' -ne $target -or $after.UninstallString -ne $record.UninstallString) {
        throw 'Update moved the installation or its uninstaller.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $target 'Airloom.exe'))) { throw 'Updated application is missing.' }
} finally {
    if ((Run-Setup $uninstaller $silent) -ne 0) { throw 'Registered uninstaller failed.' }
}
if ((Test-Path -LiteralPath $registration) -or (Test-Path -LiteralPath (Join-Path $target 'Airloom.exe')) -or
    -not (Test-Path -LiteralPath $marker)) { throw 'Uninstall did not clean the registered installation correctly.' }
[IO.File]::Delete($marker)
[IO.Directory]::Delete($target)
[IO.Directory]::Delete($testRoot)
Write-Host 'Custom install, in-place update, conflicting path and registered uninstall passed.'
