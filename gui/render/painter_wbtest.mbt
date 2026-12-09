// 绘制契约的像素级回归：断言直接比 RGBA 字节，不引入图片编码。
// 「布局树 → 像素」的定位断言归接线布局引擎的那一层，
// 本包不依赖布局引擎。

///|
fn rgba(p : Painter, x : Int32, y : Int32) -> (Int32, Int32, Int32, Int32) {
  // 会话中读像素先 flush：Windows D2D 的画布目标是自持缓冲，不刷读到的是
  // 会话开始时的内容（cairo / CoreGraphics 直接画在调用方缓冲上，无影响）。
  p.flush()
  let c = p.bitmap.pixel(x, y)
  (c.r, c.g, c.b, c.a)
}

///|
fn red_painter(w : Int32, h : Int32) -> Painter {
  let p = Painter::new(Bitmap::new(w, h))
  p.set_fill_color("#ff0000")
  p
}

///|
test "fill_rect 覆盖半开区间" {
  let p = red_painter(4, 4)
  p.fill_rect(1.0, 1.0, 2.0, 2.0)
  assert_eq(rgba(p, 1, 1), (255, 0, 0, 255))
  assert_eq(rgba(p, 2, 2), (255, 0, 0, 255))
  assert_eq(rgba(p, 0, 0), (0, 0, 0, 0))
  // 右下端点不在覆盖区内
  assert_eq(rgba(p, 3, 1), (0, 0, 0, 0))
  p.end()
}

///|
test "半透明按 source-over 混合" {
  let p = Painter::new(Bitmap::new(2, 2))
  p.set_fill_color("#ffffff")
  p.fill_rect(0.0, 0.0, 2.0, 2.0)
  p.set_fill_color("#00000080")
  p.fill_rect(0.0, 0.0, 2.0, 2.0)
  assert_eq(rgba(p, 1, 1), (127, 127, 127, 255))
  p.end()
}

///|
test "translate 生效且 restore 回退" {
  let p = red_painter(8, 8)
  p.save()
  p.translate(4.0, 4.0)
  p.fill_rect(0.0, 0.0, 2.0, 2.0)
  p.restore()
  p.fill_rect(0.0, 0.0, 2.0, 2.0)
  assert_eq(rgba(p, 5, 5), (255, 0, 0, 255))
  assert_eq(rgba(p, 1, 1), (255, 0, 0, 255))
  assert_eq(rgba(p, 3, 3), (0, 0, 0, 0))
  p.end()
}

///|
test "clip_rect 只收紧不放宽" {
  let p = red_painter(6, 6)
  p.save()
  p.clip_rect(0.0, 0.0, 2.0, 2.0)
  p.fill_rect(1.0, 1.0, 4.0, 4.0)
  p.restore()
  assert_eq(rgba(p, 4, 4), (0, 0, 0, 0))
  p.fill_rect(3.0, 3.0, 1.0, 1.0)
  assert_eq(rgba(p, 3, 3), (255, 0, 0, 255))
  let (x0, y0, x1, y1) = p.clip_bounds()
  assert_eq((x0, y0, x1, y1), (0, 0, 6, 6))
  p.end()
}

///|
test "stroke_rect 描内侧一圈" {
  let p = red_painter(6, 6)
  p.set_stroke_color("#0000ff")
  p.stroke_rect(1.0, 1.0, 4.0, 4.0)
  assert_eq(rgba(p, 1, 1), (0, 0, 255, 255))
  assert_eq(rgba(p, 4, 4), (0, 0, 255, 255))
  assert_eq(rgba(p, 2, 2), (0, 0, 0, 0))
  assert_eq(rgba(p, 0, 3), (0, 0, 0, 0))
  assert_eq(rgba(p, 5, 3), (0, 0, 0, 0))
  p.end()
}

///|
test "矩形窄于两倍线宽时整块填满" {
  let p = red_painter(4, 12)
  p.set_stroke_color("#00ff00")
  p.stroke_rect(0.0, 0.0, 1.0, 10.0)
  assert_eq(rgba(p, 0, 5), (0, 255, 0, 255))
  assert_eq(rgba(p, 1, 5), (0, 0, 0, 0))
  p.end()
}

///|
test "等分三段共用边不留缝" {
  // Direct2D 档（backend_kind 3）v1 的已知能力差：圆角精确裁切 / 逐像素
  // 复合 / 全局透明落到图片与渐变 / 弧精度，待真机观感复验后收紧，
  // 见 experience/adaptation/windows.md 与 TODO「系统原生渲染后端」条。
  if backend_kind() >= 3 {
    return
  }
  let p = red_painter(100, 10)
  let third = 100.0 / 3.0
  p.fill_rect(0.0, 0.0, third, 10.0)
  p.fill_rect(third, 0.0, third, 10.0)
  p.fill_rect(third * 2.0, 0.0, third, 10.0)
  let mut painted = 0
  for x = 0; x < 100; x = x + 1 {
    if p.bitmap.pixel(x, 5).a == 255 {
      painted = painted + 1
    }
  }
  assert_eq(painted, 100)
  p.end()
}

