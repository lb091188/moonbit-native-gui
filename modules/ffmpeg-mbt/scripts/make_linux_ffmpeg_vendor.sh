#!/bin/sh
# make_linux_ffmpeg_vendor.sh —— 制作 Linux 的 ffmpeg-mbt vendor dev 归档。
#
# 产物：dist/ffmpeg-linux-$(uname -m)-<版本>-lgpl-shared.tar.gz（+ .sha256）
# 归档顶层目录 ffmpeg-linux-<arch>-<版本>-lgpl-shared/，内含：
#   include/   五个库的头（libav* / libsw*）
#   lib/       动态库 .so + 版本 symlink，互引用 $ORIGIN runpath
#   LICENSE.txt 与 COPYING.* —— 许可全文
#
# 口径与 mac 脚本（make_mac_ffmpeg_vendor.sh）同源：无编码器半边
# （encoders/muxers/avdevice/avfilter 裁掉，decoders/demuxers/parsers/
# protocols 全量保留），av1 软解自编 dav1d 静态链进 libavcodec。
#
# Linux 特有两点：
# - .so 互引用走 $ORIGIN runpath（install 后 patchelf 直写每个 so），解包到
#   任意目录后互相找得到、零配置；链接方再由 prebuild 下发 -Wl,-rpath 指向
#   解包的 lib 目录。
# - glibc 版本地板：在较新发行版构建的 .so 带新版 glibc 符号，老 glibc
#   （如 deepin 20.9）加载不了——prebuild 的两级探测会自动回退系统库，
#   README 记口径，不在这里追老兼容。
#
# 用法：scripts/make_linux_ffmpeg_vendor.sh [ffmpeg 版本]（默认 9.0.2）
# 要求：gcc/clang、meson、ninja、nasm（x86 汇编优化必需，arm64 不需要）、
# pkg-config、patchelf（runpath 直写）——Debian 系 `sudo apt install -y
# build-essential meson ninja-build nasm pkg-config patchelf`。
set -eu

VER=${1:-9.0.2}
DAV1D_VER=${DAV1D_VER:-1.5.4}
ARCH=$(uname -m)
NAME="ffmpeg-linux-${ARCH}-${VER}-lgpl-shared"

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
DIST="$ROOT/dist"
mkdir -p "$DIST"

echo "==> 自编 dav1d $DAV1D_VER（静态库，av1 软解）"
curl -fsSL "https://code.videolan.org/videolan/dav1d/-/archive/${DAV1D_VER}/dav1d-${DAV1D_VER}.tar.gz" \
  -o "$WORK/dav1d.tar.gz"
tar -xzf "$WORK/dav1d.tar.gz" -C "$WORK"
meson setup "$WORK/dav1d-${DAV1D_VER}/build" "$WORK/dav1d-${DAV1D_VER}" \
  --prefix="$WORK/dav1d-prefix" \
  --default-library=static --buildtype=release \
  -Denable_asm=false -Denable_tests=false -Denable_tools=false \
  -Denable_examples=false -Denable_docs=false
ninja -C "$WORK/dav1d-${DAV1D_VER}/build" install

echo "==> 下载 ffmpeg $VER 源码"
# 双镜像：ffmpeg.org 是主源，公司网络对它偶有重置（Ubuntu 容器实测），
# GitHub 官方 releases 的同名 tarball 作备源
curl -fsSL "https://ffmpeg.org/releases/ffmpeg-${VER}.tar.xz" -o "$WORK/src.tar.xz" \
  || curl -fsSL "https://github.com/ffmpeg/ffmpeg/releases/download/n${VER}/ffmpeg-${VER}.tar.xz" \
       -o "$WORK/src.tar.xz"
tar -xJf "$WORK/src.tar.xz" -C "$WORK"
cd "$WORK/ffmpeg-${VER}"

echo "==> configure（LGPLv3，无程序无文档，无编码器）"
# dav1d.pc 的落点随 meson 的 multiarch 布局漂（Linux 是 lib/<三元组>/pkgconfig，
# mac 是 lib/pkgconfig）——动态探测，写死任一个都会在另一侧探不到
DAV1D_PC_DIR=$(find "$WORK/dav1d-prefix" -name dav1d.pc -exec dirname {} \; | head -1)
if [ -z "$DAV1D_PC_DIR" ]; then
  echo "dav1d.pc 未找到（dav1d 自编安装失败）"
  exit 1
fi
# PKG_CONFIG_PATH 只放自编 dav1d——系统 ffmpeg dev 包在不在都不影响本构建；
# --disable-autodetect 隔离一切未显式开启的外部库。
# so 互引用的 $ORIGIN runpath 不走 configure 的 LDFLAGS——链接命令要过
# ffmpeg Makefile 与 shell 两层展开，转义写法实测漂移（单 $ 被 make 吃成
# [RIGIN]、双 $$ 被 shell 再吃一层）；install 后统一 patchelf 直写字面量，
# 与 mac 的 install_name_tool 后处理同构。
PKG_CONFIG_PATH="$DAV1D_PC_DIR" \
  ./configure --prefix="$WORK/prefix" \
  --enable-shared --disable-static \
  --enable-version3 --disable-nonfree \
  --disable-programs --disable-doc --disable-debug \
  --disable-autodetect \
  --disable-encoders --disable-muxers \
  --disable-avdevice --disable-avfilter \
  --enable-libdav1d \
  --enable-zlib
