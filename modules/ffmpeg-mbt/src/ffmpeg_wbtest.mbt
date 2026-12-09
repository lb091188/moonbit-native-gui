///|
/// 不存在的文件给 OpenFailed（自包含，无外部依赖）。
test "ffmpeg FFI 错误路径" {
  match Demuxer::open("/nonexistent/no.avi") {
    Err(OpenFailed(_)) => ()
    Err(_) => fail("应是 OpenFailed")
    Ok(d) => {
      d.close()
      fail("不应打开成功")
    }
  }
}

///|
/// 版本探测（动态链在加载期已保证库可达，此为防御性断言）。
test "ffmpeg FFI version" {
  inspect(ffmpeg_version() > 0, content="true")
  inspect(ffmpeg_supported(), content="true")
}

///|
/// 音频解码冒烟：testdata 内置 1 秒正弦（mp3/ogg/m4a/wav 四种容器
/// 与编码组合），打开 → 显式开音频解码器 → 累计 PCM 帧数 ≈ 1 秒 →
/// seek 后可继续解码。纯音频文件不再因无视频流被拒。
test "ffmpeg FFI 音频解码：四格式 PCM 直出" {
  let cases = [
    ("src/testdata/sine_1s.mp3", 44100),
    ("src/testdata/sine_1s.ogg", 44100),
    ("src/testdata/sine_1s.m4a", 44100),
    ("src/testdata/sine_1s.wav", 44100),
  ]
  for case in cases {
    let (path, rate) = case
    let d = match Demuxer::open(path) {
      Ok(d) => d
      Err(e) => fail("\{path} 打开失败：\{e}")
    }
    inspect(d.has_audio(), content="true")
    match d.open_audio_decoder() {
      Ok(_) => ()
      Err(e) => fail("\{path} 开音频解码器失败：\{e}")
    }
    inspect(d.audio_channels() >= 1, content="true")
    inspect(d.audio_rate(), content="\{rate}")
    // 累计解码到流结束；1 秒正弦应有 ≈ rate 帧（±0.1s 容差）
    let mut frames = 0
    let mut chunks = 0
    while true {
      match d.decode_pcm() {
        Some(pcm) => {
          frames = frames + pcm.length() / (d.audio_channels() * 2)
          chunks = chunks + 1
          if chunks > 4096 {
            fail("\{path} 解码未收敛（EOF 未达）")
          }
        }
        None => break
      }
    }
    if frames < rate * 9 / 10 || frames > rate * 11 / 10 {
      fail("\{path} 解码帧数异常：\{frames}（期望 ≈\{rate}）")
    }
    // seek 后应能继续解出 PCM
    match d.seek(0.0) {
      Ok(_) =>
        match d.decode_pcm() {
          Some(_) => ()
          None => fail("\{path} seek 后应能解出 PCM")
        }
      Err(e) => fail("\{path} seek 失败：\{e}")
    }
    d.close()
    println(
      "ffmpeg 音频解码冒烟 \{path}：\{chunks} 段共 \{frames} 帧",
    )
  }
}