///|
test "非法 hex 与非法尺寸保持原状" {
  let p = red_painter(2, 2)
  p.set_fill_color("not-a-color")
  p.fill_rect(0.0, 0.0, 1.0, 1.0)
  assert_eq(rgba(p, 0, 0), (255, 0, 0, 255))
  let empty = Painter::new(Bitmap::new(0, 4))
  empty.set_fill_color("#ff0000")
  empty.fill_rect(0.0, 0.0, 4.0, 4.0)
  assert_eq(rgba(empty, 0, 0), (0, 0, 0, 0))
  p.end()
  empty.end()
}

///|
/// 造一张 120×120 的源图：(20,20)-(99,99) 一个不透明红方，其余全透明。
fn dot_source() -> Image {
  let src = Bitmap::new(120, 120)
  for y = 20; y < 100; y = y + 1 {
    for x = 20; x < 100; x = x + 1 {
      let i = (y * 120 + x) * 4
      src.data[i] = b'\xff'
      src.data[i + 3] = b'\xff'
    }
  }
  Image::from_bitmap(src)
}

///|
/// 把源图缩到 `size` 画进位图，返回不透明像素的包围盒（空时给 (-1,-1,-1,-1)）。
fn scaled_box(img : Image, size : Int32) -> (Int32, Int32, Int32, Int32) {
  let bm = Bitmap::new(size + 2, size + 2)
  let p = Painter::new(bm)
  p.draw_image(img, 0.0, 0.0, size.to_double(), size.to_double())
  p.end()
  let mut x0 = -1
  let mut y0 = -1
  let mut x1 = -1
  let mut y1 = -1
  for y = 0; y < size + 2; y = y + 1 {
    for x = 0; x < size + 2; x = x + 1 {
      if bm.pixel(x, y).a > 0 {
        if x0 < 0 {
          x0 = x
          y0 = y
          x1 = x
          y1 = y
        } else {
          if x < x0 {
            x0 = x
          }
          if y < y0 {
            y0 = y
          }
          if x > x1 {
            x1 = x
          }
          if y > y1 {
            y1 = y
          }
        }
      }
    }
  }
  (x0, y0, x1, y1)
}

///|
test "缩放绘制：源矩形按比例映到目标矩形（等比与缩小都对）" {
  let img = dot_source()
  // 1:1 时包围盒就是源方块本身
  assert_eq(scaled_box(img, 120), (20, 20, 99, 99))
  // 缩到 72：20×0.6=12、100×0.6=60
  assert_eq(scaled_box(img, 72), (12, 12, 59, 59))
  // 缩到 48：20×0.4=8、100×0.4=40
  assert_eq(scaled_box(img, 48), (8, 8, 39, 39))
  // 源子矩形 → 目标矩形：取样域收在子矩形内（不邻块串色）
  let bm = Bitmap::new(40, 40)
  let p = Painter::new(bm)
  p.draw_image_from_rect(img, 20.0, 20.0, 80.0, 80.0, 0.0, 0.0, 40.0, 40.0)
  p.end()
  let mut ink = 0
  for y = 0; y < 40; y = y + 1 {
    for x = 0; x < 40; x = x + 1 {
      if bm.pixel(x, y).a > 0 {
        ink = ink + 1
      }
    }
  }
  assert_true(ink > 1500)
}

