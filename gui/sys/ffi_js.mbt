// js 目标的 FFI 同名降级（仅 js 目标编译）：能力不存在的环境一律安全值，
// 调用方按既有 ok 标志 / 空句柄判定自然降级，不崩。未使用参数带 _ 前缀。

///|
fn ffi_sys_exe_path(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_sys_autostart_get(_app_id : Bytes, ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_sys_autostart_set(
  _app_id : Bytes,
  _value : Bytes,
  ok : Ref[Int32],
) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_sys_autostart_remove(_app_id : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_clipboard_get_text(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_clipboard_set_text(_text : Bytes) -> Int32 {
  0
}

///|
fn ffi_clipboard_gtk_available() -> Int32 {
  0
}

///|
fn ffi_clipboard_gtk_get_text(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_clipboard_gtk_set_text(_text : Bytes) -> Int32 {
  0
}

///|
fn ffi_file_open_dialog_new() -> Int64 {
  0
}

///|
fn ffi_file_save_dialog_new() -> Int64 {
  0
}

///|
fn ffi_file_dialog_set_options(_id : Int64, _options : Int32) -> Unit {
  ()
}

///|
fn ffi_file_dialog_set_filters(_id : Int64, _filters : Bytes) -> Unit {
  ()
}

///|
fn ffi_file_dialog_set_folder(_id : Int64, _folder : Bytes) -> Unit {
  ()
}

///|
fn ffi_file_dialog_set_filename(_id : Int64, _filename : Bytes) -> Unit {
  ()
}

///|
fn ffi_file_dialog_run_for_window(_id : Int64, _parent : Int64) -> Int32 {
  0
}

///|
fn ffi_file_dialog_get_result(_id : Int64) -> Bytes {
  b""
}

///|
fn ffi_file_dialog_destroy(_id : Int64) -> Unit {
  ()
}

///|
fn ffi_sys_list_dir(_path : Bytes, ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_sys_set_env(
  _name : Bytes,
  _value : Bytes,
  _overwrite : Int32,
  ok : Ref[Int32],
) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_sys_unset_env(_name : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_sys_read_text_file(_path : Bytes, ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_sys_remove_file(_path : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_sys_make_dirs(_path : Bytes) -> Int32 {
  0
}

///|
fn ffi_sys_platform() -> Int32 {
  0
}

///|
fn ffi_sys_path_exists(_path : Bytes) -> Int32 {
  0
}

///|
fn ffi_sys_getenv(_name : Bytes, ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_sys_write_text_file(
  _path : Bytes,
  _data : Bytes,
  ok : Ref[Int32],
) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_sys_idle_supported() -> Int32 {
  0
}

///|
fn ffi_sys_idle_seconds_ms(ok : Ref[Int32]) -> Int64 {
  ok.val = 0
  0
}

///|
fn ffi_inject_text(_units : Bytes, _len : Int32) -> Int32 {
  0
}

///|
fn ffi_inject_available() -> Int32 {
  0
}

///|
fn ffi_inject_key(_key : Int32, _mods : Int32, _cp : Int32) -> Int32 {
  0
}

///|
fn ffi_sys_spawn_detached(_file : Bytes, _arg : Bytes) -> Int32 {
  0
}

///|
fn ffi_sys_getcwd(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_sys_exe_dir(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_shell_open(_target : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_shell_reveal(_path : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_shell_open_with(_app : Bytes, _path : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_mon_mac(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_mon_win(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_netif_list(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_nl_set_ramp(_ramp : Bytes, ok : Ref[Int32]) -> Unit {
  ok.val = 0
  ()
}

///|
fn ffi_screen_tint_apply(_percent : Int32, ok : Ref[Int32]) -> Unit {
  ok.val = 0
  ()
}

///|
fn ffi_permission_probe(_kind : Int32, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_permission_request(_kind : Int32) -> Unit {
  ()
}

///|
fn ffi_pp_current_guid(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_pp_set(_guid : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_prt_list(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_prt_default(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_shell_print(_path : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_proc_spawn(
  _file : Bytes,
  _args : Bytes,
  _cwd : Bytes,
  _out_path : Bytes,
  _err_path : Bytes,
  _env : Bytes,
) -> Int32 {
  0
}

///|
fn ffi_proc_wait(
  _pid : Int32,
  _timeout_ms : Int32,
  status : Ref[Int32],
  code : Ref[Int32],
) -> Int32 {
  status.val = 0
  code.val = 0
  0
}

///|
fn ffi_proc_getpid() -> Int32 {
  0
}

///|
fn ffi_sys_sleep_ms(_ms : Int32) -> Unit {
  ()
}

///|
fn ffi_sys_pr_signal(_pid : Int32, _sig : Int32) -> Int32 {
  0
}

///|
fn ffi_rf_file_mtime(_path : Bytes, ok : Ref[Int32]) -> Int64 {
  ok.val = 0
  0
}

///|
fn ffi_reg_sz(_subkey : Bytes, _value : Bytes, ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_wmi_machine(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_memory_kb(
  total_kb : Ref[Int64],
  avail_kb : Ref[Int64],
  ok : Ref[Int32],
) -> Int32 {
  total_kb.val = 0
  avail_kb.val = 0
  ok.val = 0
  0
}

///|
fn ffi_uptime_seconds() -> Double {
  0.0
}

///|
fn ffi_vol_get(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_vol_write(_mode : Int32, _value : Int32, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_wallpaper_get(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_wallpaper_set(_path : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_win_list(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_host_name(ok : Ref[Int32]) -> Bytes {
  ok.val = 0
  b""
}

///|
fn ffi_win_activate(_id_or_title : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}

///|
fn ffi_win_close(_title : Bytes, ok : Ref[Int32]) -> Int32 {
  ok.val = 0
  0
}