///|
/// 视频解码冒烟：testdata 内置 1 秒 96x64 lavfi 测试视频（testsrc，
/// 无外部素材依赖），打开 → 显式开视频解码器 → 逐帧 RGBA → seek。
/// 帧时间戳（pts）与流帧率随帧校验：pts 非负单调、末帧贴近容器
/// 时长（与 duration 同轴的证据）、seek 后重置。
test "ffmpeg FFI 视频解码：RGBA 逐帧 + pts/帧率 + seek" {
  let d = match Demuxer::open("src/testdata/testsrc_1s.avi") {
    Ok(d) => d
    Err(e) => fail("testsrc_1s.avi 打开失败：\{e}")
  }
  inspect(d.has_video(), content="true")
  match d.open_video_decoder() {
    Ok(_) => ()
    Err(e) => fail("开视频解码器失败：\{e}")
  }
  // 流帧率：素材为 12fps
  let fps = d.video_fps()
  if fps < 11.0 || fps > 13.0 {
    fail("流帧率异常：\{fps}（期望 ≈12）")
  }
  let w = d.out_width()
  let h = d.out_height()
  inspect(w > 0, content="true")
  inspect(h > 0, content="true")
  let fb = w * h * 4
  let mut frames = 0
  let mut last_pts = -1.0
  let mut pts_monotonic = true
  while true {
    match d.decode_rgba() {
      Some(b) => {
        inspect(b.length(), content="\{fb}")
        frames = frames + 1
        let pts = d.last_frame_pts()
        if pts < 0.0 || (last_pts >= 0.0 && pts <= last_pts) {
          pts_monotonic = false
        }
        last_pts = pts
        if frames > 100 {
          fail("解码未收敛（EOF 未达）")
        }
      }
      None => break
    }
  }
  inspect(frames > 0, content="true")
  inspect(pts_monotonic, content="true")
  // 末帧 pts 贴近容器时长（1 秒素材末帧 11/12 ≈ 0.917）
  if last_pts < 0.8 || last_pts > 1.0 {
    fail("末帧 pts 异常：\{last_pts}（期望 ≈0.92）")
  }
  match d.seek(0.1) {
    Ok(_) => {
      // seek 后旧 pts 重置，不再指向 seek 前位置
      if d.last_frame_pts() != -1.0 {
        fail("seek 后 last_frame_pts 应重置为 -1")
      }
      match d.decode_rgba() {
        Some(_) => ()
        None => fail("seek 后应能解出帧")
      }
    }
    Err(e) => fail("seek 失败：\{e}")
  }
  d.close()
  println(
    "ffmpeg 视频解码冒烟 \{w}x\{h} 共 \{frames} 帧（fps=\{fps}，末帧 pts=\{last_pts}）",
  )
}

///|
/// ASS 对话行前缀剥离的判据：只在「前八字段是数字/空」时剥，正文里的逗号不动。
test "字幕文本归一化：剥 ASS 整行前缀，普通逗号不误伤" {
  assert_eq(
    subtitle_ass_text("0,0,Default,,0,0,0,,第一条字幕"),
    "第一条字幕",
  )
  assert_eq(subtitle_ass_text("你好, 世界"), "你好, 世界")
  assert_eq(
    subtitle_ass_text("正文里,有,很多,逗号,但前缀不是数字"),
    "正文里,有,很多,逗号,但前缀不是数字",
  )
  assert_eq(subtitle_ass_text(""), "")
  // 字段数不足八段的一律原样（宁可不剥，也不把正文切一半）
  assert_eq(
    subtitle_ass_text("0,0,Default,,0,0,0,短行"),
    "0,0,Default,,0,0,0,短行",
  )
}

