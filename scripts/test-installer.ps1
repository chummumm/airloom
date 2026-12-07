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

function Run-Setup([string]$executable, [string]$arguments) {
    $process = Start-Process -FilePath $executable -ArgumentList $arguments -PassThru
    if (-not $process.WaitForExit(90000)) { $process.Kill($true); throw "Setup timed out: $executable" }
    $process.ExitCode
}

function Invoke-UpdateWizard {
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $process = Start-Process $setup -ArgumentList '/SP- /NORESTART' -PassThru
    $desktop = [System.Windows.Automation.AutomationElement]::RootElement
    $isWizard = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'TWizardForm')
    $clickedUpdate = $false
    $deadline = [datetime]::UtcNow.AddSeconds(90)
    try {
        while (-not $process.HasExited -and [datetime]::UtcNow -lt $deadline) {
            Start-Sleep -Milliseconds 250
            foreach ($window in $desktop.FindAll([System.Windows.Automation.TreeScope]::Children, $isWizard)) {
                if ($window.Current.Name -notlike '*Airloom*') { continue }
                $visible = @($window.FindAll([System.Windows.Automation.TreeScope]::Descendants,
                    [System.Windows.Automation.Condition]::TrueCondition) | Where-Object { -not $_.Current.IsOffscreen })
                $buttons = @($visible | Where-Object { $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button })
                if (-not $clickedUpdate) {
                    $button = $buttons | Where-Object { $_.Current.Name.Replace('&','') -eq 'Update' } | Select-Object -First 1
                    if (-not $button) { continue }
                    $clickedUpdate = $true
                } else {
                    $button = $buttons | Where-Object { $_.Current.Name.Replace('&','') -eq 'Finish' } | Select-Object -First 1
                    if (-not $button) { continue }
                    foreach ($box in ($visible | Where-Object { $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::CheckBox })) {
                        $toggle = $box.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
                        if ($toggle.Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On) { $toggle.Toggle() }
                    }
                }
                $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                break
            }
        }
        if (-not $clickedUpdate -or -not $process.HasExited -or $process.ExitCode -ne 0) { throw 'Direct update wizard did not complete.' }
    } finally {
        if (-not $process.HasExited) { $process.Kill($true) }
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
    $after = Get-ItemProperty -LiteralPath $registration
    if ($after.'Inno Setup: App Path' -ne $target -or $after.UninstallString -ne $record.UninstallString -or
        (Get-ItemPropertyValue $runKey Airloom) -ne $startup) {
        throw 'Update changed the path, uninstaller or app-managed startup setting.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $target 'Airloom.exe'))) { throw 'Updated application is missing.' }
} finally {
    if ((Run-Setup $uninstaller $silent) -ne 0) { throw 'Registered uninstaller failed.' }
}
if ((Test-Path -LiteralPath $registration) -or (Test-Path -LiteralPath (Join-Path $target 'Airloom.exe')) -or
    (Get-ItemProperty $runKey -Name Airloom -ErrorAction SilentlyContinue) -or -not (Test-Path -LiteralPath $marker)) {
    throw 'Uninstall did not clean the registered installation correctly.'
}
[IO.File]::Delete($marker)
[IO.Directory]::Delete($target)
[IO.Directory]::Delete($testRoot)
Write-Host 'Custom install, in-place update, conflicting path and registered uninstall passed.'
