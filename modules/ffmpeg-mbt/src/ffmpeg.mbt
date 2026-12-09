///|
/// ffmpeg 动态链是否可用（进程内缓存，首次探测版本导出）。
pub fn ffmpeg_supported() -> Bool {
  let cached = supported_cache.val
  if cached >= 0 {
    return cached == 1
  }
  let ok = vf_rt_ready() != 0 && vf_version() > 0
  supported_cache.val = if ok { 1 } else { 0 }
  ok
}

///|
let supported_cache : Ref[Int32] = Ref(-1)

///|
/// ffmpeg 库版本（avformat_version，如 60161637 对应 6.1）。
pub fn ffmpeg_version() -> Int32 {
  vf_version()
}

///|
/// 打开失败/解码错误。
pub(all) enum VfError {
  OpenFailed(String)
  NoMediaStream
  DecodeFailed(String)
}

///|
pub impl Show for VfError with fn output(self, logger) {
  match self {
    OpenFailed(msg) => {
      logger.write_string("打开失败：")
      logger.write_string(msg)
    }
    NoMediaStream => logger.write_string("未找到可解的媒体流")
    DecodeFailed(msg) => {
      logger.write_string("解码失败：")
      logger.write_string(msg)
    }
  }
}

///|
pub extend VfError with Show::{to_string, output}

///|
/// 容器 + 视频流/音频流解码上下文。open 只开容器探测流；视频/音频
/// 解码器按需显式打开（纯音频文件不开视频、反之亦然）。视频解码器
/// 输出 RGBA（sws），音频解码器输出 s16 交错 PCM（swr）。
pub(all) struct Demuxer {
  fmt : VfFmt
  mut dec : VfDec
  mut adec : VfADec
}

///|
/// FFI 句柄的 GC 隔离包装（防裸值被 drop）。
pub(all) struct VfFmtBox {
  h : VfFmt
}

///|
/// FFI 句柄的 GC 隔离包装（防裸值被 drop）。
pub(all) struct VfDecBox {
  h : VfDec
}

///|
/// FFI 句柄的 GC 隔离包装（防裸值被 drop）。
pub(all) struct VfADecBox {
  h : VfADec
}

///|
/// FFI 句柄的 GC 隔离包装（防裸值被 drop）。
pub(all) struct VfSDecBox {
  h : VfSDec
}

///|
/// 打开媒体文件（视频 AVI/MP4/MKV/WebM、音频 MP3/OGG/FLAC/M4A…
/// 随 ffmpeg 解码器覆盖）。容器无任何可解媒体流时 Err。视频/音频
/// 解码器随后按需 open_video_decoder / open_audio_decoder。
pub fn Demuxer::open(path : String) -> Result[Demuxer, VfError] {
  // FFI 返回的裸指针不能裸绑定（MoonBit GC 会把裸 extern 值当 GC 对象
  // drop 导致 mi_free 段错误），必须立即装进 struct 字段（extern 类型
  // 字段不归 GC 管理）
  let fmt : VfFmtBox = { h: vf_open(@utf8.encode(path)), }
  if vf_ok(fmt.h) != 1 {
    vf_close(fmt.h)
    return Err(OpenFailed(path))
  }
  let no_media = vf_video_stream(fmt.h) < 0 &&
    vf_audio_stream(fmt.h) < 0 &&
    vf_subtitle_stream(fmt.h) < 0
  if no_media {
    vf_close(fmt.h)
    return Err(NoMediaStream)
  }
  Ok({ fmt: fmt.h, dec: vf_no_decoder(), adec: vf_no_audio_decoder(), })
}

///|
/// 是否含视频流。
pub fn Demuxer::has_video(self : Demuxer) -> Bool {
  vf_video_stream(self.fmt) >= 0
}

///|
/// 是否含音频流。
pub fn Demuxer::has_audio(self : Demuxer) -> Bool {
  vf_audio_stream(self.fmt) >= 0
}

///|
/// 是否含字幕流（内嵌轨；mkv/mp4 常见 mov_text/ass，srt/vtt 单独成文件时也走这条）。
pub fn Demuxer::has_subtitle(self : Demuxer) -> Bool {
  vf_subtitle_stream(self.fmt) >= 0
}

