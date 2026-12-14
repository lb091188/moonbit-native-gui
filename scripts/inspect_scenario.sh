#!/usr/bin/env bash
# mng inspect / mcp 端到端（进程级）：MNG_INSPECT=1 起 hello → inspect
# tree / style / shot 取数对账 → mcp stdio initialize / tools/list / tools/call
# 三行全链。断言的是「真应用起着」的检查通道——单测（insp / mngui / mcp）
# 覆盖协议拼装，覆盖不到 socket 全链、服务端 TSV 列序与注入开关。
# 对应用例：HL-5.1（原 HL-5.2～5.4 / HL-5.8 已并入该条，见测试用例.md 附录 G）。
# 不在 CI、只本地（同 mng_scenario.sh 口径，local_ci.sh mac 腿承载）。
#
# 需要：moon 在 PATH；有显示服务（mac 直接跑，Linux 用 xvfb-run 包一层）。
# 用法：scripts/inspect_scenario.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

APP_DIR="$ROOT/examples/hello"
WORK="$ROOT/.mng-inspect"
PASS=0
FAIL=0
ok() { echo "  OK   $*"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL + 1)); }

# app id 与应用侧注入、inspect / mcp 侧推导必须同源——从 mng.toml 读，不写死
APP_ID="$(grep '^app-id' "$APP_DIR/mng.toml" | head -1 | sed 's/.*= *"//; s/"$//')"
if [ -z "$APP_ID" ]; then
  echo "FAIL 读不到 $APP_DIR/mng.toml 的 app-id"
  exit 1
fi

APP_PID=""
cleanup() {
  if [ -n "$APP_PID" ] && kill -0 "$APP_PID" 2>/dev/null; then
    kill -TERM "$APP_PID" 2>/dev/null || true
    for _ in 1 2 3 4 5; do
      kill -0 "$APP_PID" 2>/dev/null || break
      sleep 0.3
    done
    kill -9 "$APP_PID" 2>/dev/null || true
  fi
  # 兜底清真应用进程（moon run 的子进程不在 APP_PID 跟踪内）
  pkill -9 -f "native-gui-examples-hello" 2>/dev/null || true
  rm -rf "$WORK" 2>/dev/null
}
trap cleanup EXIT

echo "== mng inspect / mcp 端到端 app=${APP_ID} =="

# ---- 1. mng 可执行 ----------------------------------------------------------
MNG="${MNG_BIN:-}"
if [ -z "$MNG" ]; then
  moon build tools/native-gui-tools/mng --target native >/dev/null 2>&1
  for cand in \
    _build/native/debug/build/NoahLiu/native-gui-tools/mng/mng.exe \
    _build/native/release/build/NoahLiu/native-gui-tools/mng/mng.exe; do
    [ -x "$ROOT/$cand" ] && MNG="$ROOT/$cand" && break
  done
fi
if [ -z "$MNG" ] || [ ! -x "$MNG" ]; then
  bad "找不到 mng 可执行文件（先 moon build tools/native-gui-tools/mng --target native）"
  echo "== 结果：$PASS 过 / $FAIL 红 =="
  exit 1
fi
ok "mng: $MNG"

# ---- 2. MNG_INSPECT=1 起应用 ------------------------------------------------
rm -rf "$WORK"
mkdir -p "$WORK"
(
  cd "$APP_DIR" &&
    MNG_INSPECT=1 MNG_INSPECT_APP="$APP_ID" exec moon run . </dev/null
) >"$WORK/app.log" 2>&1 &
APP_PID=$!
ok "应用起中（MNG_INSPECT=1）pid=$APP_PID"

# ---- 3. inspect tree：就绪轮询 + 列头断言（HL-5.1）--------------------------
ready=""
for _ in $(seq 1 60); do
  if (cd "$APP_DIR" && "$MNG" inspect tree) >"$WORK/tree.out" 2>/dev/null; then
    ready=1
    break
  fi
  sleep 1
done
if [ -z "$ready" ]; then
  bad "inspect tree 60s 未就绪（应用没起来或监听没开）"
  tail -5 "$WORK/app.log"
  echo "== 结果：$PASS 过 / $FAIL 红 =="
  exit 1
fi
ok "应用就绪，inspect 连上"

