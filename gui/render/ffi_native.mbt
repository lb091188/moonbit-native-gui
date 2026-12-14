// FFI 声明（仅 native 目标编译；js 目标的同名降级见 ffi_js.mbt）。
// web 交付端批 0：extern "c" 在 js 后端是硬错误（E4156），按目标分流——
// 声明与 #borrow 属性整体挪本文件，js 侧安全值降级见 ffi_js.mbt；包装逻辑留在原文件。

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
extern "c" fn cr_available() -> Int32 = "cr_available"

///|
extern "c" fn cr_backend_kind() -> Int32 = "cr_backend_kind"

///|
extern "c" fn cr_rect_visible(
  id : Int64,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Int32 = "cr_rect_visible"

///|
extern "c" fn cr_clip(id : Int64) -> Unit = "cr_clip"

///|
#borrow(data)
extern "c" fn img_decode_bytes(data : Bytes, len : Int32) -> Int64 = "img_decode_bytes"

///|
#borrow(path)
extern "c" fn img_decode_file(path : Bytes, len : Int32) -> Int64 = "img_decode_file"

///|
extern "c" fn img_w(h : Int64) -> Int32 = "img_w"

///|
extern "c" fn img_h(h : Int64) -> Int32 = "img_h"

///|
#borrow(out)
extern "c" fn img_copy(h : Int64, out : FixedArray[Byte]) -> Int32 = "img_copy"

///|
extern "c" fn img_free(h : Int64) -> Unit = "img_free"

///|
#borrow(path)
extern "c" fn img_anim_decode_file(path : Bytes, len : Int32) -> Int64 = "img_anim_decode_file"

///|
extern "c" fn img_anim_is_static(h : Int64) -> Int32 = "img_anim_is_static"

///|
extern "c" fn img_anim_w(h : Int64) -> Int32 = "img_anim_w"

///|
extern "c" fn img_anim_h(h : Int64) -> Int32 = "img_anim_h"

///|
extern "c" fn img_anim_delay_ms(h : Int64) -> Int32 = "img_anim_delay_ms"

///|
extern "c" fn img_anim_frame(h : Int64) -> Int32 = "img_anim_frame"

///|
extern "c" fn img_anim_advance(h : Int64) -> Int32 = "img_anim_advance"

///|
#borrow(out)
extern "c" fn img_anim_copy(h : Int64, out : FixedArray[Byte]) -> Int32 = "img_anim_copy"

///|
extern "c" fn img_anim_free(h : Int64) -> Unit = "img_anim_free"

///|
#borrow(path, data)
extern "c" fn fsw_write_file(
  path : Bytes,
  plen : Int32,
  data : Bytes,
  dlen : Int32,
) -> Int32 = "fsw_write_file"
