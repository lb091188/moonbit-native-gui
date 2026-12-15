// js 目标的 FFI 同名降级（仅 js 目标编译）：js 下没有窗口系统，全部安全值——
// init 返回失败、枚举返回空、回调注册为空操作；上层按既有判定自然降级，不崩。

///|
fn wm_init() -> Int32 {
  0
}

///|
fn wm_window_new(_width : Int32, _height : Int32, _title : Bytes) -> Int64 {
  0
}

///|
fn wm_show(_id : Int64) -> Unit {
  ()
}

///|
fn wm_native_handle(_id : Int64) -> Int64 {
  0
}

///|
fn wm_hide(_id : Int64) -> Unit {
  ()
}

///|
fn wm_is_hidden(_id : Int64) -> Int32 {
  0
}

///|
fn wm_set_opacity(_id : Int64, _alpha : Int32) -> Unit {
  ()
}

///|
fn wm_set_layer(_id : Int64, _layer : Int32) -> Unit {
  ()
}

///|
fn wm_shell_caps() -> Int64 {
  0
}

///|
fn wm_set_transparent_bg(_id : Int64, _on : Int32) -> Int32 {
  0
}

///|
fn wm_set_click_through(_id : Int64, _on : Int32) -> Int32 {
  0
}

///|
fn wm_size(_id : Int64, out_w : Ref[Int32], out_h : Ref[Int32]) -> Unit {
  out_w.val = 0
  out_h.val = 0
  ()
}

///|
fn wm_event(_id : Int64) -> Int32 {
  0
}

///|
fn wm_focus_owner(_id : Int64) -> Int32 {
  0
}

///|
fn wm_present(
  _id : Int64,
  _rgba : FixedArray[Byte],
  _width : Int32,
  _height : Int32,
  _dx : Int32,
  _dy : Int32,
  _dw : Int32,
  _dh : Int32,
) -> Unit {
  ()
}

///|
fn wm_close(_id : Int64) -> Unit {
  ()
}

///|
fn wm_pump() -> Unit {
  ()
}

///|
fn wm_wait(_timeout_ms : Int32) -> Int32 {
  0
}

///|
fn wm_wakeup() -> Unit {
  ()
}

// 时基不降级：动画 / 帧时钟共用，js 下直通 performance.now（毫秒）。

///|
extern "js" fn wm_now_ms_js() -> Double =
  #| () => performance.now()

///|
fn wm_now_ms() -> Int64 {
  wm_now_ms_js().to_int64()
}

///|
fn wm_now_us() -> Int64 {
  0
}

///|
fn wm_vsync_supported() -> Int32 {
  0
}

///|
fn wm_vsync_start() -> Int32 {
  0
}

///|
fn wm_vsync_stop() -> Unit {
  ()
}

///|
fn wm_vsync_take() -> Int32 {
  0
}

///|
fn wm_vsync_target_us() -> Int64 {
  0
}

///|
fn wm_display_hz() -> Int32 {
  0
}

///|
fn wm_local_date() -> Int64 {
  0
}

///|
fn wm_take_event(_id : Int64) -> Int32 {
  0
}

///|
fn wm_pending_events(_id : Int64) -> Int32 {
  0
}

///|
fn wm_ev_keysym(_id : Int64) -> Int32 {
  0
}

///|
fn wm_ev_mods(_id : Int64) -> Int32 {
  0
}

///|
fn wm_ev_x(_id : Int64) -> Int32 {
  0
}

///|
fn wm_ev_y(_id : Int64) -> Int32 {
  0
}

///|
fn wm_ev_button(_id : Int64) -> Int32 {
  0
}

///|
fn wm_ev_axis(_id : Int64) -> Int32 {
  0
}

///|
fn wm_ev_button_f(_id : Int64) -> Double {
  0.0
}

///|
fn wm_ev_axis_f(_id : Int64) -> Double {
  0.0
}

///|
fn wm_request_focus(_id : Int64) -> Unit {
  ()
}