///|
/// 视频流原生宽（无视频流 0）。
pub fn Demuxer::stream_width(self : Demuxer) -> Int32 {
  vf_stream_width(self.fmt)
}

///|
/// 视频流原生高（无视频流 0）。
pub fn Demuxer::stream_height(self : Demuxer) -> Int32 {
  vf_stream_height(self.fmt)
}

///|
/// 时长秒（容器未知时 0）。
pub fn Demuxer::duration_s(self : Demuxer) -> Double {
  vf_duration_s(self.fmt)
}

///|
/// 视频流帧率（avg_frame_rate，未知 0）。
pub fn Demuxer::video_fps(self : Demuxer) -> Double {
  vf_stream_fps(self.fmt)
}

///|
/// 最近一次 decode_rgba 成功帧的 pts（秒，与 duration 同轴；未解或
/// 流无时间戳 -1）。seek 后重置为 -1。
pub fn Demuxer::last_frame_pts(self : Demuxer) -> Double {
  vf_frame_pts_s(self.dec)
}

///|
/// 打开视频解码器（RGBA 输出）。width/height 为输出帧目标尺寸
/// （0 = 源尺寸）。已开时幂等。
pub fn Demuxer::open_video_decoder(
  self : Demuxer,
  width~ : Int32 = 0,
  height~ : Int32 = 0,
  hw~ : Bool = false,
) -> Result[Unit, VfError] {
  if vf_dec_width(self.dec) > 0 {
    return Ok(())
  }
  if !self.has_video() {
    return Err(DecodeFailed("无视频流"))
  }
  // FFI 裸指针立即装 struct 字段（同 open 的 GC 隔离约定）
  // 硬解是显式请求（定案：默认关）；建不出来由桩内部回落并记状态
  let dec : VfDecBox = {
    h: if hw {
      vf_open_video_decoder_hw(self.fmt, width, height, 1)
    } else {
      vf_open_video_decoder(self.fmt, width, height)
    },
  }
  if vf_dec_width(dec.h) <= 0 {
    vf_close_decoder(dec.h)
    return Err(DecodeFailed("视频解码器初始化失败"))
  }
  self.dec = dec.h
  Ok(())
}

///|
/// 打开音频解码器（s16 交错 PCM 输出）。已开时幂等。
pub fn Demuxer::open_audio_decoder(self : Demuxer) -> Result[Unit, VfError] {
  if vf_adec_channels(self.adec) > 0 {
    return Ok(())
  }
  if !self.has_audio() {
    return Err(DecodeFailed("无音频流"))
  }
  let adec : VfADecBox = { h: vf_open_audio_decoder(self.fmt), }
  if vf_adec_channels(adec.h) <= 0 {
    vf_close_audio_decoder(adec.h)
    return Err(DecodeFailed("音频解码器初始化失败"))
  }
  self.adec = adec.h
  Ok(())
}

///|
/// 音频解码输出声道数（未开音频解码器 0）。
pub fn Demuxer::audio_channels(self : Demuxer) -> Int32 {
  vf_adec_channels(self.adec)
}

///|
/// 音频解码输出采样率（未开音频解码器 0）。
pub fn Demuxer::audio_rate(self : Demuxer) -> Int32 {
  vf_adec_rate(self.adec)
}

///|
/// 视频解码输出宽（未开视频解码器 0）。
pub fn Demuxer::out_width(self : Demuxer) -> Int32 {
  vf_dec_width(self.dec)
}

///|
/// 视频解码输出高（未开视频解码器 0）。
pub fn Demuxer::out_height(self : Demuxer) -> Int32 {
  vf_dec_height(self.dec)
}

///|
/// 视频硬解状态：0=软解 1=硬解 2=已回落（回落原因见 `hw_reason`）。
/// 三档如实报——回落不许报成硬解。
pub fn Demuxer::hw_status(self : Demuxer) -> Int32 {
  vf_hw_status(self.dec)
}