///|
/// 内嵌字幕轨：`av_1s_subs.mp4` 是 h264 + aac + mov_text 三流，两条字幕分别落在
/// 0.2s 与 0.6s。四条判据：① 容器报有字幕流；② 整条读出的条数/时间戳/中文文本
/// 对得上（mov_text 解码器只给 ASS 整行，前缀必须已被剥掉）；③ 读字幕**不搅动**
/// 同一路径上视频解码器的读位置（另开一份容器这条设计的全部理由）；
/// ④ 「没有这条轨」与「文件打不开」分开报。
test "ffmpeg FFI 内嵌字幕：整条读出、剥前缀、不搅动主时间轴" {
  let path = "src/testdata/av_1s_subs.mp4"
  let dm = match Demuxer::open(path) {
    Ok(d) => d
    Err(e) => fail("打开失败：\{e}")
  }
  assert_eq(dm.has_subtitle(), true)
  assert_eq(dm.open_video_decoder(width=96, height=64) is Ok(_), true)
  let f1 = dm.decode_rgba()
  assert_eq(f1 is Some(_), true)
  let p1 = dm.last_frame_pts()
  dm.close()
  // ④ 先读字幕：另开容器，不该动上面那份的读位置
  let cues = match subtitle_cues(path) {
    Err(e) => fail("字幕读取失败：\{e}")
    Ok(c) => c
  }
  assert_eq(cues.length(), 2)
  assert_true(cues[0].start_s > 0.15 && cues[0].start_s < 0.25)
  assert_eq(cues[0].text, "第一条字幕")
  assert_true(cues[0].end_s > cues[0].start_s)
  assert_true(cues[1].start_s > 0.55 && cues[1].start_s < 0.65)
  assert_eq(cues[1].text, "第二条带标记")
  // ③ 再开一份继续解：第一帧之后仍能解出更晚的帧（读位置没被字幕 drain 掉）
  let dm2 = match Demuxer::open(path) {
    Ok(d) => d
    Err(e) => fail("二次打开失败：\{e}")
  }
  assert_eq(dm2.open_video_decoder(width=96, height=64) is Ok(_), true)
  let mut seen = 0
  let mut last_pts = p1
  while seen < 3 {
    seen = seen + 1
    match dm2.decode_rgba() {
      Some(_) => last_pts = dm2.last_frame_pts()
      None => break
    }
  }
  assert_true(seen >= 2)
  assert_true(last_pts > p1)
  dm2.close()
  // ④ 没有字幕流的文件：Ok([])；打不开的文件：Err(OpenFailed)
  match subtitle_cues("src/testdata/sine_1s.m4a") {
    Ok(c) => assert_eq(c.length(), 0)
    Err(e) => fail("无字幕流应是 Ok([])，实际 \{e}")
  }
  match subtitle_cues("/nonexistent/no.mp4") {
    Err(OpenFailed(_)) => ()
    Err(e) => fail("应是 OpenFailed，实际 \{e}")
    Ok(c) => fail("不存在的文件不该成功，实际 \{c.length()} 条")
  }
}

///|
test "ffmpeg 硬解：显式请求下的三档状态与回落等价" {
  // 软解基准：同素材、同输出尺寸的第一帧
  let soft = match Demuxer::open("src/testdata/testsrc_1s.avi") {
    Ok(d) => d
    Err(e) => fail("软解打开失败：\{e}")
  }
  match soft.open_video_decoder(width=96, height=64) {
    Ok(_) => ()
    Err(e) => fail("软解开解码器失败：\{e}")
  }
  let base = match soft.decode_rgba() {
    Some(b) => b
    None => fail("软解没出帧")
  }
  // 策略位要在 close 前取：close 会释放 dec/adec/fmt，之后调 transfer_mode()
  // 是读已释放句柄（Windows 实测读到垃圾值 1460169804）
  let soft_transfer = soft.transfer_mode()
  soft.close()
  // 硬解请求：可能真走硬件（1），也可能回落（2）——两档都要如实报
  let hw = match Demuxer::open("src/testdata/testsrc_1s.avi") {
    Ok(d) => d
    Err(e) => fail("硬解打开失败：\{e}")
  }
  match hw.open_video_decoder(width=96, height=64, hw=true) {
    Ok(_) => ()
    Err(e) => fail("硬解请求下开解码器失败：\{e}")
  }
  let st = hw.hw_status()
  assert_true(
    st == 1 || st == 2,
    msg="状态只许 1(硬解) 或 2(已回落)，实际 \{st}",
  )
  // 帧输出策略位：软解与硬解两路都只有 SwScale 一档（H2 收敛点；直纹理档
  // 随 GPU 线首消费者落地，见 proposals/gpu-architecture.md）
  assert_eq(hw.transfer_mode(), 0)
  assert_eq(soft_transfer, 0)
  if st == 2 {
    assert_true(hw.hw_reason().length() > 0, msg="回落必须带原因")
  }
  let label = if st == 1 {
    "硬解"
  } else if st == 2 {
    "已回落"
  } else {
    "软解"
  }
  println("ffmpeg 硬解冒烟 status=\{st}（\{label}）\{hw.hw_reason()}")
  let got = match hw.decode_rgba() {
    Some(b) => b
    None => fail("硬解请求路径没出帧（状态 \{st}）")
  }
  assert_eq(got.length(), base.length())
  // 硬解与回落两档都要求与软解逐字节一致（§七 正确性判据：同一素材、同一
  // sws 参数，硬件下行后像素不该有偏差）
  {
    let mut same = true
    let n = base.length()
    let mut i = 0
    while i < n {
      if got[i] != base[i] {
        same = false
        break
      }
      i += 1
    }
    assert_true(same, msg="回落帧与软解帧不一致")
  }
  hw.close()
}

