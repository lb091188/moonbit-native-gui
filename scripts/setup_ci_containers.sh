#!/usr/bin/env bash
# 在 CI Linux 宿主上重建 natigui-linux / natigui-bare 门禁容器(local_ci.sh 两腿依赖)
# 用法:bash scripts/setup_ci_containers.sh [ssh别名,默认 home]
#
# 前提:宿主已装 docker 且当前用户在 docker 组;~/natigui/.moon 就绪(容器工具链挂载源,
# 宿主 ~/.moon 拷一份即可,工具链升级两份各自做)。
#
# natigui-base     ubuntu 24.04 + GTK/webkit/ffmpeg dev + xvfb/dbus——CI linux job 同款依赖
# natigui-bare-base 同底座去掉 GTK/webkit/xvfb,保 ffmpeg dev + dbus——占位降级判定腿:
#                  ffmpeg 探得到(媒体桩真编)、GTK 探不到(GUI 桩降级 placeholder stub)
set -euo pipefail
HOST="${1:-home}"

ssh -o BatchMode=yes "$HOST" 'bash -s' <<'EOS'
set -euo pipefail
mkdir -p "$HOME/natigui/repo"
MIRROR='s|http://archive.ubuntu.com/ubuntu|http://mirrors.aliyun.com/ubuntu|g; s|http://security.ubuntu.com/ubuntu|http://mirrors.aliyun.com/ubuntu|g'

# 公共底座:apt 源切国内镜像 + 基础工具,两门禁镜像分叉自它
if ! docker image inspect natigui-ubuntu:latest >/dev/null 2>&1; then
  # docker.io 国内直连超时:经 daocloud 镜像源拉取后 tag 回标准名
  if ! docker image inspect ubuntu:24.04 >/dev/null 2>&1; then
    docker pull docker.m.daocloud.io/library/ubuntu:24.04
    docker tag docker.m.daocloud.io/library/ubuntu:24.04 ubuntu:24.04
  fi
  docker rm -f natigui-tmp 2>/dev/null || true
  docker run -itd --name natigui-tmp ubuntu:24.04 >/dev/null
  docker exec natigui-tmp bash -c "
    sed -i \"$MIRROR\" /etc/apt/sources.list.d/ubuntu.sources
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ca-certificates curl git"
  docker commit natigui-tmp natigui-ubuntu:latest >/dev/null
  docker rm -f natigui-tmp >/dev/null
fi

# natigui-base:全量依赖容器
if ! docker image inspect natigui-base:latest >/dev/null 2>&1; then
  docker rm -f natigui-tmp 2>/dev/null || true
  docker run -itd --name natigui-tmp natigui-ubuntu:latest >/dev/null
  docker exec natigui-tmp bash -c "
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
      build-essential pkg-config \
      libgtk-3-dev libpango1.0-dev libfontconfig1-dev libx11-dev \
      libwebkit2gtk-4.1-dev \
      libavformat-dev libavcodec-dev libswscale-dev \
      libswresample-dev libavutil-dev \
      fonts-dejavu-core \
      xterm \
      xvfb dbus"
  docker commit natigui-tmp natigui-base:latest >/dev/null
  docker rm -f natigui-tmp >/dev/null
fi

# natigui-bare-base:无 GTK/webkit/xvfb 的裸底座
if ! docker image inspect natigui-bare-base:latest >/dev/null 2>&1; then
  docker rm -f natigui-tmp 2>/dev/null || true
  docker run -itd --name natigui-tmp natigui-ubuntu:latest >/dev/null
  docker exec natigui-tmp bash -c "
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
      build-essential pkg-config \
      libavformat-dev libavcodec-dev libswscale-dev \
      libswresample-dev libavutil-dev \
      fonts-dejavu-core \
      dbus"
  docker commit natigui-tmp natigui-bare-base:latest >/dev/null
  docker rm -f natigui-tmp >/dev/null
fi

docker rm -f natigui-linux natigui-bare 2>/dev/null || true
docker run -itd --name natigui-linux --restart unless-stopped \
  -v "$HOME/natigui/repo:/work/repo" \
  -v "$HOME/natigui/.moon:/root/.moon" \
  natigui-base:latest >/dev/null
docker run -itd --name natigui-bare --restart unless-stopped \
  -v "$HOME/natigui/repo:/work/repo" \
  -v "$HOME/natigui/.moon:/root/.moon" \
  natigui-bare-base:latest >/dev/null
for c in natigui-linux natigui-bare; do
  docker exec "$c" bash -c 'ln -sf /root/.moon/bin/* /usr/local/bin/'
done
echo "容器 natigui-linux / natigui-bare 就绪"
EOS