head -1 "$WORK/tree.out" | grep -q $'^#kind\trole\tname\tid\tparent\tx\ty\tw\th\tstate\tvalue\ttext\tenabled$' \
  && ok "tree 列头 13 列齐" || { bad "tree 列头不符"; head -1 "$WORK/tree.out"; }

[ "$(wc -l <"$WORK/tree.out")" -ge 2 ] \
  && ok "tree 有数据行" || bad "tree 只有列头"

awk -F'\t' 'NR>1 && $1 ~ /^ui-/ { f = 1 } END { exit !f }' "$WORK/tree.out" \
  && ok "组件视图含 ui- 模板标签行" || bad "组件视图无 ui- 行"

# ---- 4. tree --full 对照：全量 ≥ 组件视图（HL-5.8）--------------------------
(cd "$APP_DIR" && "$MNG" inspect tree --full) >"$WORK/tree_full.out" 2>/dev/null \
  && [ "$(wc -l <"$WORK/tree_full.out")" -ge "$(wc -l <"$WORK/tree.out")" ] \
  && ok "tree --full 行数 ≥ 组件视图（HL-5.8）" \
  || { bad "tree --full 行数反而少（HL-5.8）"; wc -l "$WORK/tree.out" "$WORK/tree_full.out"; }

# ---- 5. inspect style：五字段读数（HL-5.2）---------------------------------
ID="$(awk -F'\t' 'NR == 2 { print $4; exit }' "$WORK/tree.out")"
if [ -n "$ID" ]; then
  (cd "$APP_DIR" && "$MNG" inspect style "$ID") >"$WORK/style.out" 2>/dev/null
  missing=""
  for f in background color border_color border_width border_radius; do
    grep -q "^$f	" "$WORK/style.out" || missing="$missing $f"
  done
  [ -z "$missing" ] \
    && ok "style $ID 五字段齐（HL-5.2）" \
    || { bad "style 缺字段:$missing"; cat "$WORK/style.out"; }
else
  bad "tree 首数据行取不到 id，style 跳不了"
fi

# ---- 6. inspect shot：PNG 落盘（HL-5.2）------------------------------------
(cd "$APP_DIR" && "$MNG" inspect shot "$WORK/shot.png") >"$WORK/shot.out" 2>/dev/null
magic="$(head -c 4 "$WORK/shot.png" 2>/dev/null | od -An -tx1 | tr -d ' \n')"
if [ "$magic" = "89504e47" ]; then
  ok "shot PNG 落盘"
else
  bad "shot 未出 PNG"
  cat "$WORK/shot.out"
fi

# ---- 7. mcp stdio 三行全链（HL-5.3～5.4）-----------------------------------
REQ="$WORK/req.jsonl"
cat >"$REQ" <<'EOF'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"scenario","version":"0"}}}
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"inspector_tree","arguments":{}}}
EOF
(
  cd "$APP_DIR" &&
    perl -e 'alarm shift @ARGV; exec @ARGV' 90 "$MNG" mcp \
      <"$REQ" >"$WORK/mcp.out" 2>"$WORK/mcp.log"
)
if [ $? -ne 0 ]; then
  bad "mng mcp 异常退出"
  tail -3 "$WORK/mcp.log"
fi

grep -q '"id":1.*mng-inspector' "$WORK/mcp.out" \
  && ok "mcp initialize 回 serverInfo（HL-5.3）" \
  || { bad "mcp initialize 无 serverInfo"; head -2 "$WORK/mcp.out"; }

mt=""
for t in inspector_tree inspector_style inspector_shot; do
  grep -q "$t" "$WORK/mcp.out" || mt="$mt $t"
done
[ -z "$mt" ] \
  && ok "mcp tools/list 三工具齐（HL-5.3）" \
  || bad "mcp tools/list 缺:$mt"

if grep -q '"id":3' "$WORK/mcp.out" \
  && ! grep -q '"id":3.*"isError":true' "$WORK/mcp.out" \
  && grep -q '"id":3.*kind' "$WORK/mcp.out"; then
  ok "mcp tools/call inspector_tree 全链（HL-5.4）"
else
  bad "mcp tools/call 失败"
  grep '"id":3' "$WORK/mcp.out" | head -c 300
  echo
fi

echo
echo "== 结果：$PASS 过 / $FAIL 红 =="
[ "$FAIL" -eq 0 ]
