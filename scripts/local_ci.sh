#!/usr/bin/env bash
# 本地三平台门禁:mac 本机 + home Linux 容器 + home win10 VM
#
# 用法:bash scripts/local_ci.sh [mac|linux|bare|win|sync|all]
#   sync  同步工作树到两个远端(home Linux 容器挂载点 + win10 C:\natigui\repo)
#   release 发版前产物核对:icons 产物 / package 三件 / update.json 对账(scripts/release_check.sh)
#   mac   本机腿:check/测试/tools/webview/构建/桩语法/编辑器场景/生成物对账/mng 场景/文档站
#   linux home 容器腿:CI linux job 同款(check/test/build/xvfb 冒烟)
#   bare  home 裸容器腿:CI linux-bare job 同款(占位降级三判定)
#   win   home win10 VM 腿:CI windows job 同款(check/test/媒体真解码/build --release)
#   all   sync + mac + linux + bare + win(默认)
#
# 环境前提(一次性搭好):
#   ssh home 免密可达(202.168 家内网 192.168.0.38,见 ~/.ssh/config);离线时本脚
#   本自动经 WoL 唤醒(网卡 d4:5d:64:e6:a2:1d,本机须与宿主同网段才能广播直达)
#   home 容器 natigui-linux 与 natigui-bare 就绪(重建:bash scripts/setup_ci_containers.sh)
#   ssh win10-home 免密可达(home 的 KVM win10,桥接 br0 内网直连,不走跳板)
#   win10 已装 moon + VS Build Tools 2022(仓库 C:\natigui\repo),且 ffmpeg dll 已复制到副本 vendor/win/bin
set -u
cd "$(dirname "$0")/.."
ROOT="$PWD"

LINUX_HOST="${NATIGUI_LINUX_HOST:-home}"
WIN_HOST="${NATIGUI_WIN10:-win10-home}"
CONTAINER="${NATIGUI_CONTAINER:-natigui-linux}"
WOL_MAC="${NATIGUI_WOL_MAC:-d4:5d:64:e6:a2:1d}"

GUI_TEST_PKGS="base shell widget ui render text theme icons sys input win dbus wayland chart mdview style router uitest mngdev inspector"
WIN_TEST_PKGS="base shell widget ui render text theme icons input win chart mdview style router uitest mngdev"

PASS=(); FAIL=()
note() { printf '\n\033[36m==> %s\033[0m\n' "$*"; }
ok()   { PASS+=("$1"); printf '\033[32m[PASS]\033[0m %s\n' "$1"; }
bad()  { FAIL+=("$1"); printf '\033[31m[FAIL]\033[0m %s\n' "$1"; }