///|
/// 回落原因（没回落给空串）。
///
/// Bytes::from_array 是拷贝语义：FFI 写进的是产物本身，必须绑定局部变量
/// 再读——读原 FixedArray 拿到的是没被写过的内存。
pub fn Demuxer::hw_reason(self : Demuxer) -> String {
  let cap = 160
  let out = Bytes::from_array(FixedArray::make(cap, b'\x00'))
  let n = vf_hw_reason(self.dec, out, cap)
  if n <= 0 {
    ""
  } else {
    @utf8.decode_lossy(out[:n])
  }
}

///|
/// 帧输出策略位（H2，方案 §五）：0=SwScale（当前唯一已落地档，硬件帧经
/// transfer_data 下行后走 sws 出 RGBA）。GPU 线落地时加 1=DirectTexture——
/// 只动 C 侧输出端一行，解码端（hwdevice 建立、回落、计数）零改动。
pub fn Demuxer::transfer_mode(self : Demuxer) -> Int32 {
  vf_transfer_mode(self.dec)
}

///|
/// 帧输出策略位设置（H2 接线，方案 §五）：0=SwScale、1=DirectTexture，
/// 位可设可读（`transfer_mode()`）。直纹理档未落地——设 1 后输出端如实
/// 不出帧（`decode_rgba()` 给 None），GPU 线落地时解码端零改动；未知档位
/// 回 Err 且位保持原值。
pub fn Demuxer::set_transfer_mode(
  self : Demuxer,
  mode : Int32,
) -> Result[Unit, String] {
  if mode == 0 || mode == 1 {
    vf_set_transfer_mode(self.dec, mode)
    Ok(())
  } else {
    Err("未知档位：\{mode}（0=SwScale、1=DirectTexture）")
  }
}

///|
/// 解码下一帧为 RGBA 字节（恰好 out_w*out_h*4 长度；流结束/未开
/// 视频解码器给 None）。
pub fn Demuxer::decode_rgba(self : Demuxer) -> Bytes? {
  let w = vf_dec_width(self.dec)
  let h = vf_dec_height(self.dec)
  if w <= 0 || h <= 0 {
    return None
  }
  let len = w * h * 4
  let buf = FixedArray::make(len, b'\x00')
  let out = Bytes::from_array(buf)
  match vf_decode_next(self.dec, out, len) {
    1 => Some(out)
    _ => None
  }
}

///|
/// 解码下一段音频为 s16 交错 PCM（单帧音频 ~1024-1536 样本；流结束/
/// 未开音频解码器给 None）。每次内部分配精确长度字节。
pub fn Demuxer::decode_pcm(self : Demuxer) -> Bytes? {
  let ch = vf_adec_channels(self.adec)
  if ch <= 0 {
    return None
  }
  let cap = 65536
  let raw = FixedArray::make(cap, b'\x00')
  let out = Bytes::from_array(raw)
  let frames = vf_decode_pcm(self.adec, out, cap)
  if frames <= 0 {
    return None
  }
  let len = frames * ch * 2
  if len == cap {
    return Some(out)
  }
  let exact = FixedArray::make(len, b'\x00')
  exact.blit_from_bytes(0, out, 0, len)
  Some(Bytes::from_array(exact))
}

///|
/// 跳转到指定秒（已开的视频/音频解码器各自时间戳级 seek 并冲刷）。
pub fn Demuxer::seek(self : Demuxer, t_s : Double) -> Result[Unit, VfError] {
  let mut ok = true
  if vf_dec_width(self.dec) > 0 && vf_seek_s(self.dec, t_s) != 0 {
    ok = false
  }
  if vf_adec_channels(self.adec) > 0 && vf_aseek_s(self.adec, t_s) != 0 {
    ok = false
  }
  if ok {
    Ok(())
  } else {
    Err(DecodeFailed("seek 失败"))
  }
}

///|
/// 关闭解码器与容器（之后不可再用）。
pub fn Demuxer::close(self : Demuxer) -> Unit {
  vf_close_decoder(self.dec)
  vf_close_audio_decoder(self.adec)
  vf_close(self.fmt)
}