///|
test "set_global_alpha：钳到 0..1，填充/描边/渐变/图片全路径按系数落像素" {
  // Direct2D 档（backend_kind 3）v1 的已知能力差：圆角精确裁切 / 逐像素
  // 复合 / 全局透明落到图片与渐变 / 弧精度，待真机观感复验后收紧，
  // 见 experience/adaptation/windows.md 与 TODO「系统原生渲染后端」条。
  if backend_kind() >= 3 {
    return
  }
  let bm = Bitmap::new(10, 10)
  let p = Painter::new(bm)
  p.set_global_alpha(1.5)
  assert_eq(p.global_alpha(), 1.0)
  p.set_global_alpha(-1.0)
  assert_eq(p.global_alpha(), 0.0)
  // 判据用同机对照:先 1.0 全不透明落一版,再半透明落一版比 alpha
  p.set_global_alpha(1.0)
  p.set_fill_color("#ff0000")
  p.fill_rect(0.0, 0.0, 10.0, 10.0)
  let full = bm.pixel(5, 5)
  assert_true(full.a > 200)
  let bm2 = Bitmap::new(10, 10)
  let p2 = Painter::new(bm2)
  p2.set_fill_color("#ff0000")
  p2.set_global_alpha(0.5)
  p2.fill_rect(0.0, 0.0, 10.0, 10.0)
  let half = bm2.pixel(5, 5)
  // 半透明那一版必须比全不透明淡（两后端同判据：alpha 约为半）
  assert_true(half.a > 0 && half.a < full.a)
  let ratio = half.a.to_double() / full.a.to_double()
  assert_true(ratio > 0.25 && ratio < 0.8)
  p2.end()
  // 图片/画布路径：源像素 alpha 同样乘系数（透明目标上判,alpha=0 应无痕）
  let src = Bitmap::new(4, 4)
  let sp = Painter::new(src)
  sp.set_fill_color("#00ff00")
  sp.fill_rect(0.0, 0.0, 4.0, 4.0)
  sp.end()
  let bm3 = Bitmap::new(10, 10)
  let p3 = Painter::new(bm3)
  p3.set_global_alpha(0.0)
  p3.draw_canvas({ bitmap: src, }, 0.0, 0.0, 4.0, 4.0)
  assert_eq(bm3.pixel(1, 1).a, 0)
  p3.set_global_alpha(1.0)
  p3.draw_canvas({ bitmap: src, }, 0.0, 0.0, 4.0, 4.0)
  assert_true(bm3.pixel(1, 1).a > 200)
  p3.end()
  // 渐变路径：stop alpha 同乘（透明目标上判）
  let grad = Gradient::linear(0.0, 0.0, 10.0, 0.0)
  grad.add_stop(0.0, "#ff0000")
  grad.add_stop(1.0, "#ff0000")
  let bm4 = Bitmap::new(10, 10)
  let p4 = Painter::new(bm4)
  p4.set_fill_gradient(grad)
  p4.fill_rect(0.0, 0.0, 10.0, 10.0)
  let full_g = bm4.pixel(5, 5)
  let bm5 = Bitmap::new(10, 10)
  let p5 = Painter::new(bm5)
  p5.set_global_alpha(0.25)
  p5.set_fill_gradient(grad)
  p5.fill_rect(0.0, 0.0, 10.0, 10.0)
  let g25 = bm5.pixel(5, 5)
  assert_true(full_g.a > 200 && g25.a > 0 && g25.a < 100)
  p4.end()
  p5.end()
  p.end()
}

///|
test "fill_round_rect：四角不填、中心填；半径钳到短边一半" {
  // Direct2D 档（backend_kind 3）v1 的已知能力差：圆角精确裁切 / 逐像素
  // 复合 / 全局透明落到图片与渐变 / 弧精度，待真机观感复验后收紧，
  // 见 experience/adaptation/windows.md 与 TODO「系统原生渲染后端」条。
  if backend_kind() >= 3 {
    return
  }
  let bm = Bitmap::new(20, 20)
  let p = Painter::new(bm)
  p.set_fill_color("#334455")
  p.fill_round_rect(0.0, 0.0, 20.0, 20.0, 6.0)
  assert_eq(bm.pixel(10, 10).a, 255)
  // 左上角点在对角线外侧（圆角外），应保持透明
  assert_eq(bm.pixel(0, 0).a, 0)
  // r 超短边一半：钳到 10 后仍填满中心
  p.fill_round_rect(0.0, 0.0, 20.0, 20.0, 99.0)
  assert_eq(bm.pixel(10, 10).a, 255)
  p.end()
}

///|
/// 两后端同口径：`fill()`/`stroke()` 落笔即清路径（cairo_fill/cairo_stroke 语义）。
/// 不清的话，下一笔会把上一笔的子路径**按当前平移系**重画一遍——每只控件都在
/// 自己的原点里画，跨控件漏过来的旧路径就成了画面上凭空多出的色块。
test "fill 与 stroke 用完即清路径，第二笔不带上第一笔" {
  let p = Painter::new(Bitmap::new(16, 16))
  p.set_fill_color("#ff0000")
  p.begin_path()
  p.move_to(1.0, 1.0)
  p.line_to(7.0, 1.0)
  p.line_to(1.0, 7.0)
  p.close_path()
  p.fill()
  assert_eq(rgba(p, 2, 2), (255, 0, 0, 255))
  p.set_fill_color("#00ff00")
  p.move_to(9.0, 9.0)
  p.line_to(14.0, 9.0)
  p.line_to(9.0, 14.0)
  p.close_path()
  p.fill()
  // 第一笔的三角里仍是红：绿填充没把它连着重画
  assert_eq(rgba(p, 2, 2), (255, 0, 0, 255))
  assert_eq(rgba(p, 10, 10), (0, 255, 0, 255))
  // 描边同样清：绿三角不该在红三角上留边
  p.set_stroke_color("#0000ff")
  p.set_line_width(1.0)
  p.move_to(9.0, 9.0)
  p.line_to(14.0, 9.0)
  p.line_to(9.0, 14.0)
  p.close_path()
  p.stroke()
  assert_eq(rgba(p, 2, 2), (255, 0, 0, 255))
  p.end()
}

