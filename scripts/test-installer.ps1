# Exercise the packaged installer in the disposable Windows build environment.
$ErrorActionPreference = 'Stop'
$registration = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{932A385B-F82E-4F87-986A-4D33FF37C5D1}_is1'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if ((Test-Path -LiteralPath $registration) -or (Get-ItemProperty $runKey -Name Airloom -ErrorAction SilentlyContinue)) {
    throw 'The installer test needs a user without an existing Airloom installation.'
}
$packages = @(Get-ChildItem (Join-Path $PSScriptRoot '../dist/Airloom-*-setup-x64.exe'))
if ($packages.Count -ne 1) { throw 'Expected one packaged Airloom installer.' }
$setup = $packages[0].FullName
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('Airloom-' + [guid]::NewGuid())
$target = Join-Path $testRoot '程序 Files'
$other = Join-Path $testRoot 'Other'
$silent = '/VERYSILENT /SP- /SUPPRESSMSGBOXES /NORESTART'
$evidence = [IO.Directory]::CreateDirectory((Join-Path $PSScriptRoot '../artifacts')).FullName
$wizardLog = Join-Path $evidence 'installer-upgrade.log'
$uninstallLog = Join-Path $evidence 'installer-uninstall.log'

function Run-Setup([string]$executable, [string]$arguments) {
    $process = Start-Process -FilePath $executable -ArgumentList $arguments -PassThru
    if (-not $process.WaitForExit(90000)) { $process.Kill($true); throw "Setup timed out: $executable" }
    $process.ExitCode
}

. (Join-Path $PSScriptRoot 'installer-dialog.ps1')

function Invoke-UpdateWizard {
    $process = Start-Process $setup -ArgumentList ('/SP- /NORESTART /LOG="' + $wizardLog + '"') -PassThru
    $clicked = $false
    $finished = $false
    $deadline = [datetime]::UtcNow.AddSeconds(100)
    $previous = ''
    try {
        while (-not $process.HasExited -and [datetime]::UtcNow -lt $deadline) {
            $controls = @(Get-InstallerControls $process.Id)
            $buttons = @($controls | Where-Object { $_.ClassName -like '*Button' })
            $labels = ($controls | Where-Object Text | ForEach-Object { $_.Text }) -join ' | '
            if ($labels -and $labels -ne $previous) {
                Write-Host ('Wizard: ' + $labels.Substring(0, [Math]::Min(700, $labels.Length)))
                $previous = $labels
            }
            if (-not $clicked) {
                $action = $buttons | Where-Object { $_.Text.Replace('&','') -match '^(Update$|升级)' } | Select-Object -First 1
                if ($action -and $labels.IndexOf($target, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    if ($controls | Where-Object Editable) { throw 'The existing location is editable.' }
                    $clicked = [InstallerDialog]::Click($action.Handle)
                }
            } elseif (-not $finished) {
                $action = $buttons | Where-Object { $_.Text.Replace('&','') -match '^(Finish$|完成)' } | Select-Object -First 1
                if ($action) {
                    foreach ($box in ($controls | Where-Object CheckBox)) { [InstallerDialog]::Uncheck($box.Handle) }
                    $finished = [InstallerDialog]::Click($action.Handle)
                }
            }
            Start-Sleep -Milliseconds 350
        }
        if (-not $clicked -or -not $process.HasExited -or $process.ExitCode -ne 0) {
            throw "Upgrade wizard did not finish. Update clicked: $clicked. Finish clicked: $finished. Last page: $previous"
        }
    } finally {
        if (-not $process.HasExited) { $process.Kill($true) }
        if (-not $finished -and (Test-Path $wizardLog)) {
            Get-Content $wizardLog -Tail 18 | Write-Host
        }
    }
}

if ((Run-Setup $setup ($silent + ' /DIR="' + $target + '"')) -ne 0) { throw 'Fresh install failed.' }
$record = Get-ItemProperty -LiteralPath $registration
if ($record.'Inno Setup: App Path' -ne $target) { throw 'Fresh install used the wrong folder.' }
$uninstaller = $record.UninstallString.Trim('"')
if ((Split-Path -Parent $uninstaller) -ne $target) { throw 'Uninstaller was registered in another folder.' }
$marker = Join-Path $target 'user-file.txt'
[IO.File]::WriteAllText($marker, 'keep')
$startup = '"' + (Join-Path $target 'Airloom.exe') + '" --background'
if (-not (Test-Path -LiteralPath $runKey)) { New-Item -Path $runKey -Force | Out-Null }
Set-ItemProperty -LiteralPath $runKey -Name Airloom -Value $startup

try {
    if ((Run-Setup $setup ($silent + ' /DIR="' + $other + '"')) -eq 0 -or (Test-Path -LiteralPath $other)) {
        throw 'A conflicting upgrade destination was accepted.'
    }
    Invoke-UpdateWizard
    $app = Join-Path $target 'Airloom.exe'
    if (-not (Get-Process -Name Airloom -ErrorAction SilentlyContinue | Where-Object Path -eq $app)) {
        Start-Process $app -ArgumentList '--background'
    }
    $deadline = [datetime]::UtcNow.AddSeconds(25)
    do {
        $appId = [InstallerDialog]::ReadyAirloomProcess()
        if ($appId) { $running = Get-Process -Id $appId -ErrorAction SilentlyContinue }
        if ($running -and $running.Path -eq $app) { break }
        Start-Sleep -Milliseconds 200
    } while ([datetime]::UtcNow -lt $deadline)
    if (-not $running -or $running.Path -ne $app) {
        throw 'Installed Airloom did not become ready for the live uninstall test.'
    }
    $after = Get-ItemProperty -LiteralPath $registration
    if ($after.'Inno Setup: App Path' -ne $target -or $after.UninstallString -ne $record.UninstallString -or
        (Get-ItemPropertyValue $runKey Airloom) -ne $startup) {
        throw 'Update changed the path, uninstaller or app-managed startup setting.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $target 'Airloom.exe'))) { throw 'Updated application is missing.' }
} finally {
    if ((Run-Setup $uninstaller ($silent + ' /LOG="' + $uninstallLog + '"')) -ne 0) { throw 'Registered uninstaller failed.' }
}
# Inno's first process exits so its temporary worker can remove the uninstaller
# itself and finish the post-uninstall steps.
$deadline = [datetime]::UtcNow.AddSeconds(45)
do {
    $registered = Test-Path -LiteralPath $registration
    $binaryPresent = Test-Path -LiteralPath (Join-Path $target 'Airloom.exe')
    $uninstallerPresent = Test-Path -LiteralPath $uninstaller
    $startupPresent = $null -ne (Get-ItemProperty $runKey -Name Airloom -ErrorAction SilentlyContinue)
    if (-not ($registered -or $binaryPresent -or $uninstallerPresent -or $startupPresent)) { break }
    Start-Sleep -Milliseconds 200
} while ([datetime]::UtcNow -lt $deadline)
if ($registered -or $binaryPresent -or $uninstallerPresent -or $startupPresent -or -not $running.HasExited -or
    -not (Test-Path -LiteralPath $marker)) {
    Get-Content $uninstallLog -Tail 45 | Write-Host
    throw "Uninstall incomplete: registration=$registered, main=$binaryPresent, uninstaller=$uninstallerPresent, startup=$startupPresent."
}
[IO.File]::Delete($marker)
[IO.Directory]::Delete($target)
[IO.Directory]::Delete($testRoot)
Write-Host 'Custom install, in-place update, conflicting path and registered uninstall passed.'
