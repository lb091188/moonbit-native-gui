// 绘制契约：方法名与参数形态照旧 `yue/painter.mbt`，实现 = 双后端——
// Cairo 光栅器（Linux 侧，`scripts/prebuild.mbtx` 编入）与纯 MoonBit 光栅器
// `Raster`（Windows/mac，零第三方依赖）。**运行时探针**选择：`Cairo::over`
// 建不出会话（占位桩返回 0）即落纯路径（运行时探测 +
// 模式匹配，不用编译指令）；两后端的方法面逐条同形（`Raster` 镜像
// `Cairo` 会话），门面代码对二者完全对称。
//
// 四条口径先在这里定死：
// - 矩形类绘制（`fill_rect`/`stroke_rect`/`clip_rect`）在取整后的整数像素上
//   完成（+0.5 后向下取整），共用边不留缝、无抗锯齿灰边；路径绘制走抗锯齿
//   （两后端同口径，见 raster.mbt / cairo_stub.c 的镜像注释）；
// - `stroke_rect` 描边落在矩形**内侧**，与布局层「宽高 = border-box」同源；
// - 填充/描边的颜色与渐变是两份独立状态，绘制时才落到 source
//   （`set_stroke_color` 不会踩掉填充色，与旧 Painter 语义一致）；
// - 会话制：`Painter::new` 占一个后端会话（Cairo 共 16 槽，Raster 无槽限），
//   **用完必须 `end()`**（每帧一个会话的用法）；可变状态放在 `PainterState`
//   的内层 mut 字段上，外层 `Painter` 只对 `backend` 重绑，调用点无需 `mut p`。

///|
/// 渲染后端：cairo（Linux 系统库）或纯 MoonBit 光栅器（Windows/mac）。
pub(all) enum Backend {
  CairoBackend(Cairo)
  PureBackend(Raster)
}

///|
pub(all) struct PainterState {
  mut tx : Double
  mut ty : Double
  /// CTM 的轴向缩放记账：`tx/ty` 存设备平移增量、`sx/sy` 累乘缩放——
  /// `clip_rect` 的裁剪账本据此折成设备像素（高 DPI 画布上与文本批的
  /// 设备口径矩形判交）。恒 1 时数值路径与旧账逐位一致。
  mut sx : Double
  mut sy : Double
  mut clip_x0 : Int32
  mut clip_y0 : Int32
  mut clip_x1 : Int32
  mut clip_y1 : Int32
  mut fill : Color
  mut stroke : Color
  mut fill_grad : Gradient?
  mut stroke_grad : Gradient?
  mut line_width : Double
  /// 全局透明度（0..1，默认 1）：进绘制状态机，铺满填充/描边（含渐变）、文本、
  /// 图片/画布全路径——`Style.opacity` 的落点（design.md §5 P4）。
  mut global_alpha : Double
  /// 虚线图案（on/off 交替，逻辑像素）；空 = 实线。只作用于描边。
  mut dashes : Array[Double]
  /// 虚线相位偏移（逻辑像素），0 = 从图案起点开始。
  mut dash_offset : Double
}

///|
pub(all) struct Painter {
  bitmap : Bitmap
  mut backend : Backend?
  state : PainterState
  stack : Array[PainterState]
}

///|
/// 光栅前置闸（进程级单槽，宿主层经 `set_raster_gate` 接线）：每个写像素的
/// 绘制操作前以当前裁剪矩形调用——文本帧级批据此在「即将被覆盖」时冲掉
/// 待批段，保「后画的盖住先画的」z 序；不相交则继续攒批。库内默认无闸
/// （测试/工具直绘位图不走闸，文本批也不会开启）。
let g_raster_gate : Ref[((Int32, Int32, Int32, Int32) -> Unit)?] = Ref(None)

///|
/// 注册光栅前置闸（幂等覆盖；宿主通常接文本批的 `flush_before_raster`）。
pub fn set_raster_gate(f : (Int32, Int32, Int32, Int32) -> Unit) -> Unit {
  g_raster_gate.val = Some(f)
}

///|
fn Painter::raster_gate(self : Painter) -> Unit {
  match g_raster_gate.val {
    Some(f) =>
      f(
        self.state.clip_x0,
        self.state.clip_y0,
        self.state.clip_x1,
        self.state.clip_y1,
      )
    None => ()
  }
}

///|
/// 取整：+0.5 后向下取整（0.5 与 -0.5 分别进/退到 1 与 -1）。
fn snap(v : Double) -> Int32 {
  (v + 0.5).floor().to_int()
}

// 结构体是引用语义，入栈必须拷贝一份快照，否则 restore 拿回的是同一个对象。

///|
fn snapshot(s : PainterState) -> PainterState {
  {
    tx: s.tx,
    ty: s.ty,
    sx: s.sx,
    sy: s.sy,
    clip_x0: s.clip_x0,
    clip_y0: s.clip_y0,
    clip_x1: s.clip_x1,
    clip_y1: s.clip_y1,
    fill: s.fill,
    stroke: s.stroke,
    fill_grad: s.fill_grad,
    stroke_grad: s.stroke_grad,
    line_width: s.line_width,
    global_alpha: s.global_alpha,
    dashes: s.dashes.copy(),
    dash_offset: s.dash_offset,
  }
}

