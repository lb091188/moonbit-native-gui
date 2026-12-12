#!/usr/bin/env bash
# 无头视觉回归：跑 experiment/visual_probe（uitest 纯内存渲染，不建窗口、不要
# 显示服务），比对「组件树 → 像素」这一段。与 visual_smoke.sh 分工：
#   visual_headless：组件树渲染，任何 runner 可跑（含无桌面 CI），最快最稳
#   visual_smoke   ：真窗口 + FRAME_DUMP，额外覆盖窗口与 present 层
#
# 用法：
#   bash scripts/visual_headless.sh            # 比对
#   bash scripts/visual_headless.sh --update   # 写/更新基线
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1
case "$(uname -s)" in
  Darwin) PLAT=mac ;;
  Linux) PLAT=linux ;;
  MINGW*|MSYS*|CYGWIN*) PLAT=win ;;
  *) PLAT=unknown ;;
esac
BASE="测试文档/视觉基线/$PLAT/components-headless.png"
TOL="${TOL:-8}"
MAX_RATIO="${MAX_RATIO:-0.002}"
UPDATE=0
[ "${1:-}" = "--update" ] && UPDATE=1

mkdir -p "$(dirname "$BASE")"
out=$(mktemp -d "/tmp/vheadless.XXXXXX")
if ! VISUAL_OUT="$out" moon run experiment/visual_probe >"$out/run.log" 2>&1; then
  echo "FAIL 探针运行失败"; tail -5 "$out/run.log"; exit 1
fi
png="$out/components.png"
[ -f "$png" ] || { echo "FAIL 没产出 PNG"; tail -5 "$out/run.log"; exit 1; }

if python3 scripts/png_diff.py --sanity "$png" | sed 's/^/  /'; then :; else
  echo "FAIL 帧自检未过（疑似空白帧）"; exit 1
fi

if [ "$UPDATE" = "1" ]; then
  cp "$png" "$BASE"
  echo "UPDATE 基线 -> $BASE"
  exit 0
fi
[ -f "$BASE" ] || { echo "SKIP 无基线（先 --update）: $BASE"; exit 0; }
python3 scripts/png_diff.py "$BASE" "$png" --tol "$TOL" --max-ratio "$MAX_RATIO" \
  --diff-out /tmp/visual-headless-diff.png | sed 's/^/  /'