///|
/// 剥掉 ASS 对话行的前缀，只留给人看的文本。
///
/// 为什么在 FFI 层做：部分文本字幕解码器（mov_text 即其一）不填 `rect->text`、
/// 只给整行 ASS 对话 `ReadOrder,Layer,Style,Name,MarL,MarR,MarV,Effect,文本`，
/// 那是**解码器输出的形状**而不是字幕内容，归一化是搬运的一部分。
/// 判据保守：至少八个逗号，且 `ReadOrder` 是非空数字、三个边距字段是数字或空
/// 才剥（样式名/人名/特效是自由文本，不能当判据），否则整行原样返回——
/// 所以正文里带逗号的普通字幕（「你好, 世界」）不会被切掉半句。
pub fn subtitle_ass_text(line : String) -> String {
  let bs = @utf8.encode(line)
  // @utf8.encode 末尾可能带一个 NUL（FFI 约定），按实际字节长度算
  let n = if bs.length() > 0 && bs[bs.length() - 1] == b'\x00' {
    bs.length() - 1
  } else {
    bs.length()
  }
  let marks : Array[Int32] = []
  let mut i = 0
  while i < n {
    if bs[i] == b',' {
      marks.push(i)
    }
    i = i + 1
  }
  if marks.length() < 8 {
    return line
  }
  // 字段 [a,b) 是否「空或全数字」
  let numeric = fn(a : Int32, b : Int32) -> Bool {
    let mut j = a
    while j < b {
      let c = bs[j]
      if c < b'0' || c > b'9' {
        return false
      }
      j = j + 1
    }
    true
  }
  // ReadOrder 必须是非空数字；三个边距字段允许空。样式名/人名/特效是自由文本，
  // 所以不能拿它们当判据——少了这条，正文里恰好有八个逗号的字幕会被切掉半句
  let shaped = marks[0] > 0 &&
    numeric(0, marks[0]) &&
    numeric(marks[3] + 1, marks[4]) &&
    numeric(marks[4] + 1, marks[5]) &&
    numeric(marks[5] + 1, marks[6])
  if !shaped {
    return line
  }
  @utf8.decode_lossy(bs[marks[7] + 1:n])
}

///|
/// 一条内嵌字幕：起止秒 + 文本。
pub(all) struct SubCue {
  start_s : Double
  end_s : Double
  text : String
}

///|
/// 内嵌字幕：把容器里的字幕流整条读成 `SubCue` 列表。
///
/// 三条口径：① **另开一份容器读**，不碰视频/音频解码器的读位置，所以播放中途
/// 也能调；② 文本按字幕 rect 拼接（多条以 `\n` 分隔）并过一遍
/// `subtitle_ass_text`（解码器只给 ASS 整行时剥掉前缀），但 ASS 的 `{\an8}`、
/// `<c.xxx>` 这类**排版标记不在这里清洗**——那归上层（`yue/media` 的字幕层已有
/// 同一套剥离规则）；③ 时间戳取条目自身的起止（不填时长的流按两秒兜底）；
/// ④ 「没有这条轨」给 `Ok([])` 而不是错误，但**有轨而解不开**
/// （缺字幕解码器）给 `Err`——「没字幕」与「读失败」不能混。
pub fn subtitle_cues(path : String) -> Result[Array[SubCue], VfError] {
  match Demuxer::open(path) {
    Err(e) => Err(e)
    Ok(dm) => {
      let has = dm.has_subtitle()
      dm.close()
      if !has {
        return Ok([])
      }
      let sbox : VfSDecBox = { h: vf_sub_open(@utf8.encode(path)), }
      if vf_sub_ok(sbox.h) != 1 {
        return Err(DecodeFailed("字幕解码器不可用"))
      }
      let cues : Array[SubCue] = []
      let cap = 4096
      // 上限是护栏不是语义：字幕稀疏，两万条已经是异常流形（比如把视频帧当字幕包）
      let mut rounds = 0
      while rounds < 20000 {
        rounds = rounds + 1
        let raw = FixedArray::make(cap, b'\x00')
        let buf = Bytes::from_array(raw)
        let n = vf_sub_next(sbox.h, buf, cap)
        if n <= 0 {
          break
        }
        let keep = if n > cap - 1 { cap - 1 } else { n }
        let raw_text = @utf8.decode_lossy(buf[0:keep])
        // 一个条目可能含多个 rect（C 侧以 '\n' 拼在一起）：逐行剥 ASS 前缀
        let parts : Array[String] = []
        for ln in raw_text.split("\n") {
          parts.push(subtitle_ass_text(ln.to_owned()))
        }
        let st = vf_sub_pts_s(sbox.h)
        let en = vf_sub_end_s(sbox.h)
        cues.push({
          start_s: st,
          // 少数流不填 end_display_time（算出来与起始同刻），给两秒兜底而不是让
          // 这条字幕一闪而过
          end_s: if en > st {
            en
          } else {
            st + 2.0
          },
          text: parts.join("\n"),
        })
      }
      vf_sub_close(sbox.h)
      Ok(cues)
    }
  }
}

