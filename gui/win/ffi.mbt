// win 的 extern 层：与 gtk_stub.c 逐位对齐（含参数个数）。
// 约定照抄仓库既有形态：extern 私有、非原始参数标 #borrow、文本一律 Bytes、
// 出参用 Ref[Int]；C 侧不回调 MoonBit，事件用 wm_event 消费式取。

///|
extern "c" fn wm_init() -> Int32 = "wm_init"

///|
#borrow(title)
extern "c" fn wm_window_new(
  width : Int32,
  height : Int32,
  title : Bytes,
) -> Int64 = "wm_window_new"

///|
extern "c" fn wm_show(id : Int64) -> Unit = "wm_show"

///|
extern "c" fn wm_native_handle(id : Int64) -> Int64 = "wm_native_handle"

///|
extern "c" fn wm_hide(id : Int64) -> Unit = "wm_hide"

///|
extern "c" fn wm_is_hidden(id : Int64) -> Int32 = "wm_is_hidden"

///|
extern "c" fn wm_set_opacity(id : Int64, alpha : Int32) -> Unit = "wm_set_opacity"

///|
extern "c" fn wm_set_layer(id : Int64, layer : Int32) -> Unit = "wm_set_layer"

///|
extern "c" fn wm_shell_caps() -> Int64 = "wm_shell_caps"

///|
extern "c" fn wm_set_transparent_bg(id : Int64, on : Int32) -> Int32 = "wm_set_transparent_bg"

///|
extern "c" fn wm_set_click_through(id : Int64, on : Int32) -> Int32 = "wm_set_click_through"

///|
#borrow(out_w, out_h)
extern "c" fn wm_size(
  id : Int64,
  out_w : Ref[Int32],
  out_h : Ref[Int32],
) -> Unit = "wm_size"

///|
extern "c" fn wm_event(id : Int64) -> Int32 = "wm_event"

///|
/// 键盘焦点在谁身上：0 本窗无焦点 / 1 绘制区 / 2 本窗内的原生子件（webview）
extern "c" fn wm_focus_owner(id : Int64) -> Int32 = "wm_focus_owner"

///|
/// 贴帧。`dx/dy/dw/dh` 是本帧脏区（窗口逻辑坐标；负值 = 整窗）——GTK/Win32
/// 据此把贴帧裁到条带，滚动帧少一整窗重贴；mac 的 Metal 上屏恒整帧，忽略。
#borrow(rgba)
extern "c" fn wm_present(
  id : Int64,
  rgba : FixedArray[Byte],
  width : Int32,
  height : Int32,
  dx : Int32,
  dy : Int32,
  dw : Int32,
  dh : Int32,
) -> Unit = "wm_present"

///|
extern "c" fn wm_close(id : Int64) -> Unit = "wm_close"

///|
extern "c" fn wm_pump() -> Unit = "wm_pump"

///|
extern "c" fn wm_wait(timeout_ms : Int32) -> Int32 = "wm_wait"

///|
extern "c" fn wm_wakeup() -> Unit = "wm_wakeup"

///|
extern "c" fn wm_now_ms() -> Int64 = "wm_now_ms"

///|
pub fn now_us() -> Int64 {
  wm_now_us()
}

///|
extern "c" fn wm_now_us() -> Int64 = "wm_now_us"

///|
extern "c" fn wm_vsync_supported() -> Int32 = "wm_vsync_supported"

///|
extern "c" fn wm_vsync_start() -> Int32 = "wm_vsync_start"

///|
extern "c" fn wm_vsync_stop() -> Unit = "wm_vsync_stop"

///|
extern "c" fn wm_vsync_take() -> Int32 = "wm_vsync_take"

///|
extern "c" fn wm_vsync_target_us() -> Int64 = "wm_vsync_target_us"

///|
extern "c" fn wm_display_hz() -> Int32 = "wm_display_hz"

///|
/// 本平台有没有显示器刷新回调通道（当前只有 mac 有）。
pub fn vsync_supported() -> Bool {
  wm_vsync_supported() == 1
}

