# Runs the Windows tests on Windows itself. Run build.ps1 first. It puts its own settings in place of yours, so it
# only runs on a machine made for testing.
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'This replaces the settings of Eave. Set CI=1 if that is fine here.' }
$here = $PSScriptRoot
$out = Join-Path (Split-Path $here) 'dist\windows'
New-Item -ItemType Directory -Force "$out\shots", "$env:APPDATA\Eave" | Out-Null
Copy-Item "$here\settings.json" "$env:APPDATA\Eave\settings.json"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($name) {
    $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $i = New-Object Drawing.Bitmap $b.Width, $b.Height
    $g = [Drawing.Graphics]::FromImage($i)
    $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
    $i.Save("$out\shots\$name.png")
}
$bad = $false
& "$out\native-test.exe"; if ($LASTEXITCODE) { $bad = $true }
$app = Start-Process "$out\eave-test.exe" -PassThru -RedirectStandardError "$out\eave.log"
Start-Sleep 8
if ($app.HasExited) { Write-Host "Eave ended with $($app.ExitCode)"; Get-Content "$out\eave.log"; exit 1 }
Shot 'window'
& "$out\touch.exe"; if ($LASTEXITCODE) { $bad = $true }
$t = Start-Process "$out\touch.exe" 'launcher 4' -PassThru
Start-Sleep 4
Shot 'launcher'
$t.WaitForExit()
# At rest it should use next to nothing.
$app.Refresh(); $was = $app.TotalProcessorTime; Start-Sleep 10; $app.Refresh()
$used = ($app.TotalProcessorTime - $was).TotalMilliseconds
Write-Host "at rest: $used ms of processor in 10 s, $([int]($app.WorkingSet64 / 1MB)) MB of memory"
if ($used -gt 500) { $bad = $true }
$second = Start-Process "$out\eave-test.exe" -PassThru
if (-not $second.WaitForExit(10000)) { Write-Host 'FAILED: a second copy keeps running'; $second.Kill(); $bad = $true }
if ($app.HasExited) { Write-Host 'FAILED: Eave ended by itself'; $bad = $true } else { $app.Kill() }
exit [int]$bad
