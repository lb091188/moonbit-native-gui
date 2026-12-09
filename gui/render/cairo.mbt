// Cairo 光栅器（本栈的完整绘制路径）——方法名与参数形态与 Painter 契约一致，
// 但绘制目标是**调用方拥有的 Bitmap**（会话期间 #borrow 住，见 cairo_stub.c）：
//   let c = Cairo::over(bm)   // 建会话
//   c.fill_rect(..) / c.begin_path(); c.move_to(..); .. c.fill()
//   c.end()                   // 释放会话（Bitmap 内存始终归 MoonBit）
//
// 与纯 MoonBit 矩形绘制器（Painter）的关系：Painter 是零依赖的矩形级子集，
// Cairo 是抗锯齿路径级的实现，两者的 fill_rect 语义对齐（有无抗锯齿的差别
// 在像素级断言里体现）。`stroke_rect` 仍是**内侧**描边口径（与 border-box
// 同源），Cairo 原语居中，故这里用「4 条边带」复现内侧语义，不是直接
// cairo_rectangle + stroke。

///|
#borrow(data)
extern "c" fn cr_begin(
  data : FixedArray[Byte],
  width : Int32,
  height : Int32,
) -> Int64 = "cr_begin"

///|
extern "c" fn cr_end(id : Int64) -> Unit = "cr_end"

///|
extern "c" fn cr_begin_path(id : Int64) -> Unit = "cr_begin_path"

///|
extern "c" fn cr_close_path(id : Int64) -> Unit = "cr_close_path"

///|
extern "c" fn cr_move_to(id : Int64, x : Double, y : Double) -> Unit = "cr_move_to"

///|
extern "c" fn cr_line_to(id : Int64, x : Double, y : Double) -> Unit = "cr_line_to"

///|
extern "c" fn cr_bezier_to(
  id : Int64,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  x3 : Double,
  y3 : Double,
) -> Unit = "cr_bezier_to"

///|
extern "c" fn cr_arc(
  id : Int64,
  cx : Double,
  cy : Double,
  r : Double,
  a0 : Double,
  a1 : Double,
) -> Unit = "cr_arc"

///|
extern "c" fn cr_fill(id : Int64) -> Unit = "cr_fill"

///|
extern "c" fn cr_stroke(id : Int64) -> Unit = "cr_stroke"