///|
/// 开刷新回调。返回 false = 起不来，调用方回退定时器。
pub fn vsync_start() -> Bool {
  wm_vsync_start() == 1
}

///|
/// 关刷新回调：空闲时不占显示链路。
pub fn vsync_stop() -> Unit {
  wm_vsync_stop()
}

///|
/// 取唤醒位：这一拍有刷新回调落进来时为真。
pub fn vsync_take() -> Bool {
  wm_vsync_take() == 1
}

///|
/// 本帧目标上屏时刻（微秒，与 now_us 同轴）。
pub fn vsync_target_us() -> Int64 {
  wm_vsync_target_us()
}

///|
/// 刷新率（Hz）：读不到给 0。
pub fn display_hz() -> Int32 {
  wm_display_hz()
}

///|
extern "c" fn wm_local_date() -> Int64 = "wm_local_date"

///|
extern "c" fn wm_take_event(id : Int64) -> Int32 = "wm_take_event"

///|
extern "c" fn wm_pending_events(id : Int64) -> Int32 = "wm_pending_events"

///|
extern "c" fn wm_ev_keysym(id : Int64) -> Int32 = "wm_ev_keysym"

///|
extern "c" fn wm_ev_mods(id : Int64) -> Int32 = "wm_ev_mods"

///|
extern "c" fn wm_ev_x(id : Int64) -> Int32 = "wm_ev_x"

///|
extern "c" fn wm_ev_y(id : Int64) -> Int32 = "wm_ev_y"

///|
extern "c" fn wm_ev_button(id : Int64) -> Int32 = "wm_ev_button"

///|
extern "c" fn wm_ev_axis(id : Int64) -> Int32 = "wm_ev_axis"

///|
extern "c" fn wm_ev_button_f(id : Int64) -> Double = "wm_ev_button_f"

///|
extern "c" fn wm_ev_axis_f(id : Int64) -> Double = "wm_ev_axis_f"

///|
extern "c" fn wm_request_focus(id : Int64) -> Unit = "wm_request_focus"

///|
#borrow(text)
extern "c" fn wm_im_set_surrounding(
  id : Int64,
  text : Bytes,
  caret : Int32,
) -> Unit = "wm_im_set_surrounding"

///|
#borrow(out)
extern "c" fn wm_sys_color_scheme(out : Bytes, cap : Int32) -> Int32 = "wm_sys_color_scheme"

///|
#borrow(out)
extern "c" fn wm_sys_accent(out : Bytes, cap : Int32) -> Int32 = "wm_sys_accent"

///|
extern "c" fn wm_set_cursor(id : Int64, kind : Int32) -> Unit = "wm_set_cursor"