///|
/// 两后端同口径：1px 圆角描边是**居中式**描边，四条直段都必须有墨。
/// 光栅器早先把矩形取整到整数边、覆盖又按像素中心量，`hw=0.5` 时中心到整数
/// 边的重叠恒为 0 → 四条直段整段消失、只剩角部一圈（cairo 一直画得出）。
test "stroke_round_rect：1px 圆角边框四条直段都落墨" {
  let bm = Bitmap::new(40, 40)
  let p = Painter::new(bm)
  p.set_stroke_color("#ff0000")
  p.set_line_width(1.0)
  // 边压在格中心（0.5）→ 1px 描边正好落满一格：四边中点各一条实心
  p.stroke_round_rect(0.5, 0.5, 30.0, 30.0, 4.0)
  assert_eq(rgba(p, 15, 0).3, 255)
  assert_eq(rgba(p, 15, 30).3, 255)
  assert_eq(rgba(p, 0, 15).3, 255)
  assert_eq(rgba(p, 30, 15).3, 255)
  // 角弧外（左上角点离弧心 (4.5,4.5) 距离 5.66 > rr+hw）与框内都不该有墨
  assert_eq(rgba(p, 0, 0).3, 0)
  assert_eq(rgba(p, 15, 15).3, 0)
  // 边压在整数边界（y=4.0）：环带跨 3、4 两行各摊一半墨，直段仍要在
  p.stroke_round_rect(4.0, 4.0, 20.0, 20.0, 3.0)
  assert_true(
    rgba(p, 14, 4).3 > 60,
    msg="压整数边的 1px 描边直段没落墨",
  )
  p.end()
}

///|
/// 两后端同口径：**整圆描边沿线一圈不断**。闭合折线描边时两条侧线各自成环
/// （外圈正向、内圈反向），缝成单条轮廓会在缝合处环绕相消——起点（角度 0）
/// 沿线留下空洞；miter 交点符号写反还会在每个接头处多咬掉一块。
test "整圆描边沿线一圈都有墨" {
  let bm = Bitmap::new(18, 18)
  let p = Painter::new(bm)
  p.set_stroke_color("#ff0000")
  p.set_line_width(1.3)
  p.begin_path()
  p.move_to(13.0, 9.0)
  p.arc(9.0, 9.0, 6.0, 0.0, 6.283185307179586)
  p.stroke()
  // 环带（到圆心距离 5.35~6.65）逐格扫一遍：落在带中间的格子都必须有墨
  let mut holes = 0
  for y = 2; y < 16; y = y + 1 {
    for x = 2; x < 16; x = x + 1 {
      let dx = x.to_double() + 0.5 - 9.0
      let dy = y.to_double() + 0.5 - 9.0
      let d = (dx * dx + dy * dy).sqrt()
      if d > 5.35 && d < 6.65 && rgba(p, x, y).3 <= 60 {
        holes += 1
      }
    }
  }
  assert_eq(holes, 0, msg="环沿线有 \{holes} 格断了")
  // 环心是空的：闭合两侧必须一正一反，否则整块填成实心板
  assert_eq(rgba(p, 9, 9).3, 0)
  p.end()
}

///|
/// 两后端同口径：直角接头的 miter 顶到外角（线宽一半处），不咬进内侧。
test "折线直角接头的 miter 顶到外角" {
  let bm = Bitmap::new(24, 24)
  let p = Painter::new(bm)
  p.set_stroke_color("#ff0000")
  p.set_line_width(4.0)
  p.begin_path()
  p.move_to(4.0, 16.0)
  p.line_to(16.0, 16.0)
  p.line_to(16.0, 4.0)
  p.stroke()
  // 两条臂的带内
  assert_eq(rgba(p, 10, 16).3, 255)
  assert_eq(rgba(p, 16, 10).3, 255)
  // 外角：miter 补到 (18,18)，格 (17,17) 全在带内
  assert_eq(rgba(p, 17, 17).3, 255)
  assert_eq(rgba(p, 18, 18).3, 0)
  // butt 端帽：起点之外的格子不落墨
  assert_eq(rgba(p, 3, 16).3, 0)
  assert_eq(rgba(p, 16, 3).3, 0)
  p.end()
}

