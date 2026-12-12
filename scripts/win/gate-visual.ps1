# 视觉回归冒烟（Windows）：与 scripts/visual_smoke.sh 同一套判据——
# 跑示例时用 NATIVEGUI_FRAME_DUMP 逐帧落 PNG，取末帧与基线比像素。
# 抓的是绘制结果不是截屏，所以不需要桌面会话与录屏权限，会话 0 也能跑。
#
# 用法（在仓库根）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts/win/gate-visual.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts/win/gate-visual.ps1 -Update
param(
  [switch]$Update,
  [string[]]$Examples = @('hello', 'system', 'canvas', 'theme-playground')
)
$ErrorActionPreference = 'Continue'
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
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $repo
# scp 到 C:\natigui 落位时相对定位越过盘根得空串：非仓库则钉到同步落点
if (-not $repo -or -not (Test-Path (Join-Path $repo 'gui'))) {
  $repo = "C:\natigui\repo"
  Set-Location $repo
}
$base = Join-Path $repo '测试文档\视觉基线\win'
New-Item -ItemType Directory -Force $base | Out-Null
$fail = 0

foreach ($e in $Examples) {
  Write-Output "== visual: $e (win)"
  $buildLog = & moon build "examples/$e" --target native 2>&1
  if ($LASTEXITCODE -ne 0) {
    Write-Output "  FAIL 构建失败"; $buildLog | Select-Object -Last 5; $fail = 1; continue
  }
  $exe = Join-Path $repo "_build\native\debug\build\NoahLiu\native-gui-examples-$e\native-gui-examples-$e.exe"
  if (-not (Test-Path $exe)) {
    $exe = (Get-ChildItem (Join-Path $repo '_build') -Recurse -Filter "native-gui-examples-$e.exe" -ErrorAction SilentlyContinue |
      Select-Object -First 1).FullName
  }
  if (-not $exe -or -not (Test-Path $exe)) { Write-Output "  FAIL 找不到构建产物"; $fail = 1; continue }
  $dump = Join-Path $env:TEMP "visual-$e-$([guid]::NewGuid().ToString('N'))"
  New-Item -ItemType Directory -Force $dump | Out-Null
  $env:NATIVEGUI_FRAME_DUMP = $dump
  $p = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden
  Start-Sleep -Seconds 6
  if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Milliseconds 500
  Remove-Item Env:NATIVEGUI_FRAME_DUMP -ErrorAction SilentlyContinue
  $frames = Get-ChildItem $dump -Filter *.png -ErrorAction SilentlyContinue | Sort-Object Name
  if ($frames.Count -eq 0) { Write-Output "  FAIL 没产出帧"; $fail = 1; continue }
  $last = $frames[-1].FullName
  # 帧自检：空白/纯色帧不写基线、也不判一致
  $sanity = & python (Join-Path $repo 'scripts\png_diff.py') --sanity $last 2>&1
  $sanity | ForEach-Object { Write-Output "  $_" }
  if ($LASTEXITCODE -ne 0) { Write-Output "  FAIL 帧自检未过(疑似空白帧)"; $fail = 1; continue }
  $target = Join-Path $base "$e.png"
  if ($Update) {
    Copy-Item $last $target -Force
    Write-Output "  UPDATE 基线 -> $target"
    continue
  }
  if (-not (Test-Path $target)) { Write-Output "  SKIP 无基线（先 -Update）: $target"; continue }
  $out = & python (Join-Path $repo 'scripts\png_diff.py') $target $last --diff-out (Join-Path $env:TEMP "visual-$e-diff.png") 2>&1
  $out | ForEach-Object { Write-Output "  $_" }
  if ($LASTEXITCODE -ne 0) { Write-Output "  FAIL 视觉差异超阈值"; $fail = 1 }
}
Write-Output "VISUAL-EXIT $fail"
exit $fail