///|
extern "c" fn wm_im_set_cursor(
  id : Int64,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Unit = "wm_im_set_cursor"

///|
extern "c" fn wm_im_reset(id : Int64) -> Unit = "wm_im_reset"

///|
extern "c" fn wm_im_set_active(id : Int64, on : Int32) -> Unit = "wm_im_set_active"

///|
extern "c" fn wm_im_commit_len(id : Int64) -> Int32 = "wm_im_commit_len"

///|
extern "c" fn wm_im_commit_byte(id : Int64, index : Int32) -> Int32 = "wm_im_commit_byte"

///|
extern "c" fn wm_im_commit_done(id : Int64) -> Unit = "wm_im_commit_done"

///|
extern "c" fn wm_im_preedit_len(id : Int64) -> Int32 = "wm_im_preedit_len"

///|
extern "c" fn wm_im_preedit_byte(id : Int64, index : Int32) -> Int32 = "wm_im_preedit_byte"

///|
extern "c" fn wm_im_preedit_caret(id : Int64) -> Int32 = "wm_im_preedit_caret"

///|
extern "c" fn wm_im_preedit_active(id : Int64) -> Int32 = "wm_im_preedit_active"

///|
extern "c" fn wm_surface_new(
  window_id : Int64,
  kind : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Int64 = "wm_surface_new"

///|
extern "c" fn wm_surface_set_rect(
  id : Int64,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Unit = "wm_surface_set_rect"

///|
extern "c" fn wm_surface_close(id : Int64) -> Unit = "wm_surface_close"

///|
extern "c" fn wm_window_set_popup(
  id : Int64,
  owner : Int64,
  want_focus : Int32,
) -> Unit = "wm_window_set_popup"

///|
extern "c" fn wm_window_request_redraw(id : Int64) -> Unit = "wm_window_request_redraw"

///|
extern "c" fn wm_take_repaint_request(id : Int64) -> Int32 = "wm_take_repaint_request"

///|
extern "c" fn wm_l1_health(id : Int64) -> Int32 = "wm_l1_health"

///|
extern "c" fn wm_window_had_focus(id : Int64) -> Int32 = "wm_window_had_focus"

///|
extern "c" fn wm_window_move(id : Int64, x : Int32, y : Int32) -> Unit = "wm_window_move"

///|
extern "c" fn wm_window_set_size(id : Int64, w : Int32, h : Int32) -> Unit = "wm_window_set_size"

///|
/// 窗级设备缩放因子：1 逻辑单位折合的物理像素数（mac Retina 2.0、Windows
/// 125% 档 1.25、X11 无缩放档恒 1.0）。窗口尺寸账本统一逻辑单位后，帧位图
/// 分配与贴屏折算都从这里取倍率。
extern "c" fn wm_scale(id : Int64) -> Double = "wm_scale"

///|
extern "c" fn wm_window_set_fullscreen(id : Int64, on : Int32) -> Unit = "wm_window_set_fullscreen"

///|
extern "c" fn wm_window_toggle_fullscreen(id : Int64) -> Unit = "wm_window_toggle_fullscreen"

///|
extern "c" fn wm_window_set_maximized(id : Int64, on : Int32) -> Unit = "wm_window_set_maximized"

///|
extern "c" fn wm_window_is_maximized(id : Int64) -> Int32 = "wm_window_is_maximized"

///|
extern "c" fn wm_window_surface_count(id : Int64) -> Int32 = "wm_window_surface_count"

///|
#borrow(out_x, out_y)
extern "c" fn wm_window_origin(
  id : Int64,
  out_x : Ref[Int32],
  out_y : Ref[Int32],
) -> Unit = "wm_window_origin"

///|
extern "c" fn wm_hotkey_supported() -> Int32 = "wm_hotkey_supported"

///|
/// Windows 桩收 `vk`、X11 桩收 `keysym`（两套码的约定见 hotkey.mbt 头注），
/// 各分支自己挑，MoonBit 侧两个都传。
extern "c" fn wm_hotkey_register(
  mods : Int32,
  vk : Int32,
  keysym : Int32,
) -> Int32 = "wm_hotkey_register"

///|
extern "c" fn wm_hotkey_unregister(id : Int32) -> Unit = "wm_hotkey_unregister"

///|
extern "c" fn wm_hotkey_poll() -> Int32 = "wm_hotkey_poll"

///|
#borrow(title, text)
extern "c" fn wm_message_box(
  title : Bytes,
  text : Bytes,
  utype : Int32,
) -> Int32 = "wm_message_box"

///|
extern "c" fn wm_menu_bar_new() -> Int32 = "wm_menu_bar_new"

///|
#borrow(title)
extern "c" fn wm_menu_new_sub(parent : Int32, title : Bytes) -> Int32 = "wm_menu_new_sub"

///|
#borrow(label, acc)
extern "c" fn wm_menu_add_item(
  parent : Int32,
  label : Bytes,
  kind : Int32,
  role : Int32,
  acc : Bytes,
  checked : Int32,
) -> Int32 = "wm_menu_add_item"

///|
extern "c" fn wm_menu_apply(id : Int64, bar : Int32) -> Unit = "wm_menu_apply"

///|
extern "c" fn wm_menu_poll() -> Int32 = "wm_menu_poll"

///|
#borrow(px)
extern "c" fn wm_icon_from_bgra(
  px : FixedArray[Byte],
  w : Int32,
  h : Int32,
) -> Int32 = "wm_icon_from_bgra"

///|
#borrow(path)
extern "c" fn wm_icon_load_file(path : Bytes, size : Int32) -> Int32 = "wm_icon_load_file"

///|
#borrow(data)
extern "c" fn wm_icon_from_png(data : Bytes, len : Int32) -> Int32 = "wm_icon_from_png"

///|
extern "c" fn wm_icon_free(slot : Int32) -> Unit = "wm_icon_free"

///|
extern "c" fn wm_icon_alive() -> Int32 = "wm_icon_alive"

///|
#borrow(title)
extern "c" fn wm_set_title(id : Int64, title : Bytes) -> Unit = "wm_set_title"

///|
extern "c" fn wm_set_icon(id : Int64, icon_slot : Int32, which : Int32) -> Unit = "wm_set_icon"

///|
extern "c" fn wm_set_min_size(id : Int64, w : Int32, h : Int32) -> Unit = "wm_set_min_size"

///|
extern "c" fn wm_set_drag_rect(
  id : Int64,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Unit = "wm_set_drag_rect"

///|
extern "c" fn wm_set_borderless(id : Int64, on : Int32) -> Unit = "wm_set_borderless"

///|
#borrow(out_w, out_h)
extern "c" fn wm_get_min_size(
  id : Int64,
  out_w : Ref[Int32],
  out_h : Ref[Int32],
) -> Unit = "wm_get_min_size"

///|
#borrow(out_x, out_y, out_w, out_h)
extern "c" fn wm_get_drag_rect(
  id : Int64,
  out_x : Ref[Int32],
  out_y : Ref[Int32],
  out_w : Ref[Int32],
  out_h : Ref[Int32],
) -> Unit = "wm_get_drag_rect"

///|
extern "c" fn wm_is_borderless(id : Int64) -> Int32 = "wm_is_borderless"

///|
#borrow(out)
extern "c" fn wm_window_title(id : Int64, out : Bytes, cap : Int32) -> Int32 = "wm_window_title"

///|
extern "c" fn wm_tray_supported() -> Int32 = "wm_tray_supported"

///|
#borrow(tip)
extern "c" fn wm_tray_new(icon_slot : Int32, tip : Bytes) -> Int32 = "wm_tray_new"

///|
#borrow(tip)
extern "c" fn wm_tray_set_tooltip(slot : Int32, tip : Bytes) -> Unit = "wm_tray_set_tooltip"

///|
extern "c" fn wm_tray_set_icon(slot : Int32, icon_slot : Int32) -> Unit = "wm_tray_set_icon"

///|
extern "c" fn wm_tray_set_icon_template(
  slot : Int32,
  icon_slot : Int32,
) -> Unit = "wm_tray_set_icon_template"

///|
extern "c" fn wm_tray_set_menu(slot : Int32, menu_handle : Int32) -> Unit = "wm_tray_set_menu"

///|
extern "c" fn wm_tray_popup(slot : Int32) -> Int32 = "wm_tray_popup"

///|
extern "c" fn wm_tray_remove(slot : Int32) -> Unit = "wm_tray_remove"

///|
#borrow(out_slot, out_kind)
extern "c" fn wm_tray_poll(
  out_slot : Ref[Int32],
  out_kind : Ref[Int32],
) -> Int32 = "wm_tray_poll"

///|
extern "c" fn wm_tray_count() -> Int32 = "wm_tray_count"

///|
#borrow(out)
extern "c" fn wm_tray_tooltip(slot : Int32, out : Bytes, cap : Int32) -> Int32 = "wm_tray_tooltip"

///|
extern "c" fn wm_dragdnd_supported() -> Int32 = "wm_dragdnd_supported"

///|
extern "c" fn wm_dragdnd_enable(id : Int64) -> Int32 = "wm_dragdnd_enable"

///|
extern "c" fn wm_dragdnd_disable(id : Int64) -> Unit = "wm_dragdnd_disable"

///|
#borrow(out_slot, out_kind, out_x, out_y)
extern "c" fn wm_dragdnd_poll(
  out_slot : Ref[Int32],
  out_kind : Ref[Int32],
  out_x : Ref[Int32],
  out_y : Ref[Int32],
) -> Int32 = "wm_dragdnd_poll"

///|
#borrow(out)
extern "c" fn wm_dragdnd_payload(out : Bytes, cap : Int32) -> Int32 = "wm_dragdnd_payload"

///|
extern "c" fn wm_dragdnd_set_effect(id : Int64, effect : Int32) -> Unit = "wm_dragdnd_set_effect"

///|
extern "c" fn wm_dragdnd_effect(id : Int64) -> Int32 = "wm_dragdnd_effect"

///|
extern "c" fn wm_dragdnd_count() -> Int32 = "wm_dragdnd_count"

///|
#borrow(payload, out_effect)
extern "c" fn wm_dragdnd_send(
  id : Int64,
  payload : Bytes,
  len : Int32,
  allowed : Int32,
  out_effect : Ref[Int32],
) -> Int32 = "wm_dragdnd_send"

///|
extern "c" fn wm_menu_popup_new() -> Int32 = "wm_menu_popup_new"

///|
extern "c" fn wm_notify_supported() -> Int32 = "wm_notify_supported"

///|
#borrow(title, text)
extern "c" fn wm_notify_send(
  icon_slot : Int32,
  title : Bytes,
  text : Bytes,
  kind : Int32,
  urgent : Int32,
) -> Int32 = "wm_notify_send"

///|
#borrow(title, text)
extern "c" fn wm_notify_update(
  slot : Int32,
  title : Bytes,
  text : Bytes,
  kind : Int32,
  urgent : Int32,
) -> Int32 = "wm_notify_update"

///|
extern "c" fn wm_notify_close(slot : Int32) -> Unit = "wm_notify_close"

///|
extern "c" fn wm_inst_supported() -> Int32 = "wm_inst_supported"

///|
#borrow(slug)
extern "c" fn wm_inst_listen(slug : Bytes) -> Int32 = "wm_inst_listen"

///|
#borrow(slug, data)
extern "c" fn wm_inst_wake(slug : Bytes, data : Bytes, len : Int32) -> Int32 = "wm_inst_wake"

///|
extern "c" fn wm_inst_poll() -> Int32 = "wm_inst_poll"

///|
#borrow(out)
extern "c" fn wm_inst_take(out : Bytes, cap : Int32) -> Int32 = "wm_inst_take"

///|
extern "c" fn wm_inst_last_errno() -> Int32 = "wm_inst_last_errno"

///|
extern "c" fn wm_inst_release() -> Unit = "wm_inst_release"

///|
extern "c" fn wm_notify_count() -> Int32 = "wm_notify_count"

///|
#borrow(out)
extern "c" fn wm_notify_title(slot : Int32, out : Bytes, cap : Int32) -> Int32 = "wm_notify_title"

///|
/// 任务栏进度后端可用性（§6.3）：Windows 恒 1（COM 起不来才 0），
/// 其余平台 0。
extern "c" fn wm_taskbar_supported() -> Int32 = "wm_taskbar_supported"

///|
/// 设任务栏按钮进度：`value`/`total` 原样透传（Win32 侧 ULONGLONG）。
/// 返回 1 成功；后端不可用 / 窗口句柄无效给 0。
extern "c" fn wm_taskbar_set_progress(
  id : Int64,
  value : Int64,
  total : Int64,
) -> Int32 = "wm_taskbar_set_progress"

///|
/// 设任务栏按钮状态：`state` 编号见 taskbar.mbt 的 `taskbar_state_id`
/// （0 无进度 / 1 正常 / 2 错误 / 3 暂停 / 4 不确定）。返回 1 成功。
extern "c" fn wm_taskbar_set_state(id : Int64, state : Int32) -> Int32 = "wm_taskbar_set_state"

///|
/// 实现在 win_gui.c（该文件带 GUI 子系统链接 pragma）：由 `init_backend()`
/// 引用，保证那份归档成员被链接器抽取、pragma 才会生效——纯 pragma 的 TU
/// 没有符号引用就会被整体忽略。返回值无意义，只作「被引用」的锚点。
extern "c" fn wm_win_gui_marker() -> Int32 = "wm_win_gui_marker"