///|
fn load_state(target : PainterState, from : PainterState) -> Unit {
  target.tx = from.tx
  target.ty = from.ty
  target.sx = from.sx
  target.sy = from.sy
  target.clip_x0 = from.clip_x0
  target.clip_y0 = from.clip_y0
  target.clip_x1 = from.clip_x1
  target.clip_y1 = from.clip_y1
  target.fill = from.fill
  target.stroke = from.stroke
  target.fill_grad = from.fill_grad
  target.stroke_grad = from.stroke_grad
  target.line_width = from.line_width
  target.global_alpha = from.global_alpha
  target.dashes = from.dashes.copy()
  target.dash_offset = from.dash_offset
}

///|
/// 以整块位图为初始裁剪区、黑色为初始前景色建绘制器。后端选择在此探针：
/// 位图非空 → 先试 Cairo 会话，建不出（占位桩/无显示栈）落纯光栅器。
pub fn Painter::new(bitmap : Bitmap) -> Painter {
  let black = color_black
  let backend : Backend? = if bitmap.width < 1 || bitmap.height < 1 {
    None
  } else {
    match Cairo::over(bitmap) {
      Some(c) => Some(CairoBackend(c))
      None =>
        match Raster::over(bitmap) {
          Some(r) => Some(PureBackend(r))
          None => None
        }
    }
  }
  let p = {
    bitmap,
    backend,
    state: {
      tx: 0.0,
      ty: 0.0,
      sx: 1.0,
      sy: 1.0,
      clip_x0: 0,
      clip_y0: 0,
      clip_x1: bitmap.width,
      clip_y1: bitmap.height,
      fill: black,
      stroke: black,
      fill_grad: None,
      stroke_grad: None,
      line_width: 1.0,
      global_alpha: 1.0,
      dashes: [],
      dash_offset: 0.0,
    },
    stack: [],
  }
  // 会话初始线宽同步（Cairo 默认 2.0，与契约默认 1.0 不同源）
  p.set_line_width(1.0)
  p
}

///|
/// 释放后端会话；之后所有绘制静默无效（可安全重复调用）。
pub fn Painter::end(self : Painter) -> Unit {
  self.flush_text_batch()
  match self.backend {
    Some(CairoBackend(c)) => {
      c.end()
      self.backend = None
    }
    Some(PureBackend(r)) => {
      r.end()
      self.backend = None
    }
    None => ()
  }
}

///|
/// 把后端数据刷回缓冲；与其它会话交替绘制同一块位图前调用
/// （如直接对位图调 `text` 的绘制入口）。
pub fn Painter::flush(self : Painter) -> Unit {
  self.flush_text_batch()
  match self.backend {
    Some(CairoBackend(c)) => c.flush()
    _ => ()
  }
}

///|
/// 调用方直接改过位图像素后的重灌：Windows Direct2D 的画布目标是自持缓冲，
/// MoonBit 侧改 `bitmap` 它看不见；cairo / CoreGraphics 直接画在调用方缓冲
/// 上，本调用无操作（纯光栅同理）。
pub fn Painter::reseed(self : Painter) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.reseed()
    _ => ()
  }
}

///|
/// 文本帧级批的落地边界：待批段落存的是目标位图像素缓冲的裸指针，会话
/// 结束/显式 flush 后这张位图就可能释放。用整张位图矩形过一遍光栅前置闸
/// （相交即冲，非 Windows 后端空操作），保证批不留在已释放的缓冲上——
/// 宿主打开批之后，同一进程里再直绘临时位图（测试/离屏导出）时，少了
/// 这一步下一次冲刷会写进已释放的堆块（Windows 实测 0xc0000005）。
fn Painter::flush_text_batch(self : Painter) -> Unit {
  match g_raster_gate.val {
    Some(f) => f(0, 0, self.bitmap.width, self.bitmap.height)
    None => ()
  }
}

///|
/// 把当前填充状态（颜色或渐变）落到后端 source 上。

///|
/// 全局透明度：钳到 0..1，对后续绘制生效（两后端同语义——色 alpha 与渐变
/// stop alpha 在门面折算，图片/画布走像素 alpha 缩放）。
pub fn Painter::set_global_alpha(self : Painter, a : Double) -> Unit {
  self.state.global_alpha = if a < 0.0 {
    0.0
  } else if a > 1.0 {
    1.0
  } else {
    a
  }
}

///|
pub fn Painter::global_alpha(self : Painter) -> Double {
  self.state.global_alpha
}

///|
/// 文本等跨模块绘制方共用的一条通道：把颜色的 alpha 乘上会话的全局透明度。
pub fn Painter::paint_color(self : Painter, hex : String) -> String {
  match Color::parse(hex) {
    Some(c) => color_to_hex(scale_color(c, self.state.global_alpha))
    None => hex
  }
}

///|
fn hex2(v : Int32) -> String {
  let digits : Array[Char] = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f',
  ]
  let x = if v < 0 { 0 } else if v > 255 { 255 } else { v }
  String::from_array([digits[x / 16], digits[x % 16]])
}

///|
fn color_to_hex(c : Color) -> String {
  let body = "#" + hex2(c.r) + hex2(c.g) + hex2(c.b)
  if c.a >= 255 {
    body
  } else {
    body + hex2(c.a)
  }
}

///|
pub fn Painter::round_rect_path(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  r : Double,
) -> Unit {
  self.begin_path()
  self.trace_round_rect(x, y, w, h, r)
}

