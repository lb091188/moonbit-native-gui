// js 目标的 FFI 同名降级（仅 js 目标编译）：能力不存在的环境一律安全值，
// 调用方按既有 ok 标志 / 空句柄判定自然降级，不崩。未使用参数带 _ 前缀。

///|
fn cr_begin(_data : FixedArray[Byte], _width : Int32, _height : Int32) -> Int64 {
  0
}

///|
fn cr_end(_id : Int64) -> Unit {
  ()
}

///|
fn cr_begin_path(_id : Int64) -> Unit {
  ()
}

///|
fn cr_close_path(_id : Int64) -> Unit {
  ()
}

///|
fn cr_move_to(_id : Int64, _x : Double, _y : Double) -> Unit {
  ()
}

///|
fn cr_line_to(_id : Int64, _x : Double, _y : Double) -> Unit {
  ()
}

///|
fn cr_bezier_to(
  _id : Int64,
  _x1 : Double,
  _y1 : Double,
  _x2 : Double,
  _y2 : Double,
  _x3 : Double,
  _y3 : Double,
) -> Unit {
  ()
}

///|
fn cr_arc(
  _id : Int64,
  _cx : Double,
  _cy : Double,
  _r : Double,
  _a0 : Double,
  _a1 : Double,
) -> Unit {
  ()
}

///|
fn cr_fill(_id : Int64) -> Unit {
  ()
}

///|
fn cr_stroke(_id : Int64) -> Unit {
  ()
}

///|
fn cr_fill_rect(
  _id : Int64,
  _x : Double,
  _y : Double,
  _w : Double,
  _h : Double,
) -> Unit {
  ()
}

///|
fn cr_stroke_rect(
  _id : Int64,
  _x : Double,
  _y : Double,
  _w : Double,
  _h : Double,
) -> Unit {
  ()
}

///|
fn cr_set_fill_rgba(
  _id : Int64,
  _r : Int32,
  _g : Int32,
  _b : Int32,
  _a : Int32,
) -> Unit {
  ()
}

///|
fn cr_set_line_width(_id : Int64, _w : Double) -> Unit {
  ()
}

///|
fn cr_set_line_cap(_id : Int64, _cap : Int32) -> Unit {
  ()
}

///|
fn cr_set_line_join(_id : Int64, _join : Int32) -> Unit {
  ()
}

///|
fn cr_dash_begin(_id : Int64) -> Unit {
  ()
}

///|
fn cr_dash_add(_id : Int64, _v : Double) -> Unit {
  ()
}

///|
fn cr_dash_end(_id : Int64, _offset : Double) -> Unit {
  ()
}

///|
fn cr_save(_id : Int64) -> Unit {
  ()
}

///|
fn cr_restore(_id : Int64) -> Unit {
  ()
}

///|
fn cr_translate(_id : Int64, _dx : Double, _dy : Double) -> Unit {
  ()
}

///|
fn cr_scale(_id : Int64, _sx : Double, _sy : Double) -> Unit {
  ()
}

///|
fn cr_rotate(_id : Int64, _rad : Double) -> Unit {
  ()
}

///|
fn cr_clip_rect(
  _id : Int64,
  _x : Double,
  _y : Double,
  _w : Double,
  _h : Double,
) -> Unit {
  ()
}

///|
fn cr_flush(_id : Int64) -> Unit {
  ()
}

///|
fn cr_reseed(_id : Int64) -> Unit {
  ()
}

///|
fn cr_blit(
  _dst : Int64,
  _src : FixedArray[Byte],
  _sw : Int32,
  _sh : Int32,
  _sx : Double,
  _sy : Double,
  _ssw : Double,
  _ssh : Double,
  _dx : Double,
  _dy : Double,
  _dw : Double,
  _dh : Double,
) -> Unit {
  ()
}

///|
fn cr_set_operator(_id : Int64, _mode : Int32) -> Unit {
  ()
}

///|
fn cr_grad_linear(
  _x0 : Double,
  _y0 : Double,
  _x1 : Double,
  _y1 : Double,
) -> Int64 {
  0
}

///|
fn cr_grad_radial(
  _cx : Double,
  _cy : Double,
  _r0 : Double,
  _r1 : Double,
) -> Int64 {
  0
}

///|
fn cr_grad_stop(
  _pid : Int64,
  _offset : Double,
  _r : Int32,
  _g : Int32,
  _b : Int32,
  _a : Int32,
) -> Unit {
  ()
}

///|
fn cr_grad_apply(_id : Int64, _pid : Int64) -> Unit {
  ()
}

///|
fn cr_available() -> Int32 {
  0
}

///|
fn cr_backend_kind() -> Int32 {
  0
}

///|
fn cr_rect_visible(
  _id : Int64,
  _x : Double,
  _y : Double,
  _w : Double,
  _h : Double,
) -> Int32 {
  0
}

///|
fn cr_clip(_id : Int64) -> Unit {
  ()
}

///|
fn img_decode_bytes(_data : Bytes, _len : Int32) -> Int64 {
  0
}

///|
fn img_decode_file(_path : Bytes, _len : Int32) -> Int64 {
  0
}

///|
fn img_w(_h : Int64) -> Int32 {
  0
}

///|
fn img_h(_h : Int64) -> Int32 {
  0
}

///|
fn img_copy(_h : Int64, _out : FixedArray[Byte]) -> Int32 {
  0
}

///|
fn img_free(_h : Int64) -> Unit {
  ()
}

///|
fn img_anim_decode_file(_path : Bytes, _len : Int32) -> Int64 {
  0
}

///|
fn img_anim_is_static(_h : Int64) -> Int32 {
  0
}

///|
fn img_anim_w(_h : Int64) -> Int32 {
  0
}

///|
fn img_anim_h(_h : Int64) -> Int32 {
  0
}

///|
fn img_anim_delay_ms(_h : Int64) -> Int32 {
  0
}

///|
fn img_anim_frame(_h : Int64) -> Int32 {
  0
}

///|
fn img_anim_advance(_h : Int64) -> Int32 {
  0
}

///|
fn img_anim_copy(_h : Int64, _out : FixedArray[Byte]) -> Int32 {
  0
}

///|
fn img_anim_free(_h : Int64) -> Unit {
  ()
}

///|
fn fsw_write_file(
  _path : Bytes,
  _plen : Int32,
  _data : Bytes,
  _dlen : Int32,
) -> Int32 {
  0
}
