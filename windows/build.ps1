# Builds Eave on Windows itself, as build.sh does in Docker. Needs Blood, LLVM and the Visual Studio Build Tools.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)
$out = "$PWD\dist\windows"
New-Item -ItemType Directory -Force $out | Out-Null
function Run { & $args[0] $args[1..($args.Count - 1)]; if ($LASTEXITCODE) { throw "$($args[0]) failed with $LASTEXITCODE" } }
Run blood build eave.main -o "$out\Eave.exe"
# The build that takes pretend touches is made from a copy.
$copy = Join-Path ([IO.Path]::GetTempPath()) "eave-test-$PID"
New-Item -ItemType Directory $copy | Out-Null
Copy-Item *.blood, package.lock, native, icon $copy -Recurse
$manifest = [IO.File]::ReadAllText("$copy\package.blood")
$touchy = $manifest.Replace('"-D_UNICODE"]', '"-D_UNICODE", "-DEAVE_TEST_TOUCH"]')
if ($touchy -eq $manifest) { throw 'package.blood has changed: no place for the test flag' }
[IO.File]::WriteAllText("$copy\package.blood", $touchy)
Push-Location $copy
try { Run blood build eave.main -o "$out\eave-test.exe" } finally { Pop-Location; Remove-Item -Recurse -Force $copy }
$flags = '-std=c23', '-O1', '-Wall', '-Wextra', '-DUNICODE', '-D_UNICODE'
Run clang @flags native/edge_win_test.c -o "$out\native-test.exe"
Run clang @flags native/touch_win.c -luser32 -o "$out\touch.exe"