///|
test "transfer_mode setter：0/1 可设可读、未知档回 Err；直纹理档如实不出帧" {
  let d = match Demuxer::open("src/testdata/testsrc_1s.avi") {
    Ok(d) => d
    Err(e) => fail("打开失败：\{e}")
  }
  match d.open_video_decoder(width=96, height=64) {
    Ok(_) => ()
    Err(e) => fail("开解码器失败：\{e}")
  }
  // 缺省档 SwScale 出帧
  assert_eq(d.transfer_mode(), 0)
  assert_true(d.decode_rgba() is Some(_), msg="SwScale 档应出帧")
  // 接线：1=DirectTexture 可设可读；未落地由输出端如实体现（不出帧，
  // 与流结束同形——错误通道归 GPU 线直纹理落地批）
  match d.set_transfer_mode(1) {
    Ok(_) => ()
    Err(e) => fail("设 1 不该报错：\{e}")
  }
  assert_eq(d.transfer_mode(), 1)
  assert_true(
    d.decode_rgba() is None,
    msg="直纹理档未落地，应如实不出帧",
  )
  // 未知档回 Err，位保持原值
  match d.set_transfer_mode(5) {
    Err(msg) =>
      assert_eq(msg, "未知档位：5（0=SwScale、1=DirectTexture）")
    Ok(_) => fail("未知档位不该成功")
  }
  assert_eq(d.transfer_mode(), 1)
  // 切回 SwScale 恢复出帧（失败帧不污染解码器状态）
  match d.set_transfer_mode(0) {
    Ok(_) => ()
    Err(e) => fail("设 0 不该报错：\{e}")
  }
  assert_true(d.decode_rgba() is Some(_), msg="切回 SwScale 应恢复出帧")
  d.close()
}

///|
/// 读测试素材（裸码流文件）。
fn load_stream(path : String) -> Bytes {
  match raw_load_file(path) {
    Some(b) => b
    None => abort("\{path} 读不到")
  }
}

///|
/// 从文件读裸码流（素材加载与 dump 回放用）。失败给 None。
fn raw_load_file(path : String) -> Bytes? {
  let cap = 1 << 20
  let out = Bytes::from_array(FixedArray::make(cap, b'\x00'))
  let n = vf_raw_load_file(@utf8.encode(path), out, cap)
  if n <= 0 {
    return None
  }
  let exact = FixedArray::make(n, b'\x00')
  exact.blit_from_bytes(0, out, 0, n)
  Some(Bytes::from_array(exact))
}

///|
#borrow(path, out)
extern "c" fn vf_raw_load_file(path : Bytes, out : Bytes, cap : Int32) -> Int32 = "vf_raw_load_file"

///|
/// NAL 类型提取：h264 头 1 字节取低 5 位；hevc 头 2 字节取高 6 位。
fn nal_type(data : Bytes, hdr : Int32, hevc~ : Bool) -> Int32 {
  if hevc {
    (data[hdr].to_int() >> 1) & 0x3F
  } else {
    data[hdr].to_int() & 0x1F
  }
}