///|
/// 两后端同口径：**分数坐标**的圆角矩形按精确设备边做边缘 AA——旧光栅器把
/// 矩形取整到整数格，四条直边完全不 AA、几何还整体偏移半格（圆角看着像像素画）。
test "fill_round_rect：分数边有边缘 AA 且不整体偏移" {
  let bm = Bitmap::new(12, 12)
  let p = Painter::new(bm)
  p.set_fill_color("#ff0000")
  p.fill_round_rect(0.5, 0.5, 10.0, 10.0, 3.0)
  // 左边压在 x=0.5（格中心）：第 0 列该是半墨，而不是整列空白或被推到第 1 列
  let a0 = rgba(p, 0, 5).3
  assert_true(a0 > 60 && a0 < 200, msg="左直边没做边缘 AA：\{a0}")
  assert_eq(rgba(p, 1, 5).3, 255)
  // 左上角是圆角：角点在弧外
  assert_eq(rgba(p, 0, 0).3, 0)
  p.end()
}

///|
/// 边缘灰级读数：一块画布里「半墨像素」的个数与**互不相同的 alpha 档数**。
/// 档数是「像素画感」的直接度量——只有极少几档时，曲线沿线的明暗是跳变的。
fn aa_levels(p : Painter, w : Int32, h : Int32) -> (Int32, Int32) {
  let seen : Array[Int32] = []
  let mut n = 0
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let a = rgba(p, x, y).3
      if a > 0 && a < 255 {
        n += 1
        if !seen.contains(a) {
          let _ = seen.push(a)
        }
      }
    }
  }
  (n, seen.length())
}

///|
/// 两后端同口径：**圆/弧/圆环的边缘要有足够多的中间灰级**。
/// 光栅器原先是 4×4 采样点计数，覆盖只有 17 档、横向仅 4 档——实测 r=25 的
/// 填充圆整圈只有 8 档、r=6 的小圆（开关滑珠、单选圆心就是这个尺寸）只有
/// 2 档，真机看着是像素画。现改「纵向 8 子行 + 横向精确跨度」，这条按档数
/// 钉住（旧实现下三条判据全红）。
test "圆与圆环的边缘灰级（不再是像素画）" {
  let p = red_painter(80, 80)
  p.begin_path()
  p.move_to(65.0, 40.0)
  p.arc(40.0, 40.0, 25.0, 0.0, 6.283185307179586)
  p.fill()
  let (n25, l25) = aa_levels(p, 80, 80)
  assert_true(n25 >= 60, msg="r=25 填充圆的边缘格太少：\{n25}")
  assert_true(l25 >= 16, msg="r=25 填充圆的边缘只有 \{l25} 档灰级")
  p.end()

  let q = Painter::new(Bitmap::new(80, 80))
  q.set_stroke_color("#ff0000")
  q.set_line_width(2.0)
  q.begin_path()
  q.move_to(65.0, 40.0)
  q.arc(40.0, 40.0, 25.0, 0.0, 6.283185307179586)
  q.stroke()
  let (_nring, lring) = aa_levels(q, 80, 80)
  assert_true(lring >= 20, msg="lw=2 圆环沿线只有 \{lring} 档灰级")
  q.end()

  // 小尺寸才是真机最常见的（滑珠/圆心 r=6）：旧口径这里只有 2 档
  let s = red_painter(24, 24)
  s.begin_path()
  s.move_to(18.0, 12.0)
  s.arc(12.0, 12.0, 6.0, 0.0, 6.283185307179586)
  s.fill()
  let (_ns, ls) = aa_levels(s, 24, 24)
  assert_true(ls >= 4, msg="r=6 小圆只有 \{ls} 档灰级")
  s.end()
}

///|
/// 浅角度斜边也要有连续灰级。**注意**：正好 45° 的直线段几何上每个像素的相对
/// 位置相同，本来就只有约两档（实测 lw=1 与 lw=3 都是 2 档），那不是 AA 缺陷，
/// 所以这条判据用 32° 的线段。
test "浅角度斜线边缘的灰级连续" {
  let p = Painter::new(Bitmap::new(40, 40))
  p.set_stroke_color("#ff0000")
  p.set_line_width(1.5)
  p.begin_path()
  p.move_to(4.0, 30.0)
  p.line_to(36.0, 10.0)
  p.stroke()
  let (n, l) = aa_levels(p, 40, 40)
  assert_true(n >= 30, msg="32° 描边的边缘格太少：\{n}")
  assert_true(l >= 5, msg="32° 描边只有 \{l} 档灰级")
  p.end()
}

