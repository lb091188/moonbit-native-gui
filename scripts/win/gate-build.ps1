# moon toolchain root: USERPROFILE is unreliable in ssh sessions, probe .moon\bin\moon.exe
$moonRoot = $env:USERPROFILE
if (-not $moonRoot -or -not (Test-Path (Join-Path $moonRoot ".moon\bin\moon.exe"))) {
  $hit = Get-ChildItem C:\Users -Directory | Where-Object { Test-Path (Join-Path $_.FullName ".moon\bin\moon.exe") } | Select-Object -First 1
  if ($hit) { $moonRoot = $hit.FullName }
}
$env:USERPROFILE = $moonRoot
$env:HOME = $moonRoot
$env:MOON_HOME = Join-Path $moonRoot ".moon"
$env:Path = (Join-Path $moonRoot ".moon\bin") + ";" + $env:Path
$env:Path = "C:\natigui\repo\modules\ffmpeg-mbt\vendor\win\bin;$env:Path"
$vc = "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
$env:MNG_WGPU_LIB = "off"
$env:NATIVE_GUI_SKIP_VENDOR = "1"
cmd /c "`"$vc`" >NUL 2>&1 && cd /d C:\natigui\repo\gui && moon build --target native && cd /d C:\natigui\repo && moon build examples/hello --target native && cd /d C:\natigui\repo\tools\native-gui-tools && moon build mng --target native --release"
"build exit: $LASTEXITCODE"