///|
/// 圆角矩形填充（路径 + 当前填充色；全局透明度照常生效）。
pub fn Painter::fill_round_rect(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  r : Double,
) -> Unit {
  self.raster_gate()
  match self.backend {
    Some(CairoBackend(_c)) => {
      self.begin_path()
      self.trace_round_rect(x, y, w, h, r)
      self.fill()
    }
    Some(PureBackend(raster)) => {
      self.apply_fill()
      // 解析填充快路径（路径扫描实测单张 400×120 要 20ms）；不适用（斜矩阵/
      // 非等比缩放）退通用路径（fill 内再 apply_fill 同源同算子，无副作用）
      if !raster.fill_round_rect(x, y, w, h, r) {
        self.begin_path()
        self.trace_round_rect(x, y, w, h, r)
        self.fill()
      }
    }
    None => ()
  }
}

///|
/// 圆角矩形描边（线宽取当前 `line_width`；与 `fill_round_rect` 对称）。
pub fn Painter::stroke_round_rect(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  r : Double,
) -> Unit {
  self.raster_gate()
  match self.backend {
    Some(CairoBackend(_c)) => {
      self.begin_path()
      self.trace_round_rect(x, y, w, h, r)
      self.stroke()
    }
    Some(PureBackend(raster)) => {
      self.apply_stroke()
      // 解析描边快路径（环带按行/列重叠 + 角部 SDF）；不适用退通用路径
      if !raster.stroke_round_rect(x, y, w, h, r) {
        self.begin_path()
        self.trace_round_rect(x, y, w, h, r)
        self.stroke()
      }
    }
    None => ()
  }
}

///|
fn Painter::trace_round_rect(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  r : Double,
) -> Unit {
  if w <= 0.0 || h <= 0.0 {
    return ()
  }
  let rr = clamp_radius(r, w, h)
  let q = 1.5707963267948966
  if rr <= 0.0 {
    self.move_to(x, y)
    self.line_to(x + w, y)
    self.line_to(x + w, y + h)
    self.line_to(x, y + h)
    self.close_path()
    return ()
  }
  self.move_to(x + rr, y)
  self.line_to(x + w - rr, y)
  self.arc(x + w - rr, y + rr, rr, 3.0 * q, 4.0 * q)
  self.line_to(x + w, y + h - rr)
  self.arc(x + w - rr, y + h - rr, rr, 0.0, q)
  self.line_to(x + rr, y + h)
  self.arc(x + rr, y + h - rr, rr, q, 2.0 * q)
  self.line_to(x, y + rr)
  self.arc(x + rr, y + rr, rr, 2.0 * q, 3.0 * q)
  self.close_path()
}

///|
/// 四半径归一（CSS over-constraint 口径）：负值取 0；相邻角之和超出边长时
/// 全体等比缩小（f = min(边长/相邻和)），保证路径闭合不交叉。
fn clamp_radius4(
  tl : Double,
  tr : Double,
  br : Double,
  bl : Double,
  w : Double,
  h : Double,
) -> (Double, Double, Double, Double) {
  let z = fn(v : Double) -> Double { if v < 0.0 { 0.0 } else { v } }
  let a = z(tl)
  let b = z(tr)
  let c = z(br)
  let d = z(bl)
  let mut f = 1.0
  let consider = fn(sum : Double, len : Double) -> Unit {
    if sum > 0.0 && len > 0.0 {
      let k = len / sum
      if k < f {
        f = k
      }
    }
  }
  consider(a + b, w)
  consider(c + d, w)
  consider(a + d, h)
  consider(b + c, h)
  (a * f, b * f, c * f, d * f)
}

///|
/// 四半径圆角矩形路径（左上/右上/右下/左下，顺时针）；几何与单半径版同族。
fn Painter::trace_round_rect4(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  tl : Double,
  tr : Double,
  br : Double,
  bl : Double,
) -> Unit {
  if w <= 0.0 || h <= 0.0 {
    return ()
  }
  let (rtl, rtr, rbr, rbl) = clamp_radius4(tl, tr, br, bl, w, h)
  let q = 1.5707963267948966
  self.move_to(x + rtl, y)
  self.line_to(x + w - rtr, y)
  if rtr > 0.0 {
    self.arc(x + w - rtr, y + rtr, rtr, 3.0 * q, 4.0 * q)
  } else {
    self.line_to(x + w, y)
  }
  self.line_to(x + w, y + h - rbr)
  if rbr > 0.0 {
    self.arc(x + w - rbr, y + h - rbr, rbr, 0.0, q)
  } else {
    self.line_to(x + w, y + h)
  }
  self.line_to(x + rbl, y + h)
  if rbl > 0.0 {
    self.arc(x + rbl, y + h - rbl, rbl, q, 2.0 * q)
  } else {
    self.line_to(x, y + h)
  }
  self.line_to(x, y + rtl)
  if rtl > 0.0 {
    self.arc(x + rtl, y + rtl, rtl, 2.0 * q, 3.0 * q)
  } else {
    self.line_to(x, y)
  }
  self.close_path()
}

///|
/// 四半径全等判断（纯语法：参数逐个相等即可，无需几何）。
fn radius4_equal(tl : Double, tr : Double, br : Double, bl : Double) -> Bool {
  tl == tr && tr == br && br == bl
}

///|
/// 四半径圆角矩形填充。解析快路只支持等半径——四值全等走单半径快路
/// （`fill_round_rect` 内部的 raster 解析填充），不等半径退通用路径
/// （漏这条 guard 不等半径会被等半径快路画错）。
pub fn Painter::fill_round_rect4(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  tl : Double,
  tr : Double,
  br : Double,
  bl : Double,
) -> Unit {
  if radius4_equal(tl, tr, br, bl) {
    self.fill_round_rect(x, y, w, h, tl)
    return
  }
  self.raster_gate()
  match self.backend {
    Some(CairoBackend(_c)) => {
      self.begin_path()
      self.trace_round_rect4(x, y, w, h, tl, tr, br, bl)
      self.fill()
    }
    Some(PureBackend(_raster)) => {
      // 不等半径无解析快路，直接路径填充（fill 内 apply_fill 同源同算子）
      self.begin_path()
      self.trace_round_rect4(x, y, w, h, tl, tr, br, bl)
      self.fill()
    }
    None => ()
  }
}