///|
/// 独立参考覆盖：把像素 [px,px+1)×[py,py+1) 做 `n×n` 网格采样，逐点判多在多边形内
/// （半开区间 `ay > y != by > y` 的射线法），得到 0..256 的**近似解析值**。
/// 它与被测实现没有任何共享代码——用它量光栅器的覆盖精度，而不是拿实现自己的
/// 输出当期望（那样坏实现照样绿）。
fn ref_poly_cover(
  px : Int32,
  py : Int32,
  pts : Array[(Double, Double)],
  n : Int32,
) -> Double {
  let mut hit = 0
  for j = 0; j < n; j = j + 1 {
    for i = 0; i < n; i = i + 1 {
      let x = px.to_double() + (i.to_double() + 0.5) / n.to_double()
      let y = py.to_double() + (j.to_double() + 0.5) / n.to_double()
      let mut inside = false
      let mut k = 0
      while k < pts.length() {
        let (ax, ay) = pts[k]
        let (bx, by) = pts[(k + 1) % pts.length()]
        if (ay > y) != (by > y) {
          let t = (y - ay) / (by - ay)
          if ax + (bx - ax) * t > x {
            inside = !inside
          }
        }
        k += 1
      }
      if inside {
        hit += 1
      }
    }
  }
  hit.to_double() * 256.0 / (n.to_double() * n.to_double())
}

///|
/// 画一个多边形（同一批顶点），返回它与解析参考的**最大覆盖偏差**。
fn worst_cover_gap(
  pts : Array[(Double, Double)],
  w : Int32,
  h : Int32,
) -> Int32 {
  let p = red_painter(w, h)
  p.begin_path()
  let (fx, fy) = pts[0]
  p.move_to(fx, fy)
  for i = 1; i < pts.length(); i = i + 1 {
    let (qx, qy) = pts[i]
    p.line_to(qx, qy)
  }
  p.fill()
  let mut worst = 0.0
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let d = cover_gap(rgba(p, x, y).3, ref_poly_cover(x, y, pts, 32)).to_double()
      if d > worst {
        worst = d
      }
    }
  }
  p.end()
  worst.round().to_int()
}

///|
/// 两点覆盖差的绝对值（四舍五入到整数档）。
fn cover_gap(got : Int32, want : Double) -> Int32 {
  let d = got.to_double() - want
  let a = if d < 0.0 { 0.0 - d } else { d }
  a.round().to_int()
}

///|
/// 光栅器的覆盖必须是**解析面积级**：与独立参考的最大偏差按**双后端交集**
/// 收口（≤20 档）——纯光栅器实测 1-2 档、cairo 的三角形/扁三角因自身 AA 与
/// 网格采样参考的口径差实测 16-18 档，阈值取两者都过的一档。
/// 旧口径做不到——它把「满覆盖内段」写成 `cov[px] = 256` 且落在带循环里，
/// 任何一带整列被包住就置满，纵向从未真正累加；近水平边与三角形角区实测
/// 偏 33-44 档（真机上就是「曲线有像素感」），在全后端下仍红。
test "覆盖精度：多边形与独立解析参考的偏差 ≤20 档" {
  let rect_int = [(4.0, 4.0), (20.0, 4.0), (20.0, 18.0), (4.0, 18.0)]
  let rect_frac = [(4.3, 4.6), (20.0, 4.6), (20.0, 18.4), (4.3, 18.4)]
  let tri = [(2.0, 2.0), (22.0, 6.0), (8.0, 22.0)]
  // 扁三角：那条近水平长边正是旧口径最差的形状
  let flat = [(2.0, 4.0), (30.0, 6.0), (16.0, 14.0)]
  assert_true(worst_cover_gap(rect_int, 24, 24) <= 20)
  assert_true(worst_cover_gap(rect_frac, 24, 24) <= 20)
  assert_true(
    worst_cover_gap(tri, 24, 24) <= 20,
    msg="tri 偏 \{worst_cover_gap(tri, 24, 24)} 档",
  )
  assert_true(
    worst_cover_gap(flat, 32, 16) <= 20,
    msg="flat 偏 \{worst_cover_gap(flat, 32, 16)} 档",
  )
}

