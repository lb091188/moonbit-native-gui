# NoahLiu/ffmpeg

ffmpeg 的 MoonBit 动态链 FFI 绑定（libavformat/libavcodec/libswscale/
libswresample/libavutil），进程内解码：容器 demux、视频逐帧解码为 RGBA、
时间戳 seek。三平台实现同源，链接参数由本模块 `prebuild 钩子` 按平台下发，
自动传播给依赖方 main 包（无需手写链接配置）。

## 构建口径：解码器全量、编码器已移除

三平台 vendor 归档统一按「解码半边」构建：`--disable-encoders
--disable-muxers --disable-avdevice --disable-avfilter --disable-postproc`，
decoders / demuxers / parsers / protocols 全量保留（不用
`--disable-everything`，解码面不打折）。本库定位解码，编码与封装归 ffmpeg
CLI 独立进程那一档。av1 软解内嵌 dav1d（BSD-2，静态链进 libavcodec）。

- H.264 / H.265 等编解码格式的**专利授权**（MPEG LA / Access Advance 等）
  与本库的 **LGPL 许可是两回事**：LGPL 管这份代码的版权，专利费是否要缴
  取决于使用场景与地区，使用方自行评估。
- 以后要更多解码能力怎么开：
  - 外挂 libdav1d：构建 ffmpeg 时 `--enable-libdav1d`（构建机装 dav1d 开发
    包；本仓 mac vendor 脚本已内置自编 dav1d 静态库）。
  - 外挂 libvpx（VP8/VP9 软解）：`--enable-libvpx`。注意 libvpx 许可是
    BSD，但要确认构建机包来源的许可口径与归档一致。
  - 内置解码器被裁的情形不存在——decoders 全量保留，只是容器/编码面收窄。

## 依赖

三平台共用开关 `NATIVE_GUI_FFMPEG_DEP` = `auto`（默认）/ `system` / `vendor`。
`auto` 取各平台发布口径：Linux 系统库优先、缺 dev 包退自带归档；macOS 与
Windows 自带优先。`system` 只走系统库（Windows 不支持），`vendor` 只走自带
归档——Linux 的 AppImage / 免依赖 tar 用这一档。每次 prebuild 末尾打一行
`policy` 汇总，写明走的哪条路、运行期库在哪个目录。

**Linux**：两级探测——系统 pkg-config 优先（Ubuntu：`sudo apt install -y
libavcodec-dev libavformat-dev libavutil-dev libswscale-dev
libswresample-dev`，装了 dev 包就用系统库，这是正路）；探不到走 **vendor
归档兜底**（`vendor-v1` Release 的 `ffmpeg-linux-x86_64-9.0.2-lgpl-shared.tar.gz`，
sha256 校验 + GitHub/Gitee 双镜像，自动解开到 `vendor/linux/` 并以
`-Wl,-rpath` 就地加载，运行机无需安装；离线可手工放置，或用
`NATIVE_GUI_VENDOR_BASE` 指自定义镜像）。rpath 除解包绝对路径外还带
`$ORIGIN` 与 `$ORIGIN/lib`：`NATIVE_GUI_FFMPEG_DEP=vendor` 编出的 exe 与
`lib/` 一起拷走即可在别的机器上跑（AppImage / 免依赖 tar）。归档由
`scripts/make_linux_ffmpeg_vendor.sh` 制作（无编码器口径，dav1d 静态链，
so 互引用 `$ORIGIN`）；归档按构建机 glibc 版本链接，显著更老的发行版加载
失败时补装系统 dev 包即可。

**Windows**：dev 内容 vendor 进本仓（`vendor/`——`include` 头 + `*.lib`
导入库，无编码器口径自编产物，LGPLv3，见 `vendor/FFMPEG-LICENSE.txt`；
头路径经 prebuild 的 `vars.FFMPEG_INC` 注入 stub 编译）。**运行期 dll 不在
仓库里**：构建时 prebuild 会把它们取到 `vendor/win/bin/`（与 macOS 的
`vendor/mac` 对称，不入库；缺失则取 `vendor-v1` Release 的
`ffmpeg-windows-x64-9.0.2-lgpl-shared.zip`——GitHub/gitee 双镜像 + sha256
校验，都拿不到才退 BtbN 上游；上游是全功能构建、含编码器，与无编码器口径
不同，prebuild 会出声提示；离线可用 `NATIVE_GUI_FFMPEG_ZIP` 指本地 zip，
`NATIVE_GUI_SKIP_VENDOR=1` 跳过）。**开发期不必把 dll 复制到 exe 旁**：这 5 个
dll 被声明为延迟加载（`/DELAYLOAD`，见 `src/ffmpeg_win_dll.c`），构建时 prebuild
把 `vendor/win/bin` 的绝对路径编进 exe，`ffmpeg_supported()` 首次调用时按
「exe 同目录/PATH → 该目录」顺序加载——这是 macOS `-rpath` 在 Windows 上的等价
物，`moon add` 的工程也因此开箱可用（dll 走 `.mooncakes` 里那份）。
**发布/分发时**再把 5 个 dll 与 exe 同目录即可（app-local 优先于上面的目录，
dll 主版本须与 vendor 导入库一致——avcodec-63/avformat-63/avutil-61/
swscale-10/swresample-7）。native-gui 仓库内可用
`python scripts/win_ffmpeg_dll.py` 一条命令完成这步搬运。要退回「dll 必须在
exe 旁」的老行为，构建时设 `NATIVE_GUI_FFMPEG_NO_DELAYLOAD=1`。