///|
/// 四半径圆角矩形路径开启（供描边调用方 stroke()）。
pub fn Painter::round_rect4_path(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  tl : Double,
  tr : Double,
  br : Double,
  bl : Double,
) -> Unit {
  self.begin_path()
  self.trace_round_rect4(x, y, w, h, tl, tr, br, bl)
}

///|
fn clamp_radius(r : Double, w : Double, h : Double) -> Double {
  if r < 0.0 {
    0.0
  } else if r > w / 2.0 {
    w / 2.0
  } else if r > h / 2.0 {
    h / 2.0
  } else {
    r
  }
}

///|
fn scale_color(c : Color, g : Double) -> Color {
  if g >= 1.0 {
    c
  } else {
    { r: c.r, g: c.g, b: c.b, a: (c.a.to_double() * g).round().to_int(), }
  }
}

///|
fn scale_grad(g : Gradient, f : Double) -> Gradient {
  if f >= 1.0 {
    g
  } else {
    let stops : Array[(Double, Color)] = []
    for pr in g.stops {
      let _ = stops.push((pr.0, scale_color(pr.1, f)))
    }
    { kind: g.kind, stops, }
  }
}

///|
/// 位图整层降透明：逐像素把 alpha 乘系数（走 `Bitmap::pixel`/`paint` 的解码与
/// 预乘通道，两后端通用；只在 global_alpha < 1 时发生，代价换正确性）。
fn dim_bitmap(bm : Bitmap, f : Double) -> Bitmap {
  let out = Bitmap::new(bm.width, bm.height)
  let mut y = 0
  while y < bm.height {
    let mut x = 0
    while x < bm.width {
      let c = bm.pixel(x, y)
      out.paint(x, y, {
        r: c.r,
        g: c.g,
        b: c.b,
        a: (c.a.to_double() * f).round().to_int(),
      })
      x += 1
    }
    y += 1
  }
  out
}

///|
fn Painter::apply_fill(self : Painter) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) =>
      match self.state.fill_grad {
        Some(g) => c.set_fill_gradient(scale_grad(g, self.state.global_alpha))
        None =>
          c.source_rgba(scale_color(self.state.fill, self.state.global_alpha))
      }
    Some(PureBackend(r)) =>
      match self.state.fill_grad {
        Some(g) => r.set_gradient(scale_grad(g, self.state.global_alpha))
        None =>
          r.source_rgba(scale_color(self.state.fill, self.state.global_alpha))
      }
    None => ()
  }
}

///|
fn Painter::apply_stroke(self : Painter) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) =>
      match self.state.stroke_grad {
        Some(g) => c.set_stroke_gradient(scale_grad(g, self.state.global_alpha))
        None =>
          c.source_rgba(scale_color(self.state.stroke, self.state.global_alpha))
      }
    Some(PureBackend(r)) =>
      match self.state.stroke_grad {
        Some(g) => r.set_gradient(scale_grad(g, self.state.global_alpha))
        None =>
          r.source_rgba(scale_color(self.state.stroke, self.state.global_alpha))
      }
    None => ()
  }
}

///|
pub fn Painter::save(self : Painter) -> Unit {
  self.stack.push(snapshot(self.state))
  match self.backend {
    Some(CairoBackend(c)) => c.save()
    Some(PureBackend(r)) => r.save()
    None => ()
  }
}

///|
/// 无保存状态时不做任何事（与 Cairo 的 warn-restore 一致，不报错）。
pub fn Painter::restore(self : Painter) -> Unit {
  match self.stack.pop() {
    Some(s) => {
      load_state(self.state, s)
      match self.backend {
        Some(CairoBackend(c)) => c.restore()
        Some(PureBackend(r)) => r.restore()
        None => ()
      }
    }
    None => ()
  }
}

///|
pub fn Painter::translate(self : Painter, dx : Double, dy : Double) -> Unit {
  let s = self.state
  // 设备平移增量 = 位移 × 当前轴向缩放（缩放先于平移的复合序）
  s.tx = s.tx + dx * s.sx
  s.ty = s.ty + dy * s.sy
  match self.backend {
    Some(CairoBackend(c)) => c.translate(dx, dy)
    Some(PureBackend(r)) => r.translate(dx, dy)
    None => ()
  }
}

///|
pub fn Painter::scale(self : Painter, sx : Double, sy : Double) -> Unit {
  let s = self.state
  s.sx = s.sx * sx
  s.sy = s.sy * sy
  match self.backend {
    Some(CairoBackend(c)) => c.scale(sx, sy)
    Some(PureBackend(r)) => r.scale(sx, sy)
    None => ()
  }
}

///|
pub fn Painter::rotate(self : Painter, angle : Double) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.rotate(angle)
    Some(PureBackend(r)) => r.rotate(angle)
    None => ()
  }
}

