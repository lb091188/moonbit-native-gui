// 富文本高 DPI 口径回归：会话按倍率放大字号后量高同比、画布缩放下墨迹守盒。
// 两条都要真后端——回退估算档建不了富文本会话。draw_at 的纯光栅臂倍率路径
// 在 Windows/mac/bare 档执行；cairo 档同一用例验「墨迹守盒」不回归。

///|
test "富文本会话按倍率放大字号：量高同比放大" {
  if !wb_text_real() {
    println(
      "text: skip [需真后端]（回退估算档建不了富文本会话）",
    )
    return
  }
  let at = AttributedText::new("Hello 你好")
  at.set_font(Font::new("", 13.0))
  at.set_font_for(Font::new("", 20.0), 0, 5)
  let h1 = at.rt()
  let h2 = at.rt_scaled(2.0)
  if h1 == 0L || h2 == 0L {
    if h1 != 0L {
      rt_free(h1)
    }
    if h2 != 0L {
      rt_free(h2)
    }
    println("text: skip [富文本会话建不出]")
    return
  }
  let w1 = Ref(0.0)
  let hh1 = Ref(0)
  let bl1 = Ref(0)
  let w2 = Ref(0.0)
  let hh2 = Ref(0)
  let bl2 = Ref(0)
  let ok1 = rt_measure(h1, 500.0, w1, hh1, bl1)
  let ok2 = rt_measure(h2, 1000.0, w2, hh2, bl2)
  rt_free(h1)
  rt_free(h2)
  assert_eq(ok1, 1)
  assert_eq(ok2, 1)
  // 全字号乘 2：单行自然高同比放大，留 ±3px 给取整与行高地板
  assert_true(
    hh2.val >= hh1.val * 2 - 3 && hh2.val <= hh1.val * 2 + 3,
    msg="倍率会话的量高没有同比放大：1x=\{hh1.val} 2x=\{hh2.val}",
  )
}

///|
test "富文本高 DPI 画布：墨迹只落在放大后的逻辑盒内" {
  if !wb_text_real() {
    println("text: skip [需真后端]（回退估算档画不了字）")
    return
  }
  let bm = @render.Bitmap::new(240, 120)
  let p = @render.Painter::new(bm)
  p.scale(2.0, 2.0)
  let at = AttributedText::new("Mp 高清")
  at.set_font(Font::new("", 14.0))
  at.set_color_for("#ff0000", 3, 6)
  let ok = at.draw_at(p, 20.0, 20.0, 80.0, 30.0)
  p.end()
  assert_eq(ok, true)
  // 逻辑盒 (20,20)-(100,50) 经 CTM 2x 落设备 (40,40)-(200,100)。
  // 盒外留 2px 余量逐像素扫：有墨迹即离屏尺寸或落位口径错。
  let mut dirty = false
  for y = 0; y < 120; y = y + 1 {
    for x = 0; x < 240; x = x + 1 {
      let outside = x < 38 || x >= 202 || y < 38 || y >= 102
      if outside && bm.pixel(x, y).a > 0 {
        dirty = true
      }
    }
  }
  assert_eq(dirty, false, msg="墨迹落在放大后的逻辑盒外")
}
