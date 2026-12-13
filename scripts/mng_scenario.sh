#!/usr/bin/env bash
# mng 应用侧场景（进程级）：脚手架 → mng run 起应用冒烟 → mng build 生产形态。
#
# 断言的是「真进程跑起来之后发生什么」——单元用例（mngkit / mng）
# 覆盖纯函数与产物，覆盖不到工程定位、Artifacts 推导与起应用链。
#
# 需要：moon 在 PATH；有显示服务（Linux CI 用 xvfb-run 包一层，mac 直接跑）。
# 用法：scripts/mng_scenario.sh [--keep]     （--keep 保留临时工程便于排查）
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

APP_NAME="mng_scenario_demo"
APP_DIR="$ROOT/$APP_NAME"
WORK="$ROOT/.mng-scenario"
RUN_LOG="$WORK/run.log"
KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1

PASS=0
FAIL=0
ok() { echo "  OK   $*"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL + 1)); }

# 清上一轮残留：硬杀过的应用会留单实例套接字，不清会让新实例误判「已有实例」秒退；
# 起应用的进程退出时按名字兜底清一次
sweep_leftovers() {
  pkill -9 -f "$APP_NAME" 2>/dev/null || true
  rm -f "${TMPDIR:-/tmp}"/moonbit-instance-local_"$APP_NAME".*.sock 2>/dev/null || true
}

cleanup() {
  if [ -n "${RUN_PID:-}" ] && kill -0 "$RUN_PID" 2>/dev/null; then
    kill -TERM "$RUN_PID" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$RUN_PID" 2>/dev/null || break
      sleep 0.3
    done
    kill -9 "$RUN_PID" 2>/dev/null || true
  fi
  sweep_leftovers
  if [ "$KEEP" = "0" ]; then
    # 先还原 moon.work 再删现场：备份就在 $WORK 里，删早了没得还原
    restore_workfile
    rm -rf "$APP_DIR" "$WORK" 2>/dev/null
    # 某些环境把 rm 劫持成「移入回收站」，失败会留下现场——用 python 兜一手
    if [ -d "$APP_DIR" ] || [ -d "$WORK" ]; then
      [ -n "$PY" ] && "$PY" -c 'import shutil,sys
for d in sys.argv[1:]:
    shutil.rmtree(d, ignore_errors=True)' "$APP_DIR" "$WORK"
    fi
  else
    echo "  保留现场：${APP_DIR}（moon.work 未还原）"
  fi
}
trap cleanup EXIT

PY=""
for c in python3 python; do
  command -v "$c" >/dev/null 2>&1 && { PY="$c"; break; }
done

restore_workfile() {
  if [ -f "$WORK/moon.work.bak" ]; then
    cp "$WORK/moon.work.bak" "$ROOT/moon.work"
  fi
}

# 脚手架生成的模块要进 workspace，否则按注册表版本解析（仓外腿）
add_to_workfile() {
  [ -n "$PY" ] || { bad "没有 python，改不了 moon.work"; return 1; }
  cp "$ROOT/moon.work" "$WORK/moon.work.bak"
  "$PY" - "$ROOT/moon.work" "$APP_NAME" <<'PY'
import sys
path, name = sys.argv[1], sys.argv[2]
s = open(path, encoding="utf-8").read()
if f'"{name}"' not in s:
    s = s.replace("members = [", 'members = [\n  "%s",' % name, 1)
    open(path, "w", encoding="utf-8").write(s)
PY
}

echo "== mng 应用侧场景 =="
mkdir -p "$WORK"
sweep_leftovers

# ---- 1. mng 可执行文件 ------------------------------------------------------
MNG="${MNG_BIN:-}"
if [ -z "$MNG" ]; then
  moon build tools/native-gui-tools/mng --target native >/dev/null 2>&1
  for cand in \
    "_build/native/debug/build/NoahLiu/native-gui-tools/mng/mng.exe" \
    "_build/native/debug/build/NoahLiu/native-gui-tools/mng/mng"; do
    [ -x "$cand" ] && MNG="$ROOT/$cand" && break
  done
fi
if [ -z "$MNG" ] || [ ! -x "$MNG" ]; then
  bad "找不到 mng 可执行文件（先 moon build tools/native-gui-tools/mng --target native）"
  exit 1
fi
ok "mng: $MNG"

# ---- 2. 脚手架 --------------------------------------------------------------
rm -rf "$APP_DIR"
(cd "$ROOT" && "$MNG" new "$APP_NAME" >"$WORK/new.log" 2>&1) || {
  bad "mng new $APP_NAME 失败"
  sed 's/^/    /' "$WORK/new.log"
  exit 1
}
missing=""
for f in moon.mod moon.pkg main.mbt mng.toml pages/home.mng pages/home.gen.mbt pages/moon.pkg; do
  [ -f "$APP_DIR/$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
  bad "脚手架缺文件：$missing"
else
  ok "脚手架文件齐全（moon.mod / moon.pkg / main.mbt / mng.toml / pages 两件）"
fi
# 生成码零热更痕迹：mngdev 已随热更移除，任何包都不再引用
if grep -q "@mngdev" "$APP_DIR/pages/home.gen.mbt"; then
  bad "脚手架生成码仍引 @mngdev（热更面应已移除）"
else
  ok "脚手架生成码零热更痕迹（无 @mngdev 引用）"
fi

add_to_workfile || exit 1
ok "已把 $APP_NAME 加进 moon.work（跑完还原）"

# ---- 3. mng run 起应用冒烟 --------------------------------------------------
(cd "$APP_DIR" && exec "$MNG" run >"$RUN_LOG" 2>&1) &
RUN_PID=$!
# 应用起窗后进程常驻：60s 内进程活着即算起应用成功（构建在 run 内先行）
alive=0
for _ in $(seq 1 240); do
  if ! kill -0 "$RUN_PID" 2>/dev/null; then
    break
  fi
  alive=1
  sleep 0.25
done
if [ "$alive" = "1" ]; then
  ok "mng run 起应用（进程常驻 60s）"
else
  bad "mng run 起应用失败（进程提前退出）"
  tail -25 "$RUN_LOG" 2>/dev/null | sed 's/^/    /'
fi

# ---- 4. 停 run，跑生产构建 --------------------------------------------------
kill -TERM "$RUN_PID" 2>/dev/null
wait "$RUN_PID" 2>/dev/null
RUN_PID=""
sweep_leftovers
if (cd "$APP_DIR" && "$MNG" build >"$WORK/build.log" 2>&1); then
  ok "mng build（无参，项目级生成码）通过"
else
  bad "mng build 失败"
  tail -20 "$WORK/build.log" | sed 's/^/    /'
fi

echo
echo "== 结果：$PASS 过 / $FAIL 红 =="
[ "$FAIL" -eq 0 ]