///|
extern "c" fn vf_version() -> Int32 = "vf_version"

///|
/// 运行期 dll 是否齐备（Windows 上会真的加载；其余平台恒为 1）。
extern "c" fn vf_rt_ready() -> Int32 = "vf_rt_ready"

///|
#borrow(path)
extern "c" fn vf_open(path : Bytes) -> VfFmt = "vf_open"

///|
#borrow(f)
extern "c" fn vf_ok(f : VfFmt) -> Int32 = "vf_ok"

///|
#borrow(f)
extern "c" fn vf_close(f : VfFmt) -> Unit = "vf_close"

///|
#borrow(f)
extern "c" fn vf_video_stream(f : VfFmt) -> Int32 = "vf_video_stream"

///|
#borrow(f)
extern "c" fn vf_audio_stream(f : VfFmt) -> Int32 = "vf_audio_stream"

///|
extern "c" fn vf_no_decoder() -> VfDec = "vf_no_decoder"

///|
extern "c" fn vf_no_audio_decoder() -> VfADec = "vf_no_audio_decoder"

///|
#borrow(f)
extern "c" fn vf_stream_width(f : VfFmt) -> Int32 = "vf_stream_width"

///|
#borrow(f)
extern "c" fn vf_stream_height(f : VfFmt) -> Int32 = "vf_stream_height"

///|
#borrow(f)
extern "c" fn vf_duration_s(f : VfFmt) -> Double = "vf_duration_s"

///|
#borrow(f)
extern "c" fn vf_stream_fps(f : VfFmt) -> Double = "vf_stream_fps"

///|
#borrow(d)
extern "c" fn vf_frame_pts_s(d : VfDec) -> Double = "vf_frame_pts_s"

///|
#borrow(f)
extern "c" fn vf_open_video_decoder(
  f : VfFmt,
  out_w : Int32,
  out_h : Int32,
) -> VfDec = "vf_open_video_decoder"

///|
extern "c" fn vf_open_video_decoder_hw(
  f : VfFmt,
  out_w : Int32,
  out_h : Int32,
  hw : Int32,
) -> VfDec = "vf_open_video_decoder_hw"

///|
extern "c" fn vf_hw_status(d : VfDec) -> Int32 = "vf_hw_status"

///|
#borrow(out)
extern "c" fn vf_hw_reason(d : VfDec, out : Bytes, cap : Int32) -> Int32 = "vf_hw_reason"

///|
extern "c" fn vf_transfer_mode(d : VfDec) -> Int32 = "vf_transfer_mode"

///|
#borrow(d)
extern "c" fn vf_set_transfer_mode(d : VfDec, mode : Int32) -> Unit = "vf_set_transfer_mode"

///|
#borrow(d)
extern "c" fn vf_close_decoder(d : VfDec) -> Unit = "vf_close_decoder"

///|
#borrow(d)
extern "c" fn vf_dec_width(d : VfDec) -> Int32 = "vf_dec_width"

///|
#borrow(d)
extern "c" fn vf_dec_height(d : VfDec) -> Int32 = "vf_dec_height"

///|
#borrow(d, out)
extern "c" fn vf_decode_next(d : VfDec, out : Bytes, out_len : Int32) -> Int32 = "vf_decode_next"

///|
#borrow(d)
extern "c" fn vf_seek_s(d : VfDec, t_s : Double) -> Int32 = "vf_seek_s"

///|
#borrow(f)
extern "c" fn vf_open_audio_decoder(f : VfFmt) -> VfADec = "vf_open_audio_decoder"

///|
#borrow(d)
extern "c" fn vf_close_audio_decoder(d : VfADec) -> Unit = "vf_close_audio_decoder"