**macOS**：**自带归档优先**——prebuild 取 Release 的预编译 dev 归档（LGPLv3
自建、动态链 `.dylib`、id/依赖全部 `@rpath` 化，sha256 校验 + GitHub/Gitee
双镜像 + `NATIVE_GUI_VENDOR_BASE` 可覆盖，与 webview Loader 的 vendor 口径
同族），`link_flags` 同时下发 `-Wl,-rpath,@executable_path` 与指向解包
`vendor/mac/lib` 的绝对 rpath：仓库里直接跑，dylib 与 exe 放同一目录即可
分发，运行机无需任何安装。归档由 `scripts/make_mac_ffmpeg_vendor.sh` 制作
（自编 LGPL 隔离 brew 的 GPL 闭包，产物入 `dist/`，sha256 回填 `prebuild 钩子`
后上传 `vendor-v1` Release）；离线机器也可手工把归档解开到 `vendor/mac/`
（`include/` + `lib/`）。

`NATIVE_GUI_FFMPEG_DEP=system` 才走 brew 的 pkg-config——那是开发机快速迭代
档，brew 把 `/opt/homebrew/Cellar/...` 绝对路径写进 install_name，产物换台
机器就断，**不要用它发版**。`auto` 在归档拿不到时会退到这一档并打警告。
两路都断才构建失败（不做「能链不能跑」的假可用降级）。

## API

```moonbit
// 打开（width/height 为输出帧目标尺寸，0 = 源尺寸）
let d = @ffmpeg.Demuxer::open("demo.avi")?    // AVI/MP4/MKV/WebM…
d.stream_width()    // 视频流原生宽
d.stream_height()   // 视频流原生高
d.duration_s()      // 时长秒（容器未知时 0）

// 逐帧解码（RGBA 字节，恰好 w*h*4；流结束 None）
while let Some(frame) = d.decode_rgba() { ... }

d.seek(1.5)?        // 时间戳 seek（avformat_seek_file + 解码器 flush）
d.close()           // 释放（之后不可再用）
```

裸码流解码（无容器，包由调用方喂——scrcpy 式 socket 流）：

```moonbit
// codec: "h264" | "h265" | "hevc" | "av1"（h265 是 hevc 的别名；
// av1 软解优先用 libdav1d，缺失回退原生 hwaccel 档）
let d = @ffmpeg.RawVideoDecoder::open("h264")?

// 每包一个完整访问单元（编码一帧所需的全部数据）；首包是 config 包
// （SPS/PPS 或 AV1 sequence header）也按普通包喂，不要求拆 extradata。
// pts 按微秒。坏包静默丢弃（原因记 last_error()），流继续。
d.feed(packet, pts_us)

// 取走自上次 take 之后的新帧，转 BGRA；没有新帧 None。
// max_width > 0 时按比例缩到不超过该宽（宽高取偶）。
let f : RawFrame? = d.take_bgra(max_width=480)   // f.w * f.h * 4 == f.data.length()

d.close()           // 释放（重复 close 安全）
d.last_error()      // 最近一次异常的可读原因
```

低延迟口径：单线程 + `AV_CODEC_FLAG_LOW_DELAY`（解出一帧立刻交出、不攒
帧重排缓冲）+ 每包只保留最后一帧，适配投屏这类「包到了就要看」的流。
默认纯软解（不硬解）。

错误 `VfError`：`OpenFailed(String)` / `NoMediaStream` / `DecodeFailed(String)`。
`ffmpeg_supported()` / `ffmpeg_version()` 探测库可达性与版本。

## FFI 约定（坑，详见主仓库 experience/adaptation/common.md）

- extern 类型声明必须带 `#external`（否则 MoonBit GC 把 FFI 返回的
  裸指针当 GC 堆对象 drop → mi_free 段错误）；
- C 侧句柄失败不返回 NULL，返回哑句柄 + 显式 ok 探测（规避 NULL↔Option
  语义不确定性）；中间裸值立即装进 struct 字段再传递。