///|
/// 与当前裁剪区求交（裁剪只能收紧，`restore` 才回退）。
pub fn Painter::clip_rect(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  let s = self.state
  // 账本统一设备像素：用户坐标过轴向缩放记账折算（与初始裁剪、文本批闸
  // 同口径），平移增量已是设备值直接相加
  let x0 = snap(x * s.sx + s.tx)
  let y0 = snap(y * s.sy + s.ty)
  let x1 = snap((x + w) * s.sx + s.tx)
  let y1 = snap((y + h) * s.sy + s.ty)
  if x1 > x0 && y1 > y0 {
    if x0 > s.clip_x0 {
      s.clip_x0 = x0
    }
    if y0 > s.clip_y0 {
      s.clip_y0 = y0
    }
    if x1 < s.clip_x1 {
      s.clip_x1 = x1
    }
    if y1 < s.clip_y1 {
      s.clip_y1 = y1
    }
    match self.backend {
      Some(CairoBackend(c)) => c.clip_rect(x, y, w, h)
      Some(PureBackend(r)) => r.clip_rect(x, y, w, h)
      None => ()
    }
  }
}

///|
/// 圆角矩形裁剪：本控件与子内容超界的像素不落（真圆角图片/圆角容器的底层
/// 通道）。与 clip_rect 一样只能收紧、`restore` 回退；重复调用替换上一道
/// 圆角。cairo 臂走真路径裁剪，光栅臂走解析覆盖。
pub fn Painter::clip_round_rect(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  radius : Double,
) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => {
      self.begin_path()
      self.trace_round_rect(x, y, w, h, radius)
      c.clip_path()
    }
    Some(PureBackend(r)) => r.clip_round_rect(x, y, w, h, radius)
    None => ()
  }
}

///|
/// 背景模糊（毛玻璃）：把**已画内容**的本控件区域就地糊掉再画自己——
/// 两后端共享同一张位图（cairo 表面建在其数据上），过 Bitmap::box_blur_region
/// 同效。坐标与 clip_rect 同口径（平移 + 取整），并与当前裁剪区求交；半径
/// <1 为无操作。`round` 是毛玻璃圆角：盒式糊本作用于方矩形，弧外的下层像素
/// 会被糊出深晕（真机观感「圆角外圈深色」）——糊前快照四角块，糊后按圆角
/// SDF 覆盖把弧外像素混回原值，弧内照常糊。大半径/全窗级归 GPU 档。
pub fn Painter::backdrop_blur(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  radius : Double,
  round~ : Double = 0.0,
) -> Unit {
  if radius < 1.0 {
    return
  }
  self.flush()
  let s = self.state
  // 设备像素折算与 clip_rect 同口径（轴向缩放记账 + 设备平移增量）
  let x0 = snap(x * s.sx + s.tx)
  let y0 = snap(y * s.sy + s.ty)
  let x1 = snap((x + w) * s.sx + s.tx)
  let y1 = snap((y + h) * s.sy + s.ty)
  // 与当前裁剪区求交：不越自身（或祖先）的裁剪界
  let bx0 = if x0 > s.clip_x0 { x0 } else { s.clip_x0 }
  let by0 = if y0 > s.clip_y0 { y0 } else { s.clip_y0 }
  let bx1 = if x1 < s.clip_x1 { x1 } else { s.clip_x1 }
  let by1 = if y1 < s.clip_y1 { y1 } else { s.clip_y1 }
  if bx1 <= bx0 || by1 <= by0 {
    return
  }
  // 圆角弧外恢复：盒式糊作用于方矩形，弧外的下层像素会被糊出深晕。糊前把
  // 四角块拷出，糊后按圆角 SDF 覆盖把弧外（cov<256）像素混回原值；角块取
  // **玻璃矩形真角**（clip 挖掉一角时该角不糊、无需恢复），逐像素限糊区。
  let corners : FixedArray[Int32] = if round > 0.0 {
    let r = round.min(w * 0.5).min(h * 0.5)
    let ri = r.ceil().to_int()
    let bm = self.bitmap
    if ri < 1 {
      FixedArray::make(0, 0)
    } else {
      let buf : FixedArray[Int32] = FixedArray::make(4 * ri * ri * 4, 0)
      let bases = [(x0, y0), (x1 - ri, y0), (x0, y1 - ri), (x1 - ri, y1 - ri)]
      for ci = 0; ci < 4; ci = ci + 1 {
        let (cx0, cy0) = bases[ci]
        let base = ci * ri * ri * 4
        let mut n = 0
        for py = 0; py < ri; py = py + 1 {
          for px = 0; px < ri; px = px + 1 {
            let sx = cx0 + px
            let sy = cy0 + py
            let in_blur = sx >= bx0 && sx < bx1 && sy >= by0 && sy < by1
            if in_blur && sx >= 0 && sy >= 0 && sx < bm.width && sy < bm.height {
              let si = (sy * bm.width + sx) * 4
              buf[base + n] = bm.data[si].to_int()
              buf[base + n + 1] = bm.data[si + 1].to_int()
              buf[base + n + 2] = bm.data[si + 2].to_int()
              buf[base + n + 3] = bm.data[si + 3].to_int()
            }
            n = n + 4
          }
        }
      }
      buf
    }
  } else {
    FixedArray::make(0, 0)
  }
  self.bitmap.box_blur_region(
    bx0,
    by0,
    bx1 - bx0,
    by1 - by0,
    radius.floor().to_int(),
  )
  if corners.length() > 0 {
    let r = round.min(w * 0.5).min(h * 0.5)
    let ri = r.ceil().to_int()
    let bm = self.bitmap
    let cx = (x0 + x1).to_double() * 0.5
    let cy = (y0 + y1).to_double() * 0.5
    let hx = (x1 - x0).to_double() * 0.5 - r
    let hy = (y1 - y0).to_double() * 0.5 - r
    let bases = [(x0, y0), (x1 - ri, y0), (x0, y1 - ri), (x1 - ri, y1 - ri)]
    for ci = 0; ci < 4; ci = ci + 1 {
      let (cx0, cy0) = bases[ci]
      let base = ci * ri * ri * 4
      let mut n = 0
      for py = 0; py < ri; py = py + 1 {
        for px = 0; px < ri; px = px + 1 {
          let sx = cx0 + px
          let sy = cy0 + py
          let in_blur = sx >= bx0 && sx < bx1 && sy >= by0 && sy < by1
          if in_blur && sx >= 0 && sy >= 0 && sx < bm.width && sy < bm.height {
            let cov = rr_cov_at(
              cx,
              cy,
              hx,
              hy,
              r,
              sx.to_double() + 0.5,
              sy.to_double() + 0.5,
            )
            if cov < 256 {
              let si = (sy * bm.width + sx) * 4
              let inv = 256 - cov
              for ch2 = 0; ch2 < 4; ch2 = ch2 + 1 {
                let blurred = bm.data[si + ch2].to_int()
                let orig = corners[base + n + ch2]
                bm.data[si + ch2] = ((blurred * cov + orig * inv) / 256).to_byte()
              }
            }
          }
          n = n + 4
        }
      }
    }
  }
  // 位图已被就地糊过：把结果灌回会话目标（Windows D2D 目标是缓冲的），
  // 否则后续绘制仍以旧内容为底、收笔回写还会把糊掉的结果覆盖掉。
  self.reseed()
}