///|
fn wm_im_set_surrounding(_id : Int64, _text : Bytes, _caret : Int32) -> Unit {
  ()
}

///|
fn wm_sys_color_scheme(_out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_sys_accent(_out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_set_cursor(_id : Int64, _kind : Int32) -> Unit {
  ()
}

///|
fn wm_set_pointer_capture(_id : Int64, _on : Int32) -> Unit {
  ()
}

///|
fn wm_pointer_capture(_id : Int64) -> Int32 {
  0
}

///|
fn wm_im_set_cursor(
  _id : Int64,
  _x : Int32,
  _y : Int32,
  _w : Int32,
  _h : Int32,
) -> Unit {
  ()
}

///|
fn wm_im_reset(_id : Int64) -> Unit {
  ()
}

///|
fn wm_im_set_active(_id : Int64, _on : Int32) -> Unit {
  ()
}

///|
fn wm_im_commit_len(_id : Int64) -> Int32 {
  0
}

///|
fn wm_im_commit_byte(_id : Int64, _index : Int32) -> Int32 {
  0
}

///|
fn wm_im_commit_done(_id : Int64) -> Unit {
  ()
}

///|
fn wm_im_preedit_len(_id : Int64) -> Int32 {
  0
}

///|
fn wm_im_preedit_byte(_id : Int64, _index : Int32) -> Int32 {
  0
}

///|
fn wm_im_preedit_caret(_id : Int64) -> Int32 {
  0
}

///|
fn wm_im_preedit_active(_id : Int64) -> Int32 {
  0
}

///|
fn wm_surface_new(
  _window_id : Int64,
  _kind : Int32,
  _x : Int32,
  _y : Int32,
  _w : Int32,
  _h : Int32,
) -> Int64 {
  0
}

///|
fn wm_surface_set_rect(
  _id : Int64,
  _x : Int32,
  _y : Int32,
  _w : Int32,
  _h : Int32,
) -> Unit {
  ()
}

///|
fn wm_surface_close(_id : Int64) -> Unit {
  ()
}

///|
fn wm_window_set_popup(
  _id : Int64,
  _owner : Int64,
  _want_focus : Int32,
) -> Unit {
  ()
}

///|
fn wm_window_request_redraw(_id : Int64) -> Unit {
  ()
}

///|
fn wm_take_repaint_request(_id : Int64) -> Int32 {
  0
}

///|
fn wm_window_had_focus(_id : Int64) -> Int32 {
  0
}

///|
fn wm_window_move(_id : Int64, _x : Int32, _y : Int32) -> Unit {
  ()
}

///|
fn wm_window_set_size(_id : Int64, _w : Int32, _h : Int32) -> Unit {
  ()
}

///|
fn wm_scale(_id : Int64) -> Double {
  0.0
}

///|
fn wm_window_set_fullscreen(_id : Int64, _on : Int32) -> Unit {
  ()
}

///|
fn wm_window_toggle_fullscreen(_id : Int64) -> Unit {
  ()
}

///|
fn wm_window_set_maximized(_id : Int64, _on : Int32) -> Unit {
  ()
}

///|
fn wm_window_is_maximized(_id : Int64) -> Int32 {
  0
}

///|
fn wm_window_surface_count(_id : Int64) -> Int32 {
  0
}

///|
fn wm_window_origin(
  _id : Int64,
  out_x : Ref[Int32],
  out_y : Ref[Int32],
) -> Unit {
  out_x.val = 0
  out_y.val = 0
  ()
}

///|
fn wm_hotkey_supported() -> Int32 {
  0
}

///|
fn wm_hotkey_register(_mods : Int32, _vk : Int32, _keysym : Int32) -> Int32 {
  0
}

///|
fn wm_hotkey_unregister(_id : Int32) -> Unit {
  ()
}

///|
fn wm_hotkey_poll() -> Int32 {
  0
}

///|
fn wm_message_box(_title : Bytes, _text : Bytes, _utype : Int32) -> Int32 {
  0
}

///|
fn wm_menu_bar_new() -> Int32 {
  0
}

///|
fn wm_menu_new_sub(_parent : Int32, _title : Bytes) -> Int32 {
  0
}

///|
fn wm_menu_add_item(
  _parent : Int32,
  _label : Bytes,
  _kind : Int32,
  _role : Int32,
  _acc : Bytes,
  _checked : Int32,
) -> Int32 {
  0
}

///|
fn wm_menu_apply(_id : Int64, _bar : Int32) -> Unit {
  ()
}

///|
fn wm_menu_poll() -> Int32 {
  0
}

///|
fn wm_icon_from_bgra(_px : FixedArray[Byte], _w : Int32, _h : Int32) -> Int32 {
  0
}

///|
fn wm_icon_load_file(_path : Bytes, _size : Int32) -> Int32 {
  0
}

///|
fn wm_icon_from_png(_data : Bytes, _len : Int32) -> Int32 {
  0
}

///|
fn wm_icon_free(_slot : Int32) -> Unit {
  ()
}

///|
fn wm_icon_alive() -> Int32 {
  0
}

///|
fn wm_set_title(_id : Int64, _title : Bytes) -> Unit {
  ()
}

///|
fn wm_set_icon(_id : Int64, _icon_slot : Int32, _which : Int32) -> Unit {
  ()
}

///|
fn wm_set_min_size(_id : Int64, _w : Int32, _h : Int32) -> Unit {
  ()
}

///|
fn wm_set_drag_rect(
  _id : Int64,
  _x : Int32,
  _y : Int32,
  _w : Int32,
  _h : Int32,
) -> Unit {
  ()
}

///|
fn wm_set_borderless(_id : Int64, _on : Int32) -> Unit {
  ()
}

///|
fn wm_get_min_size(_id : Int64, out_w : Ref[Int32], out_h : Ref[Int32]) -> Unit {
  out_w.val = 0
  out_h.val = 0
  ()
}

///|
fn wm_get_drag_rect(
  _id : Int64,
  out_x : Ref[Int32],
  out_y : Ref[Int32],
  out_w : Ref[Int32],
  out_h : Ref[Int32],
) -> Unit {
  out_x.val = 0
  out_y.val = 0
  out_w.val = 0
  out_h.val = 0
  ()
}

///|
fn wm_is_borderless(_id : Int64) -> Int32 {
  0
}

///|
fn wm_window_title(_id : Int64, _out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_tray_supported() -> Int32 {
  0
}

///|
fn wm_tray_new(_icon_slot : Int32, _tip : Bytes) -> Int32 {
  0
}

///|
fn wm_tray_set_tooltip(_slot : Int32, _tip : Bytes) -> Unit {
  ()
}

///|
fn wm_tray_set_icon(_slot : Int32, _icon_slot : Int32) -> Unit {
  ()
}

///|
fn wm_tray_set_icon_template(_slot : Int32, _icon_slot : Int32) -> Unit {
  ()
}

///|
fn wm_tray_set_menu(_slot : Int32, _menu_handle : Int32) -> Unit {
  ()
}

///|
fn wm_tray_popup(_slot : Int32) -> Int32 {
  0
}

///|
fn wm_tray_remove(_slot : Int32) -> Unit {
  ()
}

///|
fn wm_tray_poll(out_slot : Ref[Int32], out_kind : Ref[Int32]) -> Int32 {
  out_slot.val = 0
  out_kind.val = 0
  0
}

///|
fn wm_tray_count() -> Int32 {
  0
}

///|
fn wm_tray_tooltip(_slot : Int32, _out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_dragdnd_supported() -> Int32 {
  0
}

///|
fn wm_dragdnd_enable(_id : Int64) -> Int32 {
  0
}

///|
fn wm_dragdnd_disable(_id : Int64) -> Unit {
  ()
}

///|
fn wm_dragdnd_poll(
  out_slot : Ref[Int32],
  out_kind : Ref[Int32],
  out_x : Ref[Int32],
  out_y : Ref[Int32],
) -> Int32 {
  out_slot.val = 0
  out_kind.val = 0
  out_x.val = 0
  out_y.val = 0
  0
}

///|
fn wm_dragdnd_payload(_out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_dragdnd_set_effect(_id : Int64, _effect : Int32) -> Unit {
  ()
}

///|
fn wm_dragdnd_effect(_id : Int64) -> Int32 {
  0
}

///|
fn wm_dragdnd_count() -> Int32 {
  0
}

///|
fn wm_dragdnd_send(
  _id : Int64,
  _payload : Bytes,
  _len : Int32,
  _allowed : Int32,
  out_effect : Ref[Int32],
) -> Int32 {
  out_effect.val = 0
  0
}

///|
fn wm_menu_popup_new() -> Int32 {
  0
}

///|
fn wm_notify_supported() -> Int32 {
  0
}

///|
fn wm_notify_send(
  _icon_slot : Int32,
  _title : Bytes,
  _text : Bytes,
  _kind : Int32,
  _urgent : Int32,
) -> Int32 {
  0
}

///|
fn wm_notify_update(
  _slot : Int32,
  _title : Bytes,
  _text : Bytes,
  _kind : Int32,
  _urgent : Int32,
) -> Int32 {
  0
}

///|
fn wm_notify_close(_slot : Int32) -> Unit {
  ()
}

///|
fn wm_inst_supported() -> Int32 {
  0
}

///|
fn wm_inst_listen(_slug : Bytes) -> Int32 {
  0
}

///|
fn wm_inst_wake(_slug : Bytes, _data : Bytes, _len : Int32) -> Int32 {
  0
}

///|
fn wm_inst_poll() -> Int32 {
  0
}

///|
fn wm_inst_take(_out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_inst_last_errno() -> Int32 {
  0
}

///|
fn wm_inst_release() -> Unit {
  ()
}

///|
fn wm_notify_count() -> Int32 {
  0
}

///|
fn wm_notify_title(_slot : Int32, _out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_taskbar_supported() -> Int32 {
  0
}

///|
fn wm_taskbar_set_progress(
  _id : Int64,
  _value : Int64,
  _total : Int64,
) -> Int32 {
  0
}

///|
fn wm_taskbar_set_state(_id : Int64, _state : Int32) -> Int32 {
  0
}

///|
fn wm_win_gui_marker() -> Int32 {
  0
}

///|
fn wm_a11y_publish(_blob : Bytes, _len : Int32, _count : Int32) -> Unit {
  ()
}

///|
fn wm_a11y_count() -> Int32 {
  0
}

///|
fn wm_uia_action_poll() -> Int64 {
  0
}

///|
fn wm_a11y_row_count() -> Int32 {
  0
}

///|
fn wm_a11y_row_tsv(_i : Int32, _out : Bytes, _cap : Int32) -> Int32 {
  0
}

///|
fn wm_a11y_set_window_origin(_x : Double, _y : Double) -> Unit {
  ()
}

///|
fn wm_a11y_window_origin_x() -> Double {
  0.0
}

///|
fn wm_a11y_window_origin_y() -> Double {
  0.0
}

///|
fn wm_a11y_action_push(_id : Int32, _act : Int32) -> Unit {
  ()
}

///|
fn wm_a11y_set_focus(_id : Int32) -> Unit {
  ()
}

///|
fn wm_a11y_focus() -> Int32 {
  0
}

///|
fn wm_a11y_notify_layout_changed() -> Unit {
  ()
}

///|
fn wm_a11y_notify_focus_changed() -> Unit {
  ()
}

///|
fn wm_a11y_layout_notify_count() -> Int32 {
  0
}

///|
fn wm_a11y_focus_notify_count() -> Int32 {
  0
}

///|
fn wm_l1_gpu_status() -> Bytes {
  b""
}

///|
fn wm_window_present_status(_id : Int64) -> Bytes {
  b""
}