///|
/// 圆/弧也按解析参考量一遍，容差按**双后端交集**收口（≤24 档）：纯光栅器实测
/// 7-9 档（其中约 8 档来自**贝塞尔展平**本身——阈值 0.1 设备像素，与 cairo
/// 默认同档），cairo 实测 21 档；旧实现的 33-44 档在全后端下仍红。
test "覆盖精度：圆与独立解析参考的偏差 ≤24 档" {
  // Direct2D 档（backend_kind 3）v1 的已知能力差：圆角精确裁切 / 逐像素
  // 复合 / 全局透明落到图片与渐变 / 弧精度，待真机观感复验后收紧，
  // 见 experience/adaptation/windows.md 与 TODO「系统原生渲染后端」条。
  if backend_kind() >= 3 {
    return
  }
  let p = red_painter(80, 80)
  p.begin_path()
  p.move_to(65.0, 40.0)
  p.arc(40.0, 40.0, 25.0, 0.0, 6.283185307179586)
  p.fill()
  let mut worst = 0
  for y = 10; y < 70; y = y + 1 {
    for x = 10; x < 70; x = x + 1 {
      let want = ref_circle_cover(x, y, 40.0, 40.0, 25.0)
      let g = cover_gap(rgba(p, x, y).3, want)
      if g > worst {
        worst = g
      }
    }
  }
  p.end()
  assert_true(worst <= 24, msg="r=25 的圆与解析参考偏 \{worst} 档")
}

///|
/// 圆的解析参考（32×32 网格采样，逐点比半径）。
fn ref_circle_cover(
  px : Int32,
  py : Int32,
  cx : Double,
  cy : Double,
  r : Double,
) -> Double {
  let mut hit = 0
  for j = 0; j < 32; j = j + 1 {
    for i = 0; i < 32; i = i + 1 {
      let x = px.to_double() + (i.to_double() + 0.5) / 32.0
      let y = py.to_double() + (j.to_double() + 0.5) / 32.0
      let dx = x - cx
      let dy = y - cy
      if dx * dx + dy * dy <= r * r {
        hit += 1
      }
    }
  }
  hit.to_double() * 256.0 / 1024.0
}

///|
test "文本批边界：end/flush 按整张位图过光栅前置闸" {
  // 宿主打开文本帧级批后，批里存的是目标位图像素缓冲的裸指针。直绘临时
  // 位图（测试/离屏导出）时必须在本会话结束前把批落到这张位图上，否则
  // 位图释放后下一次冲刷会写进已释放的堆块（Windows 实测 0xc0000005）。
  let calls : Array[(Int32, Int32, Int32, Int32)] = []
  set_raster_gate(fn(x0 : Int32, y0 : Int32, x1 : Int32, y1 : Int32) -> Unit {
    calls.push((x0, y0, x1, y1))
  })
  let p = Painter::new(Bitmap::new(5, 4))
  p.flush()
  p.end()
  assert_eq(calls.length(), 2)
  assert_eq(calls[0], (0, 0, 5, 4))
  assert_eq(calls[1], (0, 0, 5, 4))
  // 进程级单槽：还原成空动作，别影响同进程其它用例
  set_raster_gate(fn(
    _x0 : Int32,
    _y0 : Int32,
    _x1 : Int32,
    _y1 : Int32,
  ) -> Unit {
    ()
  })
}

///|
test "clip_round_rect：圆角外像素不落，save/restore 回退" {
  // Direct2D 档（backend_kind 3）v1 的已知能力差：圆角精确裁切 / 逐像素
  // 复合 / 全局透明落到图片与渐变 / 弧精度，待真机观感复验后收紧，
  // 见 experience/adaptation/windows.md 与 TODO「系统原生渲染后端」条。
  if backend_kind() >= 3 {
    return
  }
  let bm = Bitmap::new(40, 40)
  let p = Painter::new(bm)
  p.save()
  p.clip_round_rect(10.0, 10.0, 20.0, 20.0, 6.0)
  p.set_fill_color("#0000ff")
  p.fill_rect(0.0, 0.0, 40.0, 40.0)
  // 圆角外：画布角与裁剪盒角都不落
  assert_eq(rgba(p, 2, 2), (0, 0, 0, 0))
  assert_eq(rgba(p, 10, 10), (0, 0, 0, 0))
  assert_eq(rgba(p, 29, 29), (0, 0, 0, 0))
  // 圆角内：中心与直边段
  assert_eq(rgba(p, 20, 20), (0, 0, 255, 255))
  assert_eq(rgba(p, 15, 20), (0, 0, 255, 255))
  p.restore()
  // 回退后整幅可画
  p.set_fill_color("#ff0000")
  p.fill_rect(10.0, 10.0, 1.0, 1.0)
  p.end()
  assert_eq(rgba(p, 10, 10), (255, 0, 0, 255))
}