# 零警告断言:moon check 输出带 "(N warnings" 即警告非零
check_zero_warn() { # $1=日志文件
  if grep -qE '[1-9][0-9]* warnings' "$1"; then
    grep -E 'Warning' "$1" | head -5
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------- CI 宿主唤醒
# home 是台可关机的家用机,离线时先 WoL 再跑。magic packet 按 /24 定向广播 +
# 受限广播各发一份;宿主 IP 从 ssh config 现取,不硬编码。
wol_wake() { # $1=宿主 ssh 别名(取其 HostName 算网段广播地址)
  python3 - "$WOL_MAC" "$(ssh -G "$1" 2>/dev/null | awk '/^hostname /{print $2}')" <<'PY'
import socket, sys
mac = bytes.fromhex(sys.argv[1].replace(':', '').replace('-', ''))
pkt = b'\xff' * 6 + mac * 16
addrs = ['255.255.255.255']
ip = sys.argv[2]
if ip and ip.count('.') == 3:
    addrs.insert(0, ip.rsplit('.', 1)[0] + '.255')
for bc in addrs:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    s.sendto(pkt, (bc, 9))
    s.close()
PY
}

ensure_ci_host_up() { # $1=ssh 别名;在线直过,离线 WoL 后最多等 150s
  # 探活命令用 exit 而非 true:win10 侧默认 shell(cmd/powershell)没有 true
  if ssh -o ConnectTimeout=3 -o BatchMode=yes "$1" exit 2>/dev/null; then return 0; fi
  note "CI 宿主 $1 离线,发 WoL($WOL_MAC) 并等上线"
  wol_wake "$1" || { bad "WoL magic packet 发送失败"; return 1; }
  for _ in $(seq 1 50); do
    sleep 3
    if ssh -o ConnectTimeout=3 -o BatchMode=yes "$1" exit 2>/dev/null; then
      ok "CI 宿主 $1 已唤醒上线"
      return 0
    fi
  done
  bad "CI 宿主 $1 唤醒超时(150s)"
  return 1
}

# ---------------------------------------------------------------- sync
do_sync() {
  note "sync:同步工作树到远端"
  # dll 是运行期资源、不入库:win10 副本的 vendor/win/bin 单独维护一份 ffmpeg dll,
  # 同步时排除所有 dll——既不被 mac 侧的缺失覆盖,也不被 --delete 删掉。
  # docs/.vitepress/dist 与 .mng 是本地构建产物(文档站 build / mng package 出):
  # hash 命名的产物每构建一次就换名,同步进副本后下轮全算「删除项」,几百条直接
  # 闸住删除保护——两侧清单一律排除。
  # bin/ 是**平台相关的发布产物**:collect_bin 在各自机器上生成,mac 侧是 Mach-O、
  # win10 侧是 PE;同步过去会把 Windows exe 换成跑不起来的 Mach-O(报「此应用
  # 无法在你的电脑上运行」),三端一律不收,由各机 collect_bin 自己管。
  local excludes=(--exclude=_build --exclude=.mooncakes --exclude=.git --exclude=node_modules --exclude=target --exclude=bin --exclude='._*' --exclude='*.dll' --exclude=docs/.vitepress/dist --exclude=.mng)
  rsync -a --delete "${excludes[@]}" \
    "$ROOT/" "$LINUX_HOST:natigui/repo/" >/dev/null \
    && ok "sync:Linux 宿主挂载点" || bad "sync:Linux 宿主挂载点"

  # win10 无 rsync:tar 增量覆盖 + 删除项对副本实况算 + 屏蔽 mac AppleDouble 伴生文件。
  # pax 格式带 UTF-8 文件名扩展头——GNU tar 缺省 gnu 格式的裸字节中文名在 win10
  # 解包直接报 Invalid empty pathname 整文件丢弃;解包退出码要回传,不被收尾清理掩盖。
  local tgz=/tmp/natigui-sync.tgz
  COPYFILE_DISABLE=1 tar --format=pax -czf "$tgz" "${excludes[@]}" . 2>/dev/null
  # 删除集对 win10 副本实况算:副本里在、mac 清单里没有的文件逐条远端删。旧算法
  # rsync --delete dry-run 对公司 Linux 副本 diff——company 副本刚被 --delete 同步
  # 过恒为空,win10 已删文件永不清,坟场积累让门禁假红(2026-11-27 手工重建副本
  # 救火,坑见 experience/adaptation/windows.md)。
  # 清单口径与 rsync excludes 一致;*.dll 必须拦在删除集外——win10 副本
  # vendor/win/bin 的 ffmpeg dll 单独维护、不在 mac 侧,误列即整包被删。
  # 中文文件名编码:清单与删除清单都走文件通道(scp + powershell -File,UTF8 读),
  # 不走 ssh 参数通道——win10 sshd 默认 shell 是 powershell,-Command "..." 双引号
  # 里的 $_ 会被外层 powershell 展开成空(2026-12-09 实测 \$ 传到内层只剩
  # .FullName),命令行形态一律 -File 化,gate-*.ps1 同范式。
  ( cd "$ROOT" && find . \
      \( -name _build -o -name .mooncakes -o -name .git -o -name node_modules -o -name target -o -name .mng -o -path ./docs/.vitepress/dist \) -prune \
      -o -type f -not -name '._*' -not -name '*.dll' -print | sed 's|^\./||' | sort ) \
    > /tmp/natigui-mac-files.txt
  scp -q scripts/win/sync_list.ps1 "$WIN_HOST:C:/natigui/sync_list.ps1" \
    && ssh -o BatchMode=yes "$WIN_HOST" \
      "powershell -NoProfile -ExecutionPolicy Bypass -File C:/natigui/sync_list.ps1" \
      > /tmp/natigui-win-raw.txt 2>/dev/null
  : > /tmp/natigui-win-files.txt
  if [ -s /tmp/natigui-win-raw.txt ]; then
    LC_ALL=C tr -d '\r' < /tmp/natigui-win-raw.txt \
      | grep -vE '(^|/)(\._[^/]*|_build|\.mooncakes|\.git|node_modules|target|\.mng|\.vitepress/dist)/|(^|/)\._[^/]*$|\.dll$' \
      | sort > /tmp/natigui-win-files.txt
    comm -13 /tmp/natigui-mac-files.txt /tmp/natigui-win-files.txt > /tmp/natigui-deleted.txt
  else
    : > /tmp/natigui-deleted.txt
    bad "sync:win10 副本清单为空,本轮跳过删除项对齐"
  fi
  # 阈值闸在推送前:超 200 条视为副本结构性漂移,连 tgz 都不推。
  if [ "$(wc -l < /tmp/natigui-deleted.txt | tr -d ' ')" -gt 200 ]; then
    rm -f "$tgz"
    bad "sync:win10 删除项超 200 条视为副本漂移,不盲删不推送——前 10 条: $(head -10 /tmp/natigui-deleted.txt | tr '\n' ' ')"
    return
  fi
  [ -s /tmp/natigui-deleted.txt ] \
    && sed 's/$/\r/' /tmp/natigui-deleted.txt > /tmp/natigui-delete-list.txt \
    && scp -q /tmp/natigui-delete-list.txt "$WIN_HOST:C:/natigui/delete-list.txt"
  # delete-list 必须写 CRLF:powershell 5 的 Get-Content 不把孤立 LF 当行尾,
  # LF 文件整读成一行,拼接路径含 \n 全部静默失败(2026-12-09 实测)。
  scp -q "$tgz" "$WIN_HOST:C:/natigui/sync.tgz" \
    && scp -q scripts/win/sync_apply.ps1 "$WIN_HOST:C:/natigui/sync_apply.ps1" \
    && ssh -o BatchMode=yes "$WIN_HOST" \
      "powershell -NoProfile -ExecutionPolicy Bypass -File C:/natigui/sync_apply.ps1" \
    && ok "sync:win10 仓库(含删除项对齐 $(wc -l < /tmp/natigui-deleted.txt | tr -d ' ') 条)" \
    || bad "sync:win10 仓库"
}

# ---------------------------------------------------------------- mac 腿
do_mac() {
  note "mac 腿"
  ( cd "$ROOT/gui" && moon check ) > /tmp/lc-mac-check.log 2>&1 \
    && check_zero_warn /tmp/lc-mac-check.log \
    && ok "mac:gui moon check 零警告" || bad "mac:gui moon check 零警告"

  ( cd "$ROOT/gui" && moon test $GUI_TEST_PKGS ) > /tmp/lc-mac-test.log 2>&1 \
    && ok "mac:gui 测试全名单" || { bad "mac:gui 测试全名单"; tail -5 /tmp/lc-mac-test.log; }

  ( cd "$ROOT/tools/native-gui-tools" && moon check \
    && moon test mng mngkit proc inst ) > /tmp/lc-mac-tools.log 2>&1 \
    && ok "mac:tools check+test" || { bad "mac:tools check+test"; tail -5 /tmp/lc-mac-tools.log; }

  ( cd "$ROOT/modules/gui-webview" && moon test webview ) > /tmp/lc-mac-wv.log 2>&1 \
    && ok "mac:gui-webview 测试" || bad "mac:gui-webview 测试"

  ( cd "$ROOT/gui" && moon build base shell widget ui render text theme icons sys input win chart mdview style router --target native \
    && cd "$ROOT" && moon build examples/hello examples/audio examples/video --target native ) \
    > /tmp/lc-mac-build.log 2>&1 \
    && ok "mac:库构建 + 示例链接" || { bad "mac:库构建 + 示例链接"; tail -5 /tmp/lc-mac-build.log; }

  # 桩语法门禁(照 ci.yml macOS 腿 gate 函数:同串 clang 旗标改 -fsyntax-only)
  ( cd "$ROOT/gui"
    xcrun clang -fsyntax-only -O2 -x objective-c -fobjc-arc -DWM_STUB_MAC win/stub.c \
    && xcrun clang -fsyntax-only -O2 -x objective-c -fobjc-arc -DWM_STUB_MAC render/stub.c \
    && xcrun clang -fsyntax-only -O2 -x objective-c -fobjc-arc -DWM_STUB_MAC text/stub.c \
    && xcrun clang -fsyntax-only -O2 -x objective-c -fobjc-arc -DWB_HAVE_WKWEBVIEW ../modules/gui-webview/webview/webkit_stub.c \
    && xcrun clang -fsyntax-only -O2 -x c sys/sys_stub.c \
    && xcrun clang -fsyntax-only -O2 -x c inspector/stub.c ) \
    > /tmp/lc-mac-stub.log 2>&1 \
    && ok "mac:六桩语法门禁" || { bad "mac:六桩语法门禁"; tail -8 /tmp/lc-mac-stub.log; }

  # 编辑器场景(照 ci.yml:类型门禁 + 着色分词 + 真 mng lsp 会话;真 VS Code 本腿有窗口不跑 xvfb)
  ( cd "$ROOT/tools/vscode-mng" && npm run typecheck && npm test ) \
    > /tmp/lc-mac-editor.log 2>&1 \
    && ok "mac:编辑器类型门禁 + 着色/lsp 测试" || { bad "mac:编辑器类型门禁 + 着色/lsp 测试"; tail -6 /tmp/lc-mac-editor.log; }

  # 生成物新鲜度(照 ci.yml:每个 .mng 用 dev/生产两形态重编译与提交的 gen.mbt 比对)
  ( cd "$ROOT"
    local rc=0
    while IFS= read -r f; do
      abs="$PWD/$f"; dir=$(dirname "$f"); stem=$(basename "${f%.mng}")
      devout="/tmp/fresh_dev_$(echo "$f" | tr '/' '_').gen.mbt"
      prodout="/tmp/fresh_prod_$(echo "$f" | tr '/' '_').gen.mbt"
      comm="$dir/$stem.gen.mbt"
      moon run tools/native-gui-tools/mng -- gen "$abs" -o "$devout" >/dev/null 2>&1 || { rc=1; continue; }
      moon run tools/native-gui-tools/mng -- build "$abs" -o "$prodout" >/dev/null 2>&1 || { rc=1; continue; }
      if [ -f "$comm" ] && ! diff -q "$comm" "$devout" >/dev/null 2>&1 && ! diff -q "$comm" "$prodout" >/dev/null 2>&1; then rc=1; echo "生成物过期: $comm"; fi
    done < <(find examples -type f -name "*.mng" -not -path "*/.mooncakes/*" -not -path "*/_build/*" -not -path "*/target/*")
    exit $rc ) > /tmp/lc-mac-gen.log 2>&1 \
    && ok "mac:生成物新鲜度对账" || { bad "mac:生成物新鲜度对账"; tail -6 /tmp/lc-mac-gen.log; }

  # mng 应用侧场景(进程级:mng new 脚手架/mng dev 起应用与改动自动重启/mng build 生产形态;
  # 不在 CI、只本地——起真进程,跑完自动还原 moon.work)
  ( cd "$ROOT" && bash scripts/mng_scenario.sh ) > /tmp/lc-mac-scenario.log 2>&1 \
    && ok "mac:mng 应用侧场景" || { bad "mac:mng 应用侧场景"; tail -8 /tmp/lc-mac-scenario.log; }

  # mng inspect / mcp 端到端(进程级:MNG_INSPECT=1 起 hello,tree/style/shot 对账
  # + mcp stdio 三行全链,对应用例 HL-5.1~5.4 / 5.8;不在 CI、只本地)
  ( cd "$ROOT" && bash scripts/inspect_scenario.sh ) > /tmp/lc-mac-inspect.log 2>&1 \
    && ok "mac:inspect/mcp 端到端" || { bad "mac:inspect/mcp 端到端"; tail -8 /tmp/lc-mac-inspect.log; }

  if [ "${NATIGUI_SKIP_DOCS:-0}" != "1" ]; then
    ( cd "$ROOT/docs" && npm run build --silent ) > /tmp/lc-mac-docs.log 2>&1 \
      && ( cd "$ROOT" && node tools/check-docs-index.mjs ) >> /tmp/lc-mac-docs.log 2>&1 \
      && ok "mac:文档站构建 + 索引守卫" || { bad "mac:文档站构建 + 索引守卫"; tail -5 /tmp/lc-mac-docs.log; }
  fi

  # 视觉回归：无头生图（库内 FRAME_DUMP 逐帧落 PNG），不需要屏幕录制权限，
  # 与 CI 同一套。基线在 测试文档/视觉基线/<平台>/，缺失时脚本 SKIP 不判红。
  if [ "${NATIGUI_SKIP_VISUAL:-0}" != "1" ]; then
    bash "$ROOT/scripts/visual_smoke.sh" hello system canvas theme-playground \
      > /tmp/lc-mac-visual.log 2>&1 \
      && ok "mac:视觉回归（4 页帧比对）" || { bad "mac:视觉回归（4 页帧比对）"; tail -12 /tmp/lc-mac-visual.log; }
  fi
}

# ---------------------------------------------------------------- linux 腿
do_linux() {
  note "linux 腿(home 容器 $CONTAINER)"
  # 整条远程命令用单引号包成 bash -c 的单个参数;SSH 会在远端 shell 重拼参数,
  # 不用变量封装 ssh 命令(那样 bash -c 后的命令会碎成 $0 + 宿主机执行的 && 段)。

  ssh -o BatchMode=yes "$LINUX_HOST" "docker exec $CONTAINER bash -c 'cd /work/repo/gui && moon check'" \
    > /tmp/lc-linux-check.log 2>&1 \
    && check_zero_warn /tmp/lc-linux-check.log \
    && ok "linux:gui moon check 零警告" || bad "linux:gui moon check 零警告"

  ssh -o BatchMode=yes "$LINUX_HOST" "docker exec $CONTAINER bash -c 'cd /work/repo/gui && dbus-run-session -- moon test $GUI_TEST_PKGS'" \
    > /tmp/lc-linux-test.log 2>&1 \
    && ok "linux:gui 测试全名单(dbus 会话)" || { bad "linux:gui 测试全名单(dbus 会话)"; tail -8 /tmp/lc-linux-test.log; }

  ssh -o BatchMode=yes "$LINUX_HOST" "docker exec $CONTAINER bash -c 'cd /work/repo/gui && moon build --target native && cd /work/repo && moon build examples/hello --target native'" \
    > /tmp/lc-linux-build.log 2>&1 \
    && ok "linux:库构建 + hello 链接" || { bad "linux:库构建 + hello 链接"; tail -8 /tmp/lc-linux-build.log; }

  ssh -o BatchMode=yes "$LINUX_HOST" "docker exec $CONTAINER bash -c 'cd /work/repo && MNG_WGPU_LIB=off timeout 20s xvfb-run -a moon run examples/hello >/dev/null 2>&1; code=\$?; exit \$(( code == 124 ? 0 : 1 ))'" \
    > /tmp/lc-linux-smoke.log 2>&1 \
    && ok "linux:xvfb 冒烟(存活 20s)" || bad "linux:xvfb 冒烟(存活 20s)"

  if [ "${NATIGUI_SKIP_VISUAL:-0}" != "1" ]; then
    ssh -o BatchMode=yes "$LINUX_HOST" "docker exec $CONTAINER bash -c 'cd /work/repo && xvfb-run -a bash scripts/visual_smoke.sh hello system canvas theme-playground'" \
      > /tmp/lc-linux-visual.log 2>&1 \
      && ok "linux:视觉回归(4 页帧比对)" || { bad "linux:视觉回归(4 页帧比对)"; tail -12 /tmp/lc-linux-visual.log; }
  fi
}

# ---------------------------------------------------------------- bare 腿
do_bare() {
  note "bare 腿(home 无 GTK 裸容器 natigui-bare)"
  # CI linux-bare 判定三件:全绿 + stderr 有「degraded to placeholder stub」+ 绘制类 skip [需真后端]
  # (prebuild 诊断已全英文,同批对齐 ci.yml linux-bare 的 grep)
  ssh -o BatchMode=yes "$LINUX_HOST" \
    "docker exec natigui-bare bash -c 'cd /work/repo/gui && dbus-run-session -- moon test $GUI_TEST_PKGS' > /tmp/bare.out 2>&1; code=\$?; grep -aq \"degraded to placeholder stub\" /tmp/bare.out || exit 2; grep -aq \"skip \\[需真后端\\]\" /tmp/bare.out || exit 3; tail -1 /tmp/bare.out; exit \$code" \
    > /tmp/lc-bare.log 2>&1 \
    && ok "bare:占位降级三判定(全绿+占位桩+真后端跳过)" || { bad "bare:占位降级三判定(全绿+占位桩+真后端跳过)"; tail -8 /tmp/lc-bare.log; }
}

# ---------------------------------------------------------------- win 腿
do_win() {
  note "win 腿(home win10 VM)"
  ensure_ci_host_up "$LINUX_HOST" || return
  # VM 没开就先开(跑完不自动关,频繁开关更伤)
  ssh -o BatchMode=yes "$LINUX_HOST" \
    "virsh --connect qemu:///system domstate win10 | grep -q running || virsh --connect qemu:///system start win10 >/dev/null" \
    || { bad "win:VM 启动"; return; }
  # 冷启动到 sshd 可用约 60-90s,轮询替死等,在线时零开销直过(exit 跨 shell 探活)
  vm_up=""
  for _ in $(seq 1 40); do
    sleep 3
    if ssh -o ConnectTimeout=3 -o BatchMode=yes "$WIN_HOST" exit 2>/dev/null; then vm_up=1; break; fi
  done
  [ -n "$vm_up" ] || { bad "win:VM sshd 上线超时(120s)"; return; }

  # 门禁脚本以仓库为唯一事实源,每轮下发——VM 上的旧副本曾引用已移出的
  # apps/airtype,构建腿假红;脚本只活在 VM 上就必然漂移。
  for g in gate-check gate-test gate-build gate-visual; do
    scp -q "scripts/win/$g.ps1" "$WIN_HOST:C:/natigui/$g.ps1" || bad "win:$g.ps1 下发"
  done

  ssh -o BatchMode=yes "$WIN_HOST" "powershell -NoProfile -ExecutionPolicy Bypass -File C:/natigui/gate-check.ps1" \
    > /tmp/lc-win-check.log 2>&1 && grep -q "check exit: 0" /tmp/lc-win-check.log \
    && ok "win:gui moon check 零警告" || { bad "win:gui moon check 零警告"; tail -5 /tmp/lc-win-check.log; }

  ssh -o BatchMode=yes "$WIN_HOST" "powershell -NoProfile -ExecutionPolicy Bypass -File C:/natigui/gate-test.ps1" \
    > /tmp/lc-win-test.log 2>&1 && grep -q "test exit: 0" /tmp/lc-win-test.log \
    && ok "win:gui 测试(CI windows 名单)" || { bad "win:gui 测试(CI windows 名单)"; tail -8 /tmp/lc-win-test.log; }

  ssh -o BatchMode=yes "$WIN_HOST" "powershell -NoProfile -ExecutionPolicy Bypass -File C:/natigui/gate-build.ps1" \
    > /tmp/lc-win-build.log 2>&1 && grep -q "build exit: 0" /tmp/lc-win-build.log \
    && ok "win:库构建 + mng --release 链接" || { bad "win:库构建 + mng --release 链接"; tail -8 /tmp/lc-win-build.log; }

  if [ "${NATIGUI_SKIP_VISUAL:-0}" != "1" ]; then
    ssh -o BatchMode=yes "$WIN_HOST" "powershell -NoProfile -ExecutionPolicy Bypass -File C:/natigui/gate-visual.ps1" \
      > /tmp/lc-win-visual.log 2>&1 && grep -q "VISUAL-EXIT 0" /tmp/lc-win-visual.log \
      && ok "win:视觉回归(4 页帧比对)" || { bad "win:视觉回归(4 页帧比对)"; tail -12 /tmp/lc-win-visual.log; }
  fi
}

# ---------------------------------------------------------------- 入口
case "${1:-all}" in
  sync)  do_sync ;;
  mac)   do_mac ;;
  linux) ensure_ci_host_up "$LINUX_HOST" && do_linux ;;
  bare)  ensure_ci_host_up "$LINUX_HOST" && do_bare ;;
  win)   ensure_ci_host_up "win10-home" && do_win ;;
  release)      bash scripts/release_check.sh ;;
  release-fast) bash scripts/release_check.sh --no-package ;;
  all)   ensure_ci_host_up "$LINUX_HOST"; do_sync; do_mac; do_linux; do_bare; do_win ;;
  *) echo "用法:bash scripts/local_ci.sh [mac|linux|bare|win|sync|all|release|release-fast]"; exit 2 ;;
esac

printf '\n======== 本地门禁汇总 ========\n'
for p in "${PASS[@]:-}"; do [ -n "$p" ] && printf '  PASS %s\n' "$p"; done
for f in "${FAIL[@]:-}"; do [ -n "$f" ] && printf '  FAIL %s\n' "$f"; done
[ ${#FAIL[@]} -eq 0 ] && exit 0 || exit 1
