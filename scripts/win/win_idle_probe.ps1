# win 空闲动画预读数:后台起 components、60 秒双采样 CPU/内存、杀进程、自删。
# 无头 ssh 会话口径——窗口在非交互会话创建,读数失真则弃用、留真机桌面复验。
$env:USERPROFILE = "C:\Users\Administrator"
$env:HOME = "C:\Users\Administrator"
$env:MOON_HOME = "C:\Users\Administrator\.moon"
$env:Path = "C:\Users\Administrator\.moon\bin;$env:Path"
$exe = "C:\natigui\repo\_build\native\debug\build\NoahLiu\native-gui-examples-components\native-gui-examples-components.exe"
if (-not (Test-Path $exe)) { Write-Output "EXE-NOT-FOUND"; Remove-Item $PSCommandPath -ErrorAction SilentlyContinue; exit 1 }
$p = Start-Process -FilePath $exe -PassThru
Start-Sleep -Seconds 8
if ($p.HasExited) { Write-Output "PROC-EXITED-EARLY code=$($p.ExitCode)"; Remove-Item $PSCommandPath -ErrorAction SilentlyContinue; exit 1 }
$s1 = Get-Process -Id $p.Id
$c1 = $s1.TotalProcessorTime.TotalMilliseconds
$w1 = $s1.WorkingSet64
Start-Sleep -Seconds 60
$s2 = Get-Process -Id $p.Id
$c2 = $s2.TotalProcessorTime.TotalMilliseconds
$w2 = $s2.WorkingSet64
Stop-Process -Id $p.Id -Force
$cpuPct = [math]::Round((($c2 - $c1) / 1000.0) / 60.0 * 100.0, 2)
Write-Output ("IDLE-READ cpu_pct=" + $cpuPct + " mem_mb1=" + [math]::Round($w1/1MB,1) + " mem_mb2=" + [math]::Round($w2/1MB,1))
Remove-Item $PSCommandPath -ErrorAction SilentlyContinue