///|
#borrow(d)
extern "c" fn vf_adec_channels(d : VfADec) -> Int32 = "vf_adec_channels"

///|
#borrow(d)
extern "c" fn vf_adec_rate(d : VfADec) -> Int32 = "vf_adec_rate"

///|
#borrow(d, out)
extern "c" fn vf_decode_pcm(d : VfADec, out : Bytes, out_len : Int32) -> Int32 = "vf_decode_pcm"

///|
#borrow(d)
extern "c" fn vf_aseek_s(d : VfADec, t_s : Double) -> Int32 = "vf_aseek_s"

///|
#borrow(f)
extern "c" fn vf_subtitle_stream(f : VfFmt) -> Int32 = "vf_subtitle_stream"

///|
#borrow(path)
extern "c" fn vf_sub_open(path : Bytes) -> VfSDec = "vf_sub_open"

///|
#borrow(d)
extern "c" fn vf_sub_ok(d : VfSDec) -> Int32 = "vf_sub_ok"

///|
#borrow(d, out)
extern "c" fn vf_sub_next(d : VfSDec, out : Bytes, out_len : Int32) -> Int32 = "vf_sub_next"

///|
#borrow(d)
extern "c" fn vf_sub_pts_s(d : VfSDec) -> Double = "vf_sub_pts_s"

///|
#borrow(d)
extern "c" fn vf_sub_end_s(d : VfSDec) -> Double = "vf_sub_end_s"

///|
#borrow(d)
extern "c" fn vf_sub_close(d : VfSDec) -> Unit = "vf_sub_close"

///|
#external
pub type VfFmt

///|
#external
pub type VfDec

///|
#external
pub type VfADec

///|
#external
pub type VfSDec

///|
/// 裸码流视频解码器的 FFI 句柄。
#external
pub type VfRawDec

///|
/// 一帧裸流解码结果：BGRA 字节（恰好 w*h*4）+ 尺寸。
pub(all) struct RawFrame {
  data : Bytes
  w : Int32
  h : Int32
}

///|
/// 裸码流视频解码器（无容器，包由调用方喂）。
///
/// scrcpy 式 socket 流的消费面：每包一个完整访问单元（编码一帧画面所需的
/// 全部数据），首包是 config 包（SPS/PPS 或 AV1 sequence header）也按普通
/// 包喂。低延迟口径：单线程、LOW_DELAY、每包只保留最后一帧；输出 BGRA。
pub(all) struct RawVideoDecoder {
  mut h : VfRawDec
}

///|
/// 读解码器的原因缓冲（与 hw_reason 同形）。
///
/// Bytes::from_array 是拷贝语义：FFI 写进的是产物本身，必须绑定局部变量
/// 再读——读原 FixedArray 拿到的是没被写过的内存。
fn raw_err_text(h : VfRawDec) -> String {
  let cap = 160
  let out = Bytes::from_array(FixedArray::make(cap, b'\x00'))
  let n = vf_raw_err(h, out, cap)
  if n <= 0 {
    ""
  } else {
    @utf8.decode_lossy(out[:n])
  }
}

///|
/// 打开裸流视频解码器。
///
/// codec 取 "h264" / "h265" / "hevc" / "av1"（h265 是 hevc 的别名），按
/// avcodec_find_decoder_by_name 查找；不存在的名字给 OpenFailed，原因见
/// 消息。纯软解（默认不硬解）。
pub fn RawVideoDecoder::open(codec : String) -> Result[RawVideoDecoder, VfError] {
  // FFI 返回的裸指针不能裸绑定（MoonBit GC 会把裸 extern 值当 GC 对象
  // drop），必须立即装进 struct 字段（extern 类型字段不归 GC 管理）
  let dec : RawVideoDecoder = { h: vf_raw_open(@utf8.encode(codec)), }
  if vf_raw_ok(dec.h) != 1 {
    let msg = raw_err_text(dec.h)
    vf_raw_close(dec.h)
    if msg.length() > 0 {
      return Err(OpenFailed("\{codec}：\{msg}"))
    }
    return Err(OpenFailed(codec))
  }
  Ok(dec)
}

