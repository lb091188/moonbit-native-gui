// js 目标的 FFI 同名降级（仅 js 目标编译）：能力不存在的环境一律安全值，
// 调用方按既有 ok 标志 / 空句柄判定自然降级，不崩。未使用参数带 _ 前缀。

///|
fn rt_new(
  _text : Bytes,
  _tlen : Int32,
  _size : Double,
  _family : Bytes,
  _flen : Int32,
  _weight : Int32,
  _italic : Int32,
) -> Int64 {
  0
}

///|
fn rt_free(_h : Int64) -> Unit {
  ()
}

///|
fn rt_set_format(
  _h : Int64,
  _align : Int32,
  _valign : Int32,
  _wrap : Int32,
  _ellipsize : Int32,
) -> Unit {
  ()
}

///|
fn rt_add_color(
  _h : Int64,
  _start : Int32,
  _end : Int32,
  _r : Int32,
  _g : Int32,
  _b : Int32,
  _a : Int32,
) -> Unit {
  ()
}

///|
fn rt_add_font(
  _h : Int64,
  _start : Int32,
  _end : Int32,
  _family : Bytes,
  _flen : Int32,
  _size : Double,
  _weight : Int32,
  _italic : Int32,
) -> Unit {
  ()
}

///|
fn rt_measure(
  _h : Int64,
  _box_w : Double,
  out_w : Ref[Double],
  out_h : Ref[Int32],
  out_baseline : Ref[Int32],
) -> Int32 {
  out_w.val = 0.0
  out_h.val = 0
  out_baseline.val = 0
  0
}

///|
fn rt_draw(
  _h : Int64,
  _data : FixedArray[Byte],
  _buf_w : Int32,
  _buf_h : Int32,
  _x : Double,
  _y : Double,
  _box_w : Double,
  _box_h : Double,
  _r : Int32,
  _g : Int32,
  _b : Int32,
  _a : Int32,
) -> Int32 {
  0
}

///|
fn rt_draw_cr(
  _cr_id : Int64,
  _h : Int64,
  _x : Double,
  _y : Double,
  _box_w : Double,
  _box_h : Double,
  _r0 : Int32,
  _g0 : Int32,
  _b0 : Int32,
  _a0 : Int32,
) -> Int32 {
  0
}

///|
fn rt_line_count(_h : Int64, _box_w : Double, _box_h : Double) -> Int32 {
  0
}

///|
fn rt_line_box(
  _h : Int64,
  _line : Int32,
  _box_w : Double,
  _box_h : Double,
  out_b0 : Ref[Int32],
  out_b1 : Ref[Int32],
  out_x : Ref[Double],
  out_y : Ref[Double],
  out_h : Ref[Double],
  out_w : Ref[Double],
) -> Int32 {
  out_b0.val = 0
  out_b1.val = 0
  out_x.val = 0.0
  out_y.val = 0.0
  out_h.val = 0.0
  out_w.val = 0.0
  0
}

///|
fn rt_hit(
  _h : Int64,
  _x : Double,
  _y : Double,
  _box_w : Double,
  _box_h : Double,
  out_byte : Ref[Int32],
) -> Int32 {
  out_byte.val = 0
  0
}

///|
fn rt_caret_x(
  _h : Int64,
  _byte : Int32,
  _box_w : Double,
  _box_h : Double,
  out_x : Ref[Double],
) -> Int32 {
  out_x.val = 0.0
  0
}

///|
fn pt_families_len() -> Int32 {
  0
}

///|
fn pt_families_byte(_index : Int32) -> Int32 {
  0
}

///|
fn pt_family_available(_name : Bytes, _len : Int32) -> Int32 {
  0
}

///|
fn pt_measure(
  _text : Bytes,
  _len : Int32,
  _size : Double,
  _family : Bytes,
  _spacing : Double,
  _max_width : Int32,
  _ellipsize : Int32,
  _wrap : Int32,
  out_w : Ref[Double],
  out_h : Ref[Int32],
  out_baseline : Ref[Int32],
) -> Int32 {
  out_w.val = 0.0
  out_h.val = 0
  out_baseline.val = 0
  0
}

///|
fn pt_font_line_height(
  _size : Double,
  _family : Bytes,
  _weight : Int32,
  _italic : Int32,
  out_h : Ref[Int32],
  out_ascent : Ref[Int32],
) -> Int32 {
  out_h.val = 0
  out_ascent.val = 0
  0
}

///|
fn pt_draw(
  _data : FixedArray[Byte],
  _buf_w : Int32,
  _buf_h : Int32,
  _x : Double,
  _y : Double,
  _text : Bytes,
  _len : Int32,
  _size : Double,
  _family : Bytes,
  _r : Int32,
  _g : Int32,
  _b : Int32,
  _a : Int32,
  _spacing : Double,
  _max_width : Int32,
  _ellipsize : Int32,
  _wrap : Int32,
) -> Int32 {
  0
}

///|
fn pt_measure_font(
  _text : Bytes,
  _len : Int32,
  _size : Double,
  _family : Bytes,
  _weight : Int32,
  _italic : Int32,
  _spacing : Double,
  _max_width : Int32,
  _ellipsize : Int32,
  _wrap : Int32,
  out_w : Ref[Double],
  out_h : Ref[Int32],
  out_baseline : Ref[Int32],
) -> Int32 {
  out_w.val = 0.0
  out_h.val = 0
  out_baseline.val = 0
  0
}

///|
fn pt_draw_box(
  _data : FixedArray[Byte],
  _buf_w : Int32,
  _buf_h : Int32,
  _x : Double,
  _y : Double,
  _box_w : Double,
  _box_h : Double,
  _text : Bytes,
  _len : Int32,
  _size : Double,
  _family : Bytes,
  _weight : Int32,
  _italic : Int32,
  _r : Int32,
  _g : Int32,
  _b : Int32,
  _a : Int32,
  _align : Int32,
  _valign : Int32,
  _ellipsize : Int32,
  _wrap : Int32,
  _spacing : Double,
) -> Int32 {
  0
}

///|
fn pt_set_base_dir(_rtl : Int32) -> Unit {
  ()
}

///|
fn pt_draw_box_cr(
  _cr_id : Int64,
  _x : Double,
  _y : Double,
  _box_w : Double,
  _box_h : Double,
  _text : Bytes,
  _len : Int32,
  _size : Double,
  _family : Bytes,
  _weight : Int32,
  _italic : Int32,
  _r : Int32,
  _g : Int32,
  _b : Int32,
  _a : Int32,
  _align : Int32,
  _valign : Int32,
  _ellipsize : Int32,
  _wrap : Int32,
  _spacing : Double,
) -> Int32 {
  0
}

///|
fn pt_render_stats(
  calls : Ref[Int64],
  prep_us : Ref[Int64],
  d2d_us : Ref[Int64],
  read_us : Ref[Int64],
) -> Int32 {
  calls.val = 0
  prep_us.val = 0
  d2d_us.val = 0
  read_us.val = 0
  0
}

///|
fn pt_set_batching(_on : Int32) -> Unit {
  ()
}

///|
fn pt_flush() -> Int32 {
  0
}

///|
fn pt_flush_if_overlap(
  _x0 : Int32,
  _y0 : Int32,
  _x1 : Int32,
  _y1 : Int32,
) -> Int32 {
  0
}