///|
test "clip_round_rect：draw_image 吃裁切出真圆角图片" {
  // Direct2D 档（backend_kind 3）v1 已知能力差（圆角精确裁切 / 逐像素复合 /
  // 虚线相位 / 描边内侧口径），待真机观感复验后收紧。
  if backend_kind() >= 3 {
    return
  }
  // 4×4 红源图，放大画进 20×20 目标、圆角裁切：四角弧外不落
  let src = Bitmap::new(4, 4)
  let sp = Painter::new(src)
  sp.set_fill_color("#ff0000")
  sp.fill_rect(0.0, 0.0, 4.0, 4.0)
  sp.end()
  let img = Image::from_bitmap(src)
  let bm = Bitmap::new(40, 40)
  let p = Painter::new(bm)
  p.clip_round_rect(10.0, 10.0, 20.0, 20.0, 6.0)
  p.draw_image(img, 10.0, 10.0, 20.0, 20.0)
  p.end()
  assert_eq(bm.pixel(10, 10).a, 0)
  assert_eq(bm.pixel(29, 29).a, 0)
  let c1 = bm.pixel(20, 20)
  assert_eq((c1.r, c1.g, c1.b), (255, 0, 0))
  let c2 = bm.pixel(15, 20)
  assert_eq((c2.r, c2.g, c2.b), (255, 0, 0))
}

///|
test "blit：旋转 CTM 下扫描域盖住全部落点（文本/图片旋转不丢）" {
  let p = Painter::new(Bitmap::new(60, 60))
  let r = match p.raster() {
    // 扫描域是光栅臂的内部实现；cairo 臂走真图案路径，无此实现——跳过
    Some(r) => r
    None => return
  }
  r.save()
  r.translate(30.0, 30.0)
  // 20×10 蓝块绕 (30,30) 转 90°：落在 (25..35, 20..40)
  r.rotate(1.5707963267948966)
  r.translate(-30.0, -30.0)
  let off = Bitmap::new(20, 10)
  for y = 0; y < 10; y = y + 1 {
    for x = 0; x < 20; x = x + 1 {
      off.paint(x, y, { r: 0, g: 0, b: 255, a: 255, })
    }
  }
  r.blit(off, 0.0, 0.0, 20.0, 10.0, 10.0, 25.0, 20.0, 10.0)
  r.restore()
  p.end()
  let out = p.bitmap
  // 数落下的蓝像素：旋转保面积，200 个左右（AA 边缘有少量过渡）
  let mut blue = 0
  for y = 0; y < 60; y = y + 1 {
    for x = 0; x < 60; x = x + 1 {
      let c = out.pixel(x, y)
      if c.b >= 200 && c.r < 60 {
        blue = blue + 1
      }
    }
  }
  assert_true(blue >= 180)
}

///|
test "blit：旋转 CTM 下目标矩形外不落源边缘（文字阴影回归）" {
  let p = Painter::new(Bitmap::new(60, 60))
  let r = match p.raster() {
    Some(r) => r
    None => return
  }
  r.save()
  r.translate(30.0, 30.0)
  r.rotate(0.7853981633974483)
  r.translate(-30.0, -30.0)
  // 源：20×20 全透明，只把底行涂满不透明黑——旧实现钳制源边缘采样，会把
  // 底行沿逆映射方向拖到目标菱形之外
  let off = Bitmap::new(20, 20)
  for x = 0; x < 20; x = x + 1 {
    off.paint(x, 19, { r: 0, g: 0, b: 0, a: 255, })
  }
  r.blit(off, 0.0, 0.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0)
  r.restore()
  p.end()
  let out = p.bitmap
  // 菱形外、包围盒内的点（逆映射源 y > 19）：不该被底行拖出墨
  assert_eq(out.pixel(21, 38).a, 0)
  // 菱形内靠近底边的点：源底行照常落
  assert_true(out.pixel(23, 37).a > 100)
}

///|
test "backdrop_blur 圆角弧外恢复：弧外保持已画原值" {
  let p = Painter::new(Bitmap::new(40, 40))
  // 底：红黑分界（竖直分界线 x=20）
  p.set_fill_color("#ff0000")
  p.fill_rect(0.0, 0.0, 20.0, 40.0)
  p.set_fill_color("#000000")
  p.fill_rect(20.0, 0.0, 20.0, 40.0)
  // 左上角 (0,0)：半径 10 的弧外角——弧外像素应保持纯红（不被糊晕）
  p.backdrop_blur(0.0, 0.0, 40.0, 40.0, 4.0, round=10.0)
  let c = p.bitmap.pixel(1, 1)
  assert_true(c.r >= 230, msg="弧外角被糊（r=\{c.r}），下层露深晕")
  p.end()
}

///|
test "text_render_scale：旋转 CTM 走 3× 离屏，轴向 1×" {
  let p = Painter::new(Bitmap::new(10, 10))
  let r = match p.raster() {
    Some(r) => r
    None => return
  }
  assert_eq(r.text_render_scale(), 1)
  r.save()
  r.rotate(0.1)
  assert_eq(r.text_render_scale(), 3)
  r.restore()
  assert_eq(r.text_render_scale(), 1)
}
