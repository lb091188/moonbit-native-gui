#!/usr/bin/env bash
# 发版前三件自动化核对（产物面，不碰真机观感）：
#   ① mng icons：ico / icns / iconset 产物档数与格式签名
#   ② mng package：.app + .dmg + .zip 三件齐、版本号与 mng.toml 一致
#   ③ mng publish --no-upload：update.json 的载体条目、url 形态、sha256 对账
# 都只在 mac 上跑（.icns/.app/.dmg 是 mac 形态）；Windows / Linux 产物腿仍归各自 CI。
# 用法：scripts/release_check.sh [--no-package]   （--no-package 复用已有 .mng/dist）
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

APP_DIR="$ROOT/examples/components"
WORK="${TMPDIR:-/tmp}/native-gui-release-check"
PASS=0
FAIL=0
ok() { echo "  OK   $*"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL + 1)); }

DO_PACKAGE=1
[ "${1:-}" = "--no-package" ] && DO_PACKAGE=0

rm -rf "$WORK"
mkdir -p "$WORK"

# ---- mng 可执行 ----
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
  echo "FAIL 找不到 mng 可执行文件（先 moon build tools/native-gui-tools/mng --target native）"
  exit 1
fi

VERSION="$(grep -E '^version' "$APP_DIR/mng.toml" | head -1 | sed 's/.*= *"//; s/"$//')"
[ -n "$VERSION" ] || { echo "FAIL 读不到 $APP_DIR/mng.toml 的 version"; exit 1; }

echo "== 发版前产物核对 version=${VERSION} =="

# ---- ① mng icons ----
ICON_SRC="$APP_DIR/assets/icon.png"
if [ -f "$ICON_SRC" ]; then
  "$MNG" icons "$ICON_SRC" -o "$WORK/icons" >"$WORK/icons.log" 2>&1 \
    || bad "mng icons 执行失败"
  STEM="$(basename "${ICON_SRC%.png}")"
  [ -f "$WORK/icons/$STEM.ico" ] \
    && ok "icons: ico 落盘" || bad "icons: 缺 $STEM.ico"
  if [ -f "$WORK/icons/$STEM.ico" ]; then
    file "$WORK/icons/$STEM.ico" | grep -qi "MS Windows icon resource" \
      && ok "icons: ico 格式签名正确" || { bad "icons: ico 格式不符"; file "$WORK/icons/$STEM.ico"; }
  fi
  # icns + iconset 是 mac 形态；非 mac 只要求 ico
  if [ "$(uname -s)" = "Darwin" ]; then
    [ -f "$WORK/icons/$STEM.icns" ] \
      && ok "icons: icns 落盘" || bad "icons: 缺 $STEM.icns"
    N_ICONSET=$(ls "$WORK/icons/$STEM.iconset"/*.png 2>/dev/null | wc -l | tr -d ' ')
    [ "$N_ICONSET" -ge 10 ] \
      && ok "icons: iconset 十档齐（$N_ICONSET 个）" \
      || bad "icons: iconset 档数不足（$N_ICONSET < 10）"
  fi
else
  bad "icons: 缺源图 $ICON_SRC"
fi

# ---- ② mng package ----
DIST="$APP_DIR/.mng/dist"
if [ "$DO_PACKAGE" = "1" ]; then
  ( cd "$APP_DIR" && "$MNG" package ) >"$WORK/package.log" 2>&1 \
    || { bad "mng package 执行失败"; tail -5 "$WORK/package.log"; }
fi
if [ -d "$DIST" ]; then
  APP_BUNDLE=$(ls -d "$DIST"/*.app 2>/dev/null | head -1)
  DMG=$(ls "$DIST"/*-"$VERSION"-darwin-*.dmg 2>/dev/null | head -1)
  ZIP=$(ls "$DIST"/*-"$VERSION"-darwin-*.zip 2>/dev/null | head -1)
  [ -n "$APP_BUNDLE" ] && ok "package: .app 在（$(basename "$APP_BUNDLE")）" || bad "package: 缺 .app"
  [ -n "$DMG" ] && ok "package: .dmg 在 版本 ${VERSION}" || bad "package: 缺 ${VERSION} 的 .dmg"
  [ -n "$ZIP" ] && ok "package: .zip 在 版本 ${VERSION}" || bad "package: 缺 ${VERSION} 的 .zip"

  # ---- ③ mng publish --no-upload：update.json 对账 ----
  if [ -n "$ZIP" ]; then
    ( cd "$APP_DIR" && "$MNG" publish --no-upload --repo lb091188/native-gui ) \
      >"$WORK/publish.log" 2>&1 \
      || { bad "mng publish --no-upload 执行失败"; tail -5 "$WORK/publish.log"; }
    UJ="$DIST/update.json"
    if [ -f "$UJ" ]; then
      ok "publish: update.json 落盘"
      # darwin-aarch64（或 darwin-x86_64）载体条目在
      grep -qE '"darwin-(aarch64|x86_64)"' "$UJ" \
        && ok "publish: update.json 含 darwin 载体条目" \
        || { bad "publish: update.json 缺 darwin 载体"; head -c 300 "$UJ"; echo; }
      # url 指向 releases/download
      grep -q "releases/download" "$UJ" \
        && ok "publish: url 指向 releases/download" || bad "publish: url 非 releases/download"
      # sha256 对账：取 json 里的 sha256，与 shasum -a 256 实算比
      WANT_SHA=$(grep -oE '[0-9a-f]{64}' "$UJ" | head -1)
      GOT_SHA=$(shasum -a 256 "$ZIP" | awk '{print $1}')
      if [ -n "$WANT_SHA" ] && [ "$WANT_SHA" = "$GOT_SHA" ]; then
        ok "publish: sha256 与产物一致"
      else
        bad "publish: sha256 不一致（json=$WANT_SHA 实算=$GOT_SHA）"
      fi
      # 版本号与 mng.toml 一致
      grep -q "\"$VERSION\"" "$UJ" \
        && ok "publish: 版本与 mng.toml 一致" || bad "publish: 版本与 mng.toml 不一致"
    else
      bad "publish: 缺 update.json"
    fi
  fi
else
  bad "package: 缺 .mng/dist（先跑 mng package）"
fi

echo
echo "== 结果：$PASS 过 / $FAIL 红 =="
[ "$FAIL" -eq 0 ]