///|
/// h264/hevc 裸流按访问单元拆包（Annex B start code 扫描）。
///
/// 判据：新 VCL 块（编码一帧画面的数据块）出现且当前包已含 VCL → 切包；
/// SPS/PPS/VPS/SEI 并入其后首包——首包天然是 config 包，与 scrcpy 的
/// 「12 字节头 + config」协议同形。
fn split_annexb_aus(data : Bytes, hevc~ : Bool = false) -> Array[Bytes] {
  let starts : Array[(Int32, Int32)] = []
  let n = data.length()
  let mut i = 0
  while i < n - 4 {
    if data[i] == b'\x00' && data[i + 1] == b'\x00' {
      if data[i + 2] == b'\x01' {
        starts.push((i, nal_type(data, i + 3, hevc~)))
        i += 3
        continue
      }
      if data[i + 2] == b'\x00' && data[i + 3] == b'\x01' {
        starts.push((i, nal_type(data, i + 4, hevc~)))
        i += 4
        continue
      }
    }
    i += 1
  }
  let cuts : Array[Int32] = []
  let mut has_vcl = false
  for st in starts {
    let (off, t) = st
    // VCL 判定：h264 类型 1-5；hevc 类型 0-31
    let vcl = if hevc { t <= 31 } else { t >= 1 && t <= 5 }
    if vcl {
      if has_vcl {
        cuts.push(off)
      }
      has_vcl = true
    }
  }
  let aus : Array[Bytes] = []
  let mut prev = 0
  for cut in cuts {
    aus.push(data[prev:cut].to_owned())
    prev = cut
  }
  aus.push(data[prev:n].to_owned())
  aus
}

///|
/// AV1 裸 OBU 流按 temporal unit 拆包：OBU_FRAME(6) 开新包，sequence header
/// 等头部 OBU 并入其后首包。obu_size 是 leb128 变长整数；ffmpeg obu muxer
/// 产物恒带 size 头，异形流不作测试输入。
fn split_obu_tus(data : Bytes) -> Array[Bytes] {
  let n = data.length()
  let marks : Array[(Int32, Bool)] = []
  let mut i = 0
  while i < n - 2 {
    let b0 = data[i].to_int()
    let typ = (b0 >> 3) & 0x0F
    let has_size = (b0 >> 1) & 0x01
    let mut size = 0
    let mut shift = 0
    let mut j = i + 1
    let mut ok = false
    while j < n && shift <= 21 {
      let b = data[j].to_int()
      size = size | ((b & 0x7F) << shift)
      shift += 7
      j += 1
      if (b & 0x80) == 0 {
        ok = true
        break
      }
    }
    if !ok || has_size == 0 {
      break
    }
    marks.push((i, typ == 6))
    i = j + size
  }
  let cuts : Array[Int32] = []
  for k in 0..<marks.length() {
    let (_, is_frame) = marks[k]
    if is_frame && k + 1 < marks.length() {
      cuts.push(marks[k + 1].0)
    }
  }
  let tus : Array[Bytes] = []
  let mut prev = 0
  for cut in cuts {
    tus.push(data[prev:cut].to_owned())
    prev = cut
  }
  tus.push(data[prev:n].to_owned())
  tus
}

///|
/// 裸流解码主冒烟：h264 素材按「首包=config + 后续包」喂，断言 open 成功、
/// 帧数、BGRA 字节数 = w*h*4、fresh 语义、重复 close 安全。
test "RawVideoDecoder h264：config 首包 + 逐 AU feed + take_bgra" {
  let aus = split_annexb_aus(load_stream("src/testdata/testsrc_1s.h264"))
  assert_true(aus.length() >= 12, msg="素材应有 12+ 个访问单元，实际 \{aus.length()}")
  let d = match RawVideoDecoder::open("h264") {
    Ok(d) => d
    Err(e) => fail("open 失败：\{e}")
  }
  let mut frames = 0
  for i in 0..<aus.length() {
    d.feed(aus[i], i.to_int64() * 83333L) // 12fps ≈ 83333 微秒/帧
    match d.take_bgra() {
      Some(f) => {
        assert_eq(f.w, 320)
        assert_eq(f.h, 240)
        assert_eq(f.data.length(), 320 * 240 * 4)
        frames = frames + 1
        if frames > 40 {
          fail("帧数未收敛")
        }
      }
      None => ()
    }
  }
  assert_true(frames >= 10, msg="至少解出 10 帧（素材 12 帧理论值），实际 \{frames}")
  // 连续第二次 take（无新 feed）：None
  assert_true(d.take_bgra() is None, msg="无新 feed 时 take 应为 None")
  d.close()
  d.close() // 重复 close 安全
  println("RawVideoDecoder h264：\{aus.length()} 包 → \{frames} 帧")
}