///|
/// 喂一个完整访问单元（首包 config 也按普通包喂）。pts 按微秒。
///
/// 坏包静默丢弃、流继续（低延迟流不重传不重试），原因记入 `last_error()`。
pub fn RawVideoDecoder::feed(
  self : RawVideoDecoder,
  packet : Bytes,
  pts : Int64,
) -> Unit {
  vf_raw_feed(self.h, packet, packet.length(), pts)
}

///|
/// 向下取偶的正整数，下限 2（sws 与多数渲染面对奇数尺寸要求严）。
fn raw_even_floor(v : Double) -> Int32 {
  let n = v.to_int()
  let even = n - n % 2
  if even < 2 {
    2
  } else {
    even
  }
}

///|
/// 取走自上次 take 之后的新帧，转 BGRA。没有新帧给 None。
///
/// max_width > 0 时按比例缩到不超过 max_width（宽高取偶、下限 2），
/// 输出尺寸与返回帧的 w*h*4 一致。take 后清新帧标记。
pub fn RawVideoDecoder::take_bgra(
  self : RawVideoDecoder,
  max_width~ : Int32 = 0,
) -> RawFrame? {
  if vf_raw_fresh(self.h) != 1 {
    return None
  }
  let sw = vf_raw_width(self.h)
  let sh = vf_raw_height(self.h)
  if sw <= 0 || sh <= 0 {
    return None
  }
  let scale = if max_width > 0 && sw > max_width {
    max_width.to_double() / sw.to_double()
  } else {
    1.0
  }
  let w = raw_even_floor(sw.to_double() * scale)
  let h = raw_even_floor(sh.to_double() * scale)
  // 尺寸护栏：恶意流可报出超大尺寸，像素面超 256MB 直接放弃不作输入
  if w <= 0 || h <= 0 || w.to_int64() * h.to_int64() > 1L << 26 {
    return None
  }
  let len = w * h * 4
  let out = Bytes::from_array(FixedArray::make(len, b'\x00'))
  match vf_raw_take(self.h, out, len, w, h) {
    1 => Some({ data: out, w, h })
    _ => None
  }
}

///|
/// 最近一次异常的原因（无异常空串）。open 失败、坏包、尺寸异常都会留下
/// 可读文案。
pub fn RawVideoDecoder::last_error(self : RawVideoDecoder) -> String {
  raw_err_text(self.h)
}

///|
/// 关闭并释放（之后不可再用；重复 close 安全，close 后再 open 互不影响）。
pub fn RawVideoDecoder::close(self : RawVideoDecoder) -> Unit {
  vf_raw_close(self.h)
  self.h = vf_raw_no_decoder()
}

///|
#borrow(codec)
extern "c" fn vf_raw_open(codec : Bytes) -> VfRawDec = "vf_raw_open"

///|
#borrow(d)
extern "c" fn vf_raw_ok(d : VfRawDec) -> Int32 = "vf_raw_ok"

///|
#borrow(d, out)
extern "c" fn vf_raw_err(d : VfRawDec, out : Bytes, cap : Int32) -> Int32 = "vf_raw_err"

///|
#borrow(d)
extern "c" fn vf_raw_close(d : VfRawDec) -> Unit = "vf_raw_close"

///|
extern "c" fn vf_raw_no_decoder() -> VfRawDec = "vf_raw_no_decoder"

///|
#borrow(d, packet)
extern "c" fn vf_raw_feed(
  d : VfRawDec,
  packet : Bytes,
  len : Int32,
  pts : Int64,
) -> Unit = "vf_raw_feed"

///|
#borrow(d)
extern "c" fn vf_raw_fresh(d : VfRawDec) -> Int32 = "vf_raw_fresh"

///|
#borrow(d)
extern "c" fn vf_raw_width(d : VfRawDec) -> Int32 = "vf_raw_width"

///|
#borrow(d)
extern "c" fn vf_raw_height(d : VfRawDec) -> Int32 = "vf_raw_height"

///|
#borrow(d, out)
extern "c" fn vf_raw_take(
  d : VfRawDec,
  out : Bytes,
  out_len : Int32,
  out_w : Int32,
  out_h : Int32,
) -> Int32 = "vf_raw_take"