///|
extern "c" fn cr_fill_rect(
  id : Int64,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit = "cr_fill_rect"

///|
extern "c" fn cr_stroke_rect(
  id : Int64,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit = "cr_stroke_rect"

///|
extern "c" fn cr_set_fill_rgba(
  id : Int64,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
) -> Unit = "cr_set_fill_rgba"

///|
extern "c" fn cr_set_line_width(id : Int64, w : Double) -> Unit = "cr_set_line_width"

///|
extern "c" fn cr_set_line_cap(id : Int64, cap : Int32) -> Unit = "cr_set_line_cap"

///|
extern "c" fn cr_set_line_join(id : Int64, join : Int32) -> Unit = "cr_set_line_join"

///|
extern "c" fn cr_dash_begin(id : Int64) -> Unit = "cr_dash_begin"

///|
extern "c" fn cr_dash_add(id : Int64, v : Double) -> Unit = "cr_dash_add"

///|
extern "c" fn cr_dash_end(id : Int64, offset : Double) -> Unit = "cr_dash_end"

///|
extern "c" fn cr_save(id : Int64) -> Unit = "cr_save"

///|
extern "c" fn cr_restore(id : Int64) -> Unit = "cr_restore"

///|
extern "c" fn cr_translate(id : Int64, dx : Double, dy : Double) -> Unit = "cr_translate"

///|
extern "c" fn cr_scale(id : Int64, sx : Double, sy : Double) -> Unit = "cr_scale"

///|
extern "c" fn cr_rotate(id : Int64, rad : Double) -> Unit = "cr_rotate"

///|
extern "c" fn cr_clip_rect(
  id : Int64,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit = "cr_clip_rect"

///|
extern "c" fn cr_flush(id : Int64) -> Unit = "cr_flush"

///|
extern "c" fn cr_reseed(id : Int64) -> Unit = "cr_reseed"

///|
#borrow(src)
extern "c" fn cr_blit(
  dst : Int64,
  src : FixedArray[Byte],
  sw : Int32,
  sh : Int32,
  sx : Double,
  sy : Double,
  ssw : Double,
  ssh : Double,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
) -> Unit = "cr_blit"

///|
extern "c" fn cr_set_operator(id : Int64, mode : Int32) -> Unit = "cr_set_operator"

///|
extern "c" fn cr_grad_linear(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
) -> Int64 = "cr_grad_linear"

///|
extern "c" fn cr_grad_radial(
  cx : Double,
  cy : Double,
  r0 : Double,
  r1 : Double,
) -> Int64 = "cr_grad_radial"

///|
extern "c" fn cr_grad_stop(
  pid : Int64,
  offset : Double,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
) -> Unit = "cr_grad_stop"

///|
extern "c" fn cr_grad_apply(id : Int64, pid : Int64) -> Unit = "cr_grad_apply"

///|
/// 渲染后端探测：系统 C 光栅（cairo / CoreGraphics）= true，纯 MoonBit 光栅
/// = false。像素级断言分档用——系统库的渐变插值与 cairo 基准有 ±8 级数值差，
/// SoftLight 混合 CG 走 Adobe 变体公式（与 pixman 的 W3C 实现差 ~11/255）。
pub fn backend_is_system_raster() -> Bool {
  cr_available() == 1
}

///|
extern "c" fn cr_available() -> Int32 = "cr_available"

///|
/// 后端细档：0=纯 MoonBit 光栅 1=cairo 2=CoreGraphics 3=Direct2D。
/// 像素级断言的分档依据（系统库插值/混合模式的口径差）。
pub fn backend_kind() -> Int32 {
  cr_backend_kind()
}

///|
extern "c" fn cr_backend_kind() -> Int32 = "cr_backend_kind"

///|
/// 系统库后端的视口剔除判交：本地矩形（当前变换空间）与设备裁剪框是否相交。
/// 纯 MoonBit 光栅档走 `Raster::clip_bounds`（见 widget 的视口剔除注释）；
/// cairo 档恒可见（维持该后端「不剔除」现状），CoreGraphics 档真查。
pub fn Painter::backend_rect_visible(
  self : Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Bool {
  match self.cairo_id() {
    Some(id) => cr_rect_visible(id, x, y, w, h) == 1
    None => true
  }
}

///|
extern "c" fn cr_rect_visible(
  id : Int64,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Int32 = "cr_rect_visible"

///|
/// Cairo 绘制会话：目标位图由调用方持有，会话只借它的内存。
pub struct Cairo {
  id : Int64
  // 持有位图引用，保证会话期间内存不被回收
  bitmap : Bitmap
}

///|
/// 在位图上开一个 Cairo 会话；位图为空（尺寸或后端不可用）返回 None。
pub fn Cairo::over(bitmap : Bitmap) -> Cairo? {
  let id = cr_begin(bitmap.data, bitmap.width, bitmap.height)
  if id == 0L {
    None
  } else {
    Some({ id, bitmap, })
  }
}

///|
/// 释放会话并把脏数据刷回内存（cairo_surface_flush）。
pub fn Cairo::end(self : Cairo) -> Unit {
  cr_flush(self.id)
  cr_end(self.id)
}

///|
pub fn Cairo::save(self : Cairo) -> Unit {
  cr_save(self.id)
}

///|
pub fn Cairo::restore(self : Cairo) -> Unit {
  cr_restore(self.id)
}

///|
pub fn Cairo::begin_path(self : Cairo) -> Unit {
  cr_begin_path(self.id)
}

///|
pub fn Cairo::close_path(self : Cairo) -> Unit {
  cr_close_path(self.id)
}

///|
pub fn Cairo::move_to(self : Cairo, x : Double, y : Double) -> Unit {
  cr_move_to(self.id, x, y)
}

///|
pub fn Cairo::line_to(self : Cairo, x : Double, y : Double) -> Unit {
  cr_line_to(self.id, x, y)
}

///|
pub fn Cairo::bezier_curve_to(
  self : Cairo,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  x3 : Double,
  y3 : Double,
) -> Unit {
  cr_bezier_to(self.id, x1, y1, x2, y2, x3, y3)
}

///|
pub fn Cairo::arc(
  self : Cairo,
  cx : Double,
  cy : Double,
  r : Double,
  a0 : Double,
  a1 : Double,
) -> Unit {
  cr_arc(self.id, cx, cy, r, a0, a1)
}

///|
pub fn Cairo::fill(self : Cairo) -> Unit {
  cr_fill(self.id)
}

///|
pub fn Cairo::stroke(self : Cairo) -> Unit {
  cr_stroke(self.id)
}

///|
pub fn Cairo::fill_rect(
  self : Cairo,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  cr_fill_rect(self.id, x, y, w, h)
}

///|
/// 内侧描边（与 Painter 同口径）：四条边带，任一边不足两倍线宽时整块填满。
pub fn Cairo::stroke_rect(
  self : Cairo,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  cr_stroke_rect(self.id, x, y, w, h)
}

///|
pub fn Cairo::translate(self : Cairo, dx : Double, dy : Double) -> Unit {
  cr_translate(self.id, dx, dy)
}

///|
pub fn Cairo::scale(self : Cairo, sx : Double, sy : Double) -> Unit {
  cr_scale(self.id, sx, sy)
}

///|
pub fn Cairo::rotate(self : Cairo, rad : Double) -> Unit {
  cr_rotate(self.id, rad)
}

///|
pub fn Cairo::clip_rect(
  self : Cairo,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  cr_clip_rect(self.id, x, y, w, h)
}

///|
/// 以当前路径设裁剪（调用方先建好路径）；裁完清路径（cairo_clip 同口径）。
pub fn Cairo::clip_path(self : Cairo) -> Unit {
  cr_clip(self.id)
}

///|
extern "c" fn cr_clip(id : Int64) -> Unit = "cr_clip"

///|
/// 设置填充色（hex 口径同 Painter：非法输入保持原色；Cairo 无独立描边色，
/// 描边前也用它）。
pub fn Cairo::set_fill_color(self : Cairo, hex : String) -> Unit {
  match Color::parse(hex) {
    Some(c) => cr_set_fill_rgba(self.id, c.r, c.g, c.b, c.a)
    None => ()
  }
}

///|
pub fn Cairo::set_stroke_color(self : Cairo, hex : String) -> Unit {
  self.set_fill_color(hex)
}

///|
/// 线宽为负按 0 处理。
pub fn Cairo::set_line_width(self : Cairo, width : Double) -> Unit {
  cr_set_line_width(self.id, if width < 0.0 { 0.0 } else { width })
}

///|
/// W35：端点形状（0=butt 1=round 2=square）。
pub fn Cairo::set_line_cap(self : Cairo, cap : Int32) -> Unit {
  cr_set_line_cap(self.id, cap)
}

///|
/// W35：拐角形状（0=miter 1=round 2=bevel）。
pub fn Cairo::set_line_join(self : Cairo, join : Int32) -> Unit {
  cr_set_line_join(self.id, join)
}

///|
/// 虚线三段式传数组（C 侧 `double*` 不走 MoonBit 数组直传：逐值 add 进 C 的
/// 暂存区，最后一次 `cr_dash_end` 落 `cairo_set_dash`）。空数组 = 恢复实线。
pub fn Cairo::set_dashes(
  self : Cairo,
  pattern : Array[Double],
  offset : Double,
) -> Unit {
  cr_dash_begin(self.id)
  for v in pattern {
    cr_dash_add(self.id, v)
  }
  cr_dash_end(self.id, offset)
}

///|
/// 把内存里的颜色对象落为 source（Painter 门面按绘制时机调用）。
fn Cairo::source_rgba(self : Cairo, c : Color) -> Unit {
  cr_set_fill_rgba(self.id, c.r, c.g, c.b, c.a)
}

///|
/// 混合模式（对后续绘制生效）。
pub fn Cairo::set_blend_mode(self : Cairo, mode : BlendMode) -> Unit {
  cr_set_operator(self.id, blend_mode_id(mode))
}

///|
/// 渐变设为当前 source（一次性：建 pattern → 加 stop → 设为 source 即释放句柄）。
pub fn Cairo::set_fill_gradient(self : Cairo, g : Gradient) -> Unit {
  let pid = match g.kind {
    Linear(x0, y0, x1, y1) => cr_grad_linear(x0, y0, x1, y1)
    Radial(cx, cy, r0, r1) => cr_grad_radial(cx, cy, r0, r1)
  }
  if pid == 0L {
    return ()
  }
  for s in g.stops {
    let (off, c) = s
    cr_grad_stop(pid, off, c.r, c.g, c.b, c.a)
  }
  cr_grad_apply(self.id, pid)
}

///|
/// 描边同样只有单一 source，与填充同实现（Painter 门面在描边前自行切换）。
pub fn Cairo::set_stroke_gradient(self : Cairo, g : Gradient) -> Unit {
  self.set_fill_gradient(g)
}

///|
/// 把会话数据刷回缓冲。
pub fn Cairo::flush(self : Cairo) -> Unit {
  cr_flush(self.id)
}

///|
/// 调用方直接改过位图像素后重新灌回会话目标（Windows Direct2D 的目标是
/// 缓冲的，不重灌就看不见 MoonBit 侧的改动；cairo / CoreGraphics 直接画在
/// 调用方缓冲上，本调用无操作）。
pub fn Cairo::reseed(self : Cairo) -> Unit {
  cr_reseed(self.id)
}

///|
/// 源位图子矩形 → 目标矩形（拉伸/缩小，双线性采样；目标矩形设备空间取整）。
/// 混合算子与裁剪区沿用会话当前状态；不要把某位图画到它自己。
pub fn Cairo::blit(
  self : Cairo,
  src : Bitmap,
  sx : Double,
  sy : Double,
  sw : Double,
  sh : Double,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
) -> Unit {
  cr_blit(
    self.id,
    src.data,
    src.width,
    src.height,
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