///|
/// hex 非法时保持原色。
pub fn Painter::set_fill_color(self : Painter, hex : String) -> Unit {
  match Color::parse(hex) {
    Some(c) => {
      self.state.fill = c
      self.state.fill_grad = None
    }
    None => ()
  }
}

///|
pub fn Painter::set_stroke_color(self : Painter, hex : String) -> Unit {
  match Color::parse(hex) {
    Some(c) => {
      self.state.stroke = c
      self.state.stroke_grad = None
    }
    None => ()
  }
}

///|
/// 渐变填充；无 stop 的渐变忽略（保持原状态）。
pub fn Painter::set_fill_gradient(self : Painter, g : Gradient) -> Unit {
  if g.stops.length() > 0 {
    self.state.fill_grad = Some(gradient_snapshot(g))
  }
}

///|
pub fn Painter::set_stroke_gradient(self : Painter, g : Gradient) -> Unit {
  if g.stops.length() > 0 {
    self.state.stroke_grad = Some(gradient_snapshot(g))
  }
}

///|
/// 线宽为负按 0 处理。
pub fn Painter::set_line_width(self : Painter, width : Double) -> Unit {
  let lw = if width < 0.0 { 0.0 } else { width }
  self.state.line_width = lw
  match self.backend {
    Some(CairoBackend(c)) => c.set_line_width(lw)
    Some(PureBackend(r)) => r.set_line_width(lw)
    None => ()
  }
}

///|
/// W35：端点形状。Cairo 档直连后端；纯软栅档暂存 state 不动效果（描边实现
/// 未接端点扩展；这桩口留在那儿等光栅线端补齐时接上）。
pub(all) enum LineCap {
  Butt
  Round
  Square
}

///|
pub(all) enum LineJoin {
  Miter
  Round
  Bevel
}

///|
fn line_cap_to_int(c : LineCap) -> Int32 {
  match c {
    Butt => 0
    Round => 1
    Square => 2
  }
}

///|
fn line_join_to_int(j : LineJoin) -> Int32 {
  match j {
    Miter => 0
    Round => 1
    Bevel => 2
  }
}

///|
pub fn Painter::set_line_cap(self : Painter, cap : LineCap) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.set_line_cap(line_cap_to_int(cap))
    Some(PureBackend(r)) => r.set_line_cap(line_cap_to_int(cap))
    None => ()
  }
}

///|
pub fn Painter::set_line_join(self : Painter, join : LineJoin) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.set_line_join(line_join_to_int(join))
    Some(PureBackend(_)) => ()
    None => ()
  }
}

///|
/// 虚线图案：`pattern` 按 on/off 交替读（`[4, 2]` = 实 4 空 2，单位逻辑像素），
/// 空数组或全 0 = 恢复实线；负值按 0 处理。`offset` 是相位偏移（图案起点前移的
/// 距离），**每个子路径都从头起算**（与 cairo 的 dash 状态机同口径）。
///
/// 只作用于描边（`stroke`/`stroke_rect` 的路径档）。两后端的段划分按累计弧长做，
/// 闭合子路径不绕回补相位——首尾接缝处留一道缝，这是「每子路径重置」的直接结果。
pub fn Painter::set_dashes(
  self : Painter,
  pattern : Array[Double],
  offset~ : Double = 0.0,
) -> Unit {
  let clean : Array[Double] = []
  let mut total = 0.0
  for v in pattern {
    let d = if v < 0.0 { 0.0 } else { v }
    clean.push(d)
    total = total + d
  }
  // 全 0（或空）等于实线：两后端都按清空处理，免得 cairo 报 invalid dash
  let solid = total <= 0.0
  self.state.dashes = if solid { [] } else { clean }
  self.state.dash_offset = offset
  match self.backend {
    Some(CairoBackend(c)) =>
      c.set_dashes(if solid { [] } else { clean }, offset)
    Some(PureBackend(r)) => r.set_dashes(if solid { [] } else { clean }, offset)
    None => ()
  }
}

