# win10 无头探针:frame_cost_probe release 读数(数据驱动局部重绘批 1 判据的 Windows 腿补齐)
# 环境四件套照 gate-build.ps1;跑完自删。
$env:USERPROFILE = "C:\Users\Administrator"
$env:HOME = "C:\Users\Administrator"
$env:MOON_HOME = "C:\Users\Administrator\.moon"
$env:Path = "C:\Users\Administrator\.moon\bin;$env:Path"
$env:Path = "C:\natigui\repo\modules\ffmpeg-mbt\vendor\win\bin;$env:Path"
$vc = "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
cmd /c "`"$vc`" >NUL 2>&1 && cd /d C:\natigui\repo && moon run experiment/frame_cost_probe --release"
"probe exit: $LASTEXITCODE"
Remove-Item -Force $PSCommandPath -ErrorAction SilentlyContinue