///|
/// max_width 缩放取偶、close 后 re-open、codec 不存在的可读错误。
test "RawVideoDecoder：max_width 缩放 + re-open + codec 校验" {
  let aus = split_annexb_aus(load_stream("src/testdata/testsrc_1s.h264"))
  let d = match RawVideoDecoder::open("h264") {
    Ok(d) => d
    Err(e) => fail("open 失败：\{e}")
  }
  d.feed(aus[0], 0L)
  let f = match d.take_bgra(max_width=160) {
    Some(f) => f
    None => fail("首包没出帧")
  }
  assert_eq(f.w, 160)
  assert_eq(f.h, 120)
  assert_eq(f.data.length(), 160 * 120 * 4)
  d.close()
  // close 后再 open 不崩、正常出帧（新解码器必须从 config 包喂起）
  let d2 = match RawVideoDecoder::open("h264") {
    Ok(d) => d
    Err(e) => fail("re-open 失败：\{e}")
  }
  d2.feed(aus[0], 0L)
  assert_true(d2.take_bgra() is Some(_), msg="re-open 后应能出帧")
  d2.close()
  // codec 不存在给可读错误
  match RawVideoDecoder::open("h267") {
    Err(OpenFailed(msg)) =>
      assert_true(msg.contains("未找到"), msg="应有可读原因：\{msg}")
    Err(_) => fail("应是 OpenFailed")
    Ok(d) => {
      d.close()
      fail("不应打开成功")
    }
  }
}

///|
/// h265（hevc 别名）：VPS/SPS/PPS 并入首包后逐 AU 喂。
test "RawVideoDecoder h265：hevc 别名 + config 首包" {
  let aus = split_annexb_aus(load_stream("src/testdata/testsrc_1s.h265"), hevc=true)
  assert_true(aus.length() >= 12, msg="素材应有 12+ 个访问单元，实际 \{aus.length()}")
  let d = match RawVideoDecoder::open("h265") {
    Ok(d) => d
    Err(e) => fail("h265 别名 open 失败：\{e}")
  }
  let mut frames = 0
  for i in 0..<aus.length() {
    d.feed(aus[i], i.to_int64() * 83333L)
    if d.take_bgra() is Some(_) {
      frames = frames + 1
    }
  }
  assert_true(frames >= 10, msg="至少 10 帧，实际 \{frames}")
  d.close()
  println("RawVideoDecoder h265：\{aus.length()} 包 → \{frames} 帧")
}

///|
/// av1：原生 av1 解码器是 ffmpeg 7.1+ 才有——缺失（如发行版 ffmpeg 4.x）按
/// 环境跳过，与 gui-media 的 ffmpeg_supported() 降级同族。
test "RawVideoDecoder av1：OBU 按 TU 拆包（无解码器环境跳过）" {
  let d = match RawVideoDecoder::open("av1") {
    Err(e) => {
      println("av1 用例跳过：本机 ffmpeg 无 av1 解码器（\{e}）")
      return
    }
    Ok(d) => d
  }
  let tus = split_obu_tus(load_stream("src/testdata/testsrc_1s.obu"))
  assert_true(tus.length() >= 8, msg="素材应有 8+ 个 temporal unit，实际 \{tus.length()}")
  let mut frames = 0
  for i in 0..<tus.length() {
    d.feed(tus[i], i.to_int64() * 83333L)
    match d.take_bgra() {
      Some(f) => {
        assert_eq(f.w, 320)
        assert_eq(f.h, 240)
        frames = frames + 1
        if frames > 40 {
          fail("帧数未收敛")
        }
      }
      None => ()
    }
  }
  assert_true(frames >= 8, msg="至少 8 帧，实际 \{frames}")
  d.close()
  println("RawVideoDecoder av1：\{tus.length()} TU → \{frames} 帧")
}