///|
/// W35：把已构造好的 `Path` 灌进当前画笔——Path 记录 move_to/line_to/曲线/
/// 圆弧的段序列，回放成 backend 的 begin_path/move_to/line_to/… 序列。
pub fn Painter::draw_path(self : Painter, path : Path) -> Unit {
  self.begin_path()
  for seg in path.segs {
    match seg {
      SegMove(x, y) => self.move_to(x, y)
      SegLine(x, y) => self.line_to(x, y)
      SegBezier(x1, y1, x2, y2, x3, y3) =>
        self.bezier_curve_to(x1, y1, x2, y2, x3, y3)
      SegClose => self.close_path()
    }
  }
}

///|
/// 混合模式（对后续绘制生效；两后端同支持）。
pub fn Painter::set_blend_mode(self : Painter, mode : BlendMode) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.set_blend_mode(mode)
    Some(PureBackend(r)) => r.set_blend_mode(mode)
    None => ()
  }
}

///|
pub fn Painter::fill_rect(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  self.raster_gate()
  match self.backend {
    Some(CairoBackend(c)) => {
      self.apply_fill()
      c.fill_rect(x, y, w, h)
    }
    Some(PureBackend(r)) => {
      self.apply_fill()
      r.fill_rect(x, y, w, h)
    }
    None => ()
  }
}

///|
/// 内侧描边：四条约 `line_width` 宽的带；矩形任一边长不足两倍线宽时整块填满
/// （两后端同口径，见各自实现的镜像注释）。
pub fn Painter::stroke_rect(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  self.raster_gate()
  // 虚线档（dashed/dotted 边框）两后端一律退通用路径：两家的 stroke_rect 都是
  // 「四带填充」的内侧复现，不吃虚线也不落端帽；内侧语义按「居中矩形内缩
  // 半线宽」换算后交给 stroke()（虚线切段与圆头端帽都在那里统一）
  if self.state.dashes.length() > 0 {
    let lw = self.state.line_width
    self.begin_path()
    self.move_to(x + lw / 2.0, y + lw / 2.0)
    self.line_to(x + w - lw / 2.0, y + lw / 2.0)
    self.line_to(x + w - lw / 2.0, y + h - lw / 2.0)
    self.line_to(x + lw / 2.0, y + h - lw / 2.0)
    self.close_path()
    self.stroke()
    return
  }
  match self.backend {
    Some(CairoBackend(c)) => {
      self.apply_stroke()
      c.stroke_rect(x, y, w, h)
    }
    Some(PureBackend(r)) => {
      self.apply_stroke()
      r.stroke_rect(x, y, w, h)
    }
    None => ()
  }
}

///|
/// 当前裁剪区（调试与快照定位用；`scale`/`rotate` 后为近似值）。
pub fn Painter::clip_bounds(self : Painter) -> (Int32, Int32, Int32, Int32) {
  let s = self.state
  (s.clip_x0, s.clip_y0, s.clip_x1, s.clip_y1)
}

///|
/// 当前 save 栈深度（诊断）：帧末非零说明某控件 save/restore 不配对，平移
/// 与裁剪会泄漏给后续兄弟（真机「悬停局部重绘后内容整体偏移/被裁」的
/// 头号嫌疑）。
pub fn Painter::stack_depth(self : Painter) -> Int {
  self.stack.length()
}

///|
/// 内容矩形是否画进当前裁剪框（设备空间）——轴对齐近似。给**不做视口剔除**的
/// 系统后端（cairo / CoreGraphics / Direct2D，`Painter::raster()` 为 None）
/// 做绘制记账：只按遍历记账会把「访问过」当「画到」。圆角裁剪只会更小，
/// 超集判交不会把可见误判成不可见。
pub fn Painter::rect_in_clip(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Bool {
  let s = self.state
  let ax = x * s.sx + s.tx
  let ay = y * s.sy + s.ty
  let bx = (x + w) * s.sx + s.tx
  let by = (y + h) * s.sy + s.ty
  let x0 = ax.min(bx)
  let y0 = ay.min(by)
  let x1 = ax.max(bx)
  let y1 = ay.max(by)
  !(x1 <= s.clip_x0.to_double() ||
    x0 >= s.clip_x1.to_double() ||
    y1 <= s.clip_y0.to_double() ||
    y0 >= s.clip_y1.to_double())
}

///|
pub fn Painter::begin_path(self : Painter) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.begin_path()
    Some(PureBackend(r)) => r.begin_path()
    None => ()
  }
}

///|
pub fn Painter::close_path(self : Painter) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.close_path()
    Some(PureBackend(r)) => r.close_path()
    None => ()
  }
}

///|
pub fn Painter::move_to(self : Painter, x : Double, y : Double) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.move_to(x, y)
    Some(PureBackend(r)) => r.move_to(x, y)
    None => ()
  }
}

///|
pub fn Painter::line_to(self : Painter, x : Double, y : Double) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.line_to(x, y)
    Some(PureBackend(r)) => r.line_to(x, y)
    None => ()
  }
}

///|
pub fn Painter::bezier_curve_to(
  self : Painter,
  cp1x : Double,
  cp1y : Double,
  cp2x : Double,
  cp2y : Double,
  x : Double,
  y : Double,
) -> Unit {
  match self.backend {
    Some(CairoBackend(c)) => c.bezier_curve_to(cp1x, cp1y, cp2x, cp2y, x, y)
    Some(PureBackend(r)) => r.bezier_curve_to(cp1x, cp1y, cp2x, cp2y, x, y)
    None => ()
  }
}

