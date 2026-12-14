#!/usr/bin/env bash
# 视觉回归冒烟：跑示例 → 库内 NATIVEGUI_FULLPAGE_DUMP 把根滚动容器按全内容高
# 重画成整页长图（无滚动容器回退视口帧；第 60 帧起落盘）→ 与基线比对。
# 与只截视口一屏的旧口径不同，滚动区外的内容也进像素比对。不依赖屏幕录制
# 权限，也不需要桌面会话（帧是绘制结果，不是截屏），所以 mac / linux(xvfb) /
# win 三平台同一条脚本。
#
# 用法：
#   bash scripts/visual_smoke.sh hello            # 比对
#   bash scripts/visual_smoke.sh hello --update   # 写/更新基线
#   bash scripts/visual_smoke.sh hello system     # 多个示例
#   FRAMES=4 SECS=6 bash scripts/visual_smoke.sh hello   # 调帧数与时长
#
# 基线：测试文档/视觉基线/<平台>/<示例>.png（整页长图口径，2026-12-14 起）
# 判据：scripts/png_diff.py（差异像素比 <= MAX_RATIO，默认 0.2%）
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

platform() {
  case "$(uname -s)" in
    Darwin) echo mac ;;
    Linux) echo linux ;;
    MINGW*|MSYS*|CYGWIN*) echo win ;;
    *) echo unknown ;;
  esac
}
PLAT=$(platform)
BASE_DIR="测试文档/视觉基线/$PLAT"
FRAMES="${FRAMES:-3}"
SECS="${SECS:-6}"
MAX_RATIO="${MAX_RATIO:-0.002}"
TOL="${TOL:-8}"
UPDATE=0
names=()
for a in "$@"; do
  if [ "$a" = "--update" ]; then UPDATE=1; else names+=("$a"); fi
done
[ ${#names[@]} -eq 0 ] && names=(hello)
mkdir -p "$BASE_DIR"

fail=0
for name in "${names[@]}"; do
  echo "== visual: $name ($PLAT)"
  if ! moon build "examples/$name" --target native >/tmp/visual-build-$name.log 2>&1; then
    echo "  FAIL 构建失败（见 /tmp/visual-build-$name.log）"; fail=1; continue
  fi
  bin="_build/native/debug/build/NoahLiu/native-gui-examples-$name/native-gui-examples-$name.exe"
  [ -x "$bin" ] || bin=$(find _build/native/debug/build -type f -name "*examples-$name*" 2>/dev/null | head -1)
  if [ -z "$bin" ]; then
    echo "  FAIL 找不到构建产物"; fail=1; continue
  fi
  dump=$(mktemp -d "/tmp/visual-$name.XXXXXX")
  NATIVEGUI_FRAME_DUMP="$dump" NATIVEGUI_FULLPAGE_DUMP="$dump" "$bin" >"$dump/run.log" 2>&1 &
  pid=$!
  # 等 fullpage.png（整页长图，60 帧起落盘；VM 档 60 帧可到 ~3s）或超时
  for _ in $(seq 1 "$SECS"); do
    sleep 1
    [ -f "$dump/fullpage.png" ] && break
  done
  sleep 1
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  # 整页长图优先；FULLPAGE 档没等到（示例起太快退出等）回退视口最后一帧
  if [ -f "$dump/fullpage.png" ]; then
    last="$dump/fullpage.png"
  else
    last=$(ls -t "$dump"/*.png 2>/dev/null | head -1)
  fi
  if [ -z "$last" ]; then
    echo "  FAIL 没产出帧（启动即退？见 $dump/run.log）"; fail=1; continue
  fi
  # 帧自检：空白/纯色帧既不写基线，也不判「与基线一致」——否则启动瞬间的
  # 空帧一旦入库，之后永远 PASS。
  if python3 scripts/png_diff.py --sanity "$last" > "/tmp/visual-$name-sanity.log" 2>&1; then
    sed 's/^/  /' "/tmp/visual-$name-sanity.log"
  else
    sed 's/^/  /' "/tmp/visual-$name-sanity.log"
    echo "  FAIL 帧自检未过（疑似空白帧，见 $dump/run.log）"; fail=1; continue
  fi
  if [ "$UPDATE" = "1" ]; then
    cp "$last" "$BASE_DIR/$name.png"
    echo "  UPDATE 基线 -> $BASE_DIR/$name.png"
    continue
  fi
  base="$BASE_DIR/$name.png"
  if [ ! -f "$base" ]; then
    echo "  SKIP 无基线（先跑 --update）: $base"
    continue
  fi
  if python3 scripts/png_diff.py "$base" "$last" --tol "$TOL" --max-ratio "$MAX_RATIO" \
      --diff-out "/tmp/visual-$name-diff.png" | sed 's/^/  /'; then
    :
  else
    echo "  FAIL 视觉差异超阈值（差异图 /tmp/visual-$name-diff.png）"; fail=1
  fi
  rm -rf "$dump"
done
exit $fail
