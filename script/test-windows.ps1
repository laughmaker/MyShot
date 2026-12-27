$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Requires an isolated GitHub runner.' }
$setup = Get-ChildItem -Path release -Filter '*.exe' -File
if ($setup.Count -ne 1) { throw 'Expected one installer.' }
$dir = Join-Path $env:RUNNER_TEMP 'MyShot Test'
if (Test-Path $dir) { throw 'The installation test directory must be new.' }
function Invoke-TestProcess([string]$filePath, [string]$arguments) {
    $job = Start-Process -FilePath $filePath -ArgumentList $arguments -PassThru
    if (!$job.WaitForExit(90000)) { throw "Timed out running $filePath" }
    if ($job.ExitCode -ne 0) { throw "Failed running $filePath ($($job.ExitCode))" }
}
Invoke-TestProcess $setup.FullName ('/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR="' + $dir + '"')
$worker = Join-Path $dir 'nsh\assets\worker\ShotEngine.exe'
if (!(Test-Path "$dir\nsh\assets\licenses\NSH-LICENSE-APACHE.txt")) { throw 'License missing' }
Invoke-TestProcess $worker '--self-test'
Write-Output 'Installed editor passed drawing, stitching, export and text drag checks.'
$hostProcess = Start-Process -FilePath "$dir\MyShot.exe" -PassThru
try {
    for ($i = 0; $i -lt 120; $i++) {
        Start-Sleep -Milliseconds 250
        $hostProcess.Refresh()
        if ($hostProcess.HasExited) { throw "Host exited early ($($hostProcess.ExitCode))" }
        if ($hostProcess.MainWindowHandle -ne 0 -and $hostProcess.MainWindowTitle -like '*MyShot*') { break }
    }
    if (!$hostProcess.MainWindowHandle -or $hostProcess.MainWindowTitle -notlike '*MyShot*') { throw 'No MyShot window' }
    Write-Output "Installed window appeared: $($hostProcess.MainWindowTitle)"
    [void]$hostProcess.CloseMainWindow()
    if (!$hostProcess.WaitForExit(12000)) { throw 'MyShot did not exit on close' }
} finally {
    if (!$hostProcess.HasExited) { Stop-Process -Id $hostProcess.Id }
}
$uninstaller = Join-Path $dir 'unins000.exe'
Invoke-TestProcess $uninstaller '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
if (Test-Path "$dir\MyShot.exe") { throw 'Uninstall left the executable behind.' }
Get-FileHash -Path $setup.FullName -Algorithm SHA256 | Format-List