///|
/// 圆弧（画布语义：0 指向右，正值向下即顺时针）。`ccw` 参数照旧契约保留但
/// 两层后端都不可用（cairo_arc 对 ea < sa 会规范化成顺时针长弧，纯光栅器
/// 复刻同一规范化）：逆时针需求用折线近似或交换起止角（仅描边时）表达，
/// 见图表圆环与图标弧。
pub fn Painter::arc(
  self : Painter,
  x : Double,
  y : Double,
  radius : Double,
  start_angle : Double,
  end_angle : Double,
  ccw~ : Bool = false,
) -> Unit {
  let _ = ccw
  match self.backend {
    Some(CairoBackend(c)) => c.arc(x, y, radius, start_angle, end_angle)
    Some(PureBackend(r)) => r.arc(x, y, radius, start_angle, end_angle)
    None => ()
  }
}

///|
/// 绘制离屏画布（拉伸到目标矩形）。
pub fn Painter::draw_canvas(
  self : Painter,
  canvas : Canvas,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  self.raster_gate()
  let ga = self.state.global_alpha
  let bm = if ga < 1.0 { dim_bitmap(canvas.bitmap, ga) } else { canvas.bitmap }
  match self.backend {
    Some(CairoBackend(c)) =>
      c.blit(
        bm,
        0.0,
        0.0,
        bm.width.to_double(),
        bm.height.to_double(),
        x,
        y,
        w,
        h,
      )
    Some(PureBackend(r)) =>
      r.blit(
        bm,
        0.0,
        0.0,
        bm.width.to_double(),
        bm.height.to_double(),
        x,
        y,
        w,
        h,
      )
    None => ()
  }
}

///|
/// 画布源矩形 → 目标矩形。
pub fn Painter::draw_canvas_from_rect(
  self : Painter,
  canvas : Canvas,
  sx : Double,
  sy : Double,
  sw : Double,
  sh : Double,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
) -> Unit {
  self.raster_gate()
  let ga = self.state.global_alpha
  let bm = if ga < 1.0 { dim_bitmap(canvas.bitmap, ga) } else { canvas.bitmap }
  match self.backend {
    Some(CairoBackend(c)) => c.blit(bm, sx, sy, sw, sh, dx, dy, dw, dh)
    Some(PureBackend(r)) => r.blit(bm, sx, sy, sw, sh, dx, dy, dw, dh)
    None => ()
  }
}

///|
/// 绘制图片（拉伸到目标矩形）；空图忽略。
pub fn Painter::draw_image(
  self : Painter,
  image : Image,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  self.raster_gate()
  if image.is_empty() {
    return ()
  }
  self.draw_canvas({ bitmap: image.pixels, }, x, y, w, h)
}

///|
/// 读回一个像素：坐标与 `fill_rect` 同一套（当前变换下的本地空间），先 flush
/// 把 Cairo 的待输出落进缓冲。落在缓冲外返回 None（不当全透明处理，调用方要
/// 据此放弃这次读回）。
pub fn Painter::pixel_at(self : Painter, x : Double, y : Double) -> Color? {
  self.flush()
  let px = (self.state.tx + x).floor().to_int()
  let py = (self.state.ty + y).floor().to_int()
  let bm = self.bitmap
  if bm.inside(px, py) {
    Some(bm.pixel(px, py))
  } else {
    None
  }
}

///|
/// 图片源矩形 → 目标矩形；空图忽略。
pub fn Painter::draw_image_from_rect(
  self : Painter,
  image : Image,
  sx : Double,
  sy : Double,
  sw : Double,
  sh : Double,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
) -> Unit {
  self.raster_gate()
  if image.is_empty() {
    return ()
  }
  self.draw_canvas_from_rect(
    { bitmap: image.pixels, },
    sx,
    sy,
    sw,
    sh,
    dx,
    dy,
    dw,
    dh,
  )
}

///|
pub fn Painter::fill(self : Painter) -> Unit {
  self.raster_gate()
  match self.backend {
    Some(CairoBackend(c)) => {
      self.apply_fill()
      c.fill()
    }
    Some(PureBackend(r)) => {
      self.apply_fill()
      r.fill()
    }
    None => ()
  }
}

///|
pub fn Painter::stroke(self : Painter) -> Unit {
  self.raster_gate()
  match self.backend {
    Some(CairoBackend(c)) => {
      self.apply_stroke()
      c.stroke()
    }
    Some(PureBackend(r)) => {
      self.apply_stroke()
      r.stroke()
    }
    None => ()
  }
}

///|
/// 当前 Cairo 会话号。文本层拿它在**本上下文**上画字，平移与裁剪才会生效
/// （自己拿 bitmap 画是另一条路径，会无视控件原点）。纯光栅器后端返回 None
/// ——文本层据此走「直接往 Bitmap 画」路径（W5 的 DirectWrite 形态）。
pub fn Painter::cairo_id(self : Painter) -> Int64? {
  match self.backend {
    Some(CairoBackend(c)) => Some(c.id)
    _ => None
  }
}

///|
/// 纯光栅器后端的会话（文本层 W5 在 Windows 直接取 Bitmap 画）；
/// cairo 后端返回 None。
pub fn Painter::raster(self : Painter) -> Raster? {
  match self.backend {
    Some(PureBackend(r)) => Some(r)
    _ => None
  }
}
