// FFI 声明（仅 native 目标编译；js 目标的同名降级见 ffi_js.mbt）。
// web 交付端批 0：extern "c" 在 js 后端是硬错误（E4156），按目标分流——
// 声明与 #borrow 属性整体挪本文件，js 侧安全值降级见 ffi_js.mbt；包装逻辑留在原文件。

///|
#borrow(text, family)
extern "c" fn rt_new(
  text : Bytes,
  tlen : Int32,
  size : Double,
  family : Bytes,
  flen : Int32,
  weight : Int32,
  italic : Int32,
) -> Int64 = "rt_new"

///|
extern "c" fn rt_free(h : Int64) -> Unit = "rt_free"

///|
extern "c" fn rt_set_format(
  h : Int64,
  align : Int32,
  valign : Int32,
  wrap : Int32,
  ellipsize : Int32,
) -> Unit = "rt_set_format"

///|
extern "c" fn rt_add_color(
  h : Int64,
  start : Int32,
  end : Int32,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
) -> Unit = "rt_add_color"

///|
#borrow(family)
extern "c" fn rt_add_font(
  h : Int64,
  start : Int32,
  end : Int32,
  family : Bytes,
  flen : Int32,
  size : Double,
  weight : Int32,
  italic : Int32,
) -> Unit = "rt_add_font"

///|
#borrow(out_w, out_h, out_baseline)
extern "c" fn rt_measure(
  h : Int64,
  box_w : Double,
  out_w : Ref[Double],
  out_h : Ref[Int32],
  out_baseline : Ref[Int32],
) -> Int32 = "rt_measure"

///|
#borrow(data)
extern "c" fn rt_draw(
  h : Int64,
  data : FixedArray[Byte],
  buf_w : Int32,
  buf_h : Int32,
  x : Double,
  y : Double,
  box_w : Double,
  box_h : Double,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
) -> Int32 = "rt_draw"

///|
extern "c" fn rt_draw_cr(
  cr_id : Int64,
  h : Int64,
  x : Double,
  y : Double,
  box_w : Double,
  box_h : Double,
  r0 : Int32,
  g0 : Int32,
  b0 : Int32,
  a0 : Int32,
) -> Int32 = "rt_draw_cr"

///|
extern "c" fn rt_line_count(h : Int64, box_w : Double, box_h : Double) -> Int32 = "rt_line_count"

///|
#borrow(out_b0, out_b1, out_x, out_y, out_h, out_w)
extern "c" fn rt_line_box(
  h : Int64,
  line : Int32,
  box_w : Double,
  box_h : Double,
  out_b0 : Ref[Int32],
  out_b1 : Ref[Int32],
  out_x : Ref[Double],
  out_y : Ref[Double],
  out_h : Ref[Double],
  out_w : Ref[Double],
) -> Int32 = "rt_line_box"

///|
#borrow(out_byte)
extern "c" fn rt_hit(
  h : Int64,
  x : Double,
  y : Double,
  box_w : Double,
  box_h : Double,
  out_byte : Ref[Int32],
) -> Int32 = "rt_hit"

///|
#borrow(out_x)
extern "c" fn rt_caret_x(
  h : Int64,
  byte : Int32,
  box_w : Double,
  box_h : Double,
  out_x : Ref[Double],
) -> Int32 = "rt_caret_x"

///|
extern "c" fn pt_families_len() -> Int32 = "pt_families_len"

///|
extern "c" fn pt_families_byte(index : Int32) -> Int32 = "pt_families_byte"

///|
#borrow(name)
extern "c" fn pt_family_available(name : Bytes, len : Int32) -> Int32 = "pt_family_available"

///|
#borrow(text, family, out_w, out_h, out_baseline)
extern "c" fn pt_measure(
  text : Bytes,
  len : Int32,
  size : Double,
  family : Bytes,
  spacing : Double,
  max_width : Int32,
  ellipsize : Int32,
  wrap : Int32,
  out_w : Ref[Double],
  out_h : Ref[Int32],
  out_baseline : Ref[Int32],
) -> Int32 = "pt_measure"

///|
#borrow(family, out_h, out_ascent)
extern "c" fn pt_font_line_height(
  size : Double,
  family : Bytes,
  weight : Int32,
  italic : Int32,
  out_h : Ref[Int32],
  out_ascent : Ref[Int32],
) -> Int32 = "pt_font_line_height"

///|
#borrow(data, text, family)
extern "c" fn pt_draw(
  data : FixedArray[Byte],
  buf_w : Int32,
  buf_h : Int32,
  x : Double,
  y : Double,
  text : Bytes,
  len : Int32,
  size : Double,
  family : Bytes,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
  spacing : Double,
  max_width : Int32,
  ellipsize : Int32,
  wrap : Int32,
) -> Int32 = "pt_draw"

///|
#borrow(text, family, out_w, out_h, out_baseline)
extern "c" fn pt_measure_font(
  text : Bytes,
  len : Int32,
  size : Double,
  family : Bytes,
  weight : Int32,
  italic : Int32,
  spacing : Double,
  max_width : Int32,
  ellipsize : Int32,
  wrap : Int32,
  out_w : Ref[Double],
  out_h : Ref[Int32],
  out_baseline : Ref[Int32],
) -> Int32 = "pt_measure_font"

///|
#borrow(data, text, family)
extern "c" fn pt_draw_box(
  data : FixedArray[Byte],
  buf_w : Int32,
  buf_h : Int32,
  x : Double,
  y : Double,
  box_w : Double,
  box_h : Double,
  text : Bytes,
  len : Int32,
  size : Double,
  family : Bytes,
  weight : Int32,
  italic : Int32,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
  align : Int32,
  valign : Int32,
  ellipsize : Int32,
  wrap : Int32,
  spacing : Double,
) -> Int32 = "pt_draw_box"

///|
extern "c" fn pt_set_base_dir(rtl : Int32) -> Unit = "pt_set_base_dir"

///|
#borrow(text, family)
extern "c" fn pt_draw_box_cr(
  cr_id : Int64,
  x : Double,
  y : Double,
  box_w : Double,
  box_h : Double,
  text : Bytes,
  len : Int32,
  size : Double,
  family : Bytes,
  weight : Int32,
  italic : Int32,
  r : Int32,
  g : Int32,
  b : Int32,
  a : Int32,
  align : Int32,
  valign : Int32,
  ellipsize : Int32,
  wrap : Int32,
  spacing : Double,
) -> Int32 = "pt_draw_box_cr"

///|
#borrow(calls, prep_us, d2d_us, read_us)
extern "c" fn pt_render_stats(
  calls : Ref[Int64],
  prep_us : Ref[Int64],
  d2d_us : Ref[Int64],
  read_us : Ref[Int64],
) -> Int32 = "pt_render_stats"

///|
extern "c" fn pt_set_batching(on : Int32) -> Unit = "pt_set_batching"

///|
extern "c" fn pt_flush() -> Int32 = "pt_flush"

///|
extern "c" fn pt_flush_if_overlap(
  x0 : Int32,
  y0 : Int32,
  x1 : Int32,
  y1 : Int32,
) -> Int32 = "pt_flush_if_overlap"