# 注：统一裁剪口径里的 --disable-postproc 在 ffmpeg 8.1+ 已失效——libpostproc
# 整库被上游移除，configure 直接拒绝该选项，写上反而构建失败。

echo "==> make"
make -j"$(nproc)"
make install

echo "==> 收集 include/ 与 lib/（tar 保 symlink）"
STAGE="$WORK/$NAME"
mkdir -p "$STAGE/include" "$STAGE/lib"
for d in "$WORK/prefix/include"/libav* "$WORK/prefix/include"/libsw*; do
  cp -R "$d" "$STAGE/include/"
done
find "$WORK/prefix/lib" -name 'lib*.so*' -exec cp -a {} "$STAGE/lib/" \;
[ -n "$(find "$STAGE/lib" -name 'libavformat*')" ] || { echo "lib/ 收集为空"; exit 1; }

echo "==> runpath 直写与闭包断言"
command -v patchelf >/dev/null 2>&1 || { echo "缺 patchelf（apt install patchelf）"; exit 1; }
for so in "$STAGE"/lib/*.so.*; do
  [ ! -L "$so" ] || continue
  base=$(basename "$so")
  # $ORIGIN runpath 直写：so 互引用的根基，解包到任意目录后互相找得到
  patchelf --set-rpath '$ORIGIN' "$so"
  # readelf 输出应为 [$ORIGIN]；写歪了断言即拦
  if ! readelf -d "$so" | grep -E 'R(P|UNP)ATH' | grep -q '$ORIGIN'; then
    echo "闭包断言失败：$base 的 RUNPATH 没有 \$ORIGIN（patchelf 写入失败）"
    exit 1
  fi
  # 非系统、非 ffmpeg 家族的外部依赖不许有（--disable-autodetect 的第二道闸）。
  # ldd 的输出带绝对路径，先 basename 再匹配；动态装载器（ld-linux）与
  # glibc 家族、zlib 属系统自给
  stray=$(ldd "$so" | awk '{print $1}' | while read -r p; do basename "$p"; done | sort -u \
    | grep -v '^libav\|^libsw\|^libdav1d' \
    | grep -v '^ld-linux\|^libm\.\|^libc\.\|^libpthread\|^libdl\|^librt\|^libz\.\|^resolv\|^libstdc\|^libgcc\|^linux-vdso' \
    | head -1 || true)
  if [ -n "$stray" ]; then
    echo "闭包断言失败：$base 依赖非系统库 $stray"
    echo "（自编 LGPL 的 .so 只许依赖系统库与 ffmpeg 家族，请检查 configure）"
    exit 1
  fi
done

echo "==> 许可文件与打包"
cat > "$STAGE/LICENSE.txt" <<'EOF'
FFmpeg 构建（Linux，LGPL v3，无编码器）：本归档由 ffmpeg 源码构建，
configure 口径为 --disable-encoders --disable-muxers --disable-avdevice
--disable-avfilter（解码器/demuxer/parser/protocol 全量保留）+
--enable-version3，依 GNU Lesser General Public License version 3 分发
（LGPLv3 = LGPLv2.1 + GPLv3 补充条款，随附 COPYING.LGPLv2.1 与
COPYING.GPLv3）。动态链接你的程序不必开源；修改本库则须依 LGPL 开放。

AV1 软解内嵌 dav1d（VideoLAN，BSD-2 Clause License，静态链进
libavcodec.so），版权归 VideoLAN 与 dav1d 贡献者，随本归档再分发须保留其
许可声明。

另注：H.264 / H.265 等编解码格式的专利授权（MPEG LA / Access Advance
等）与本归档的 LGPL 许可是两回事——LGPL 管的是这份代码的版权，专利费是
否要缴取决于使用场景与地区，与代码许可无关，使用方自行评估。
本归档在构建机的 glibc 版本上链接，显著更老的发行版可能加载失败——系统
ffmpeg dev 包在的机器优先走系统库，vendor 归档是系统依赖不完善时的兜底。
EOF
cp COPYING.LGPLv2.1 COPYING.GPLv3 "$STAGE/" 2>/dev/null || true

tar -C "$WORK" -czf "$DIST/$NAME.tar.gz" "$NAME"
# 校验行只写 <hash>  <文件名>（相对名、LF 行尾），与 mac 归档口径一致
(cd "$DIST" && sha256sum "$NAME.tar.gz") | tee "$DIST/$NAME.tar.gz.sha256"

echo "==> 完成：$DIST/$NAME.tar.gz"
echo "    上传：gh release upload vendor-v1 $DIST/$NAME.tar.gz --clobber"
echo "    然后把 sha256 回填 modules/ffmpeg-mbt/scripts/prebuild.mbtx 的 LINUX_VENDOR_TARBALLS"
