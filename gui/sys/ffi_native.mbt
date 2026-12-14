// FFI 声明（仅 native 目标编译；js 目标的同名降级见 ffi_js.mbt）。
// web 交付端批 0：extern "c" 在 js 后端是硬错误（E4156），按目标分流——
// 声明与 #borrow 属性整体挪本文件，js 侧安全值降级见 ffi_js.mbt；包装逻辑留在原文件。

///|
#borrow(ok)
extern "c" fn ffi_sys_exe_path(ok : Ref[Int32]) -> Bytes = "sys_exe_path"

///|
#borrow(app_id, ok)
extern "c" fn ffi_sys_autostart_get(app_id : Bytes, ok : Ref[Int32]) -> Bytes = "sys_autostart_get"

///|
#borrow(app_id, value, ok)
extern "c" fn ffi_sys_autostart_set(
  app_id : Bytes,
  value : Bytes,
  ok : Ref[Int32],
) -> Int32 = "sys_autostart_set"

///|
#borrow(app_id, ok)
extern "c" fn ffi_sys_autostart_remove(
  app_id : Bytes,
  ok : Ref[Int32],
) -> Int32 = "sys_autostart_remove"

///|
#borrow(ok)
extern "c" fn ffi_clipboard_get_text(ok : Ref[Int32]) -> Bytes = "sys_clipboard_get_text"

///|
#borrow(text)
extern "c" fn ffi_clipboard_set_text(text : Bytes) -> Int32 = "sys_clipboard_set_text"

///|
extern "c" fn ffi_clipboard_gtk_available() -> Int32 = "sys_clipboard_gtk_available"

///|
#borrow(ok)
extern "c" fn ffi_clipboard_gtk_get_text(ok : Ref[Int32]) -> Bytes = "sys_clipboard_gtk_get_text"

///|
#borrow(text)
extern "c" fn ffi_clipboard_gtk_set_text(text : Bytes) -> Int32 = "sys_clipboard_gtk_set_text"

///|
extern "c" fn ffi_file_open_dialog_new() -> Int64 = "wm_file_open_dialog_new"

///|
extern "c" fn ffi_file_save_dialog_new() -> Int64 = "wm_file_save_dialog_new"

///|
extern "c" fn ffi_file_dialog_set_options(id : Int64, options : Int32) -> Unit = "wm_file_dialog_set_options"

///|
#borrow(filters)
extern "c" fn ffi_file_dialog_set_filters(id : Int64, filters : Bytes) -> Unit = "wm_file_dialog_set_filters"

///|
#borrow(folder)
extern "c" fn ffi_file_dialog_set_folder(id : Int64, folder : Bytes) -> Unit = "wm_file_dialog_set_folder"

///|
#borrow(filename)
extern "c" fn ffi_file_dialog_set_filename(
  id : Int64,
  filename : Bytes,
) -> Unit = "wm_file_dialog_set_filename"

///|
extern "c" fn ffi_file_dialog_run_for_window(
  id : Int64,
  parent : Int64,
) -> Int32 = "wm_file_dialog_run_for_window"

///|
extern "c" fn ffi_file_dialog_get_result(id : Int64) -> Bytes = "wm_file_dialog_get_result"

///|
extern "c" fn ffi_file_dialog_destroy(id : Int64) -> Unit = "wm_file_dialog_destroy"

///|
#borrow(path, ok)
extern "c" fn ffi_sys_list_dir(path : Bytes, ok : Ref[Int32]) -> Bytes = "sys_list_dir"

///|
#borrow(name, value, ok)
extern "c" fn ffi_sys_set_env(
  name : Bytes,
  value : Bytes,
  overwrite : Int32,
  ok : Ref[Int32],
) -> Int32 = "sys_setenv"

///|
#borrow(name, ok)
extern "c" fn ffi_sys_unset_env(name : Bytes, ok : Ref[Int32]) -> Int32 = "sys_unsetenv"

///|
#borrow(path, ok)
extern "c" fn ffi_sys_read_text_file(path : Bytes, ok : Ref[Int32]) -> Bytes = "sys_read_text_file"

///|
#borrow(path, ok)
extern "c" fn ffi_sys_remove_file(path : Bytes, ok : Ref[Int32]) -> Int32 = "sys_remove_file"

///|
#borrow(path)
extern "c" fn ffi_sys_make_dirs(path : Bytes) -> Int32 = "sys_make_dirs"

///|
extern "c" fn ffi_sys_platform() -> Int32 = "sys_platform"

///|
#borrow(path)
extern "c" fn ffi_sys_path_exists(path : Bytes) -> Int32 = "sys_path_exists"

///|
#borrow(name, ok)
extern "c" fn ffi_sys_getenv(name : Bytes, ok : Ref[Int32]) -> Bytes = "sys_getenv"

///|
#borrow(path, data, ok)
extern "c" fn ffi_sys_write_text_file(
  path : Bytes,
  data : Bytes,
  ok : Ref[Int32],
) -> Int32 = "sys_write_text_file"

///|
extern "c" fn ffi_sys_idle_supported() -> Int32 = "sys_idle_supported"

///|
#borrow(ok)
extern "c" fn ffi_sys_idle_seconds_ms(ok : Ref[Int32]) -> Int64 = "sys_idle_seconds_ms"

///|
#borrow(units)
extern "c" fn ffi_inject_text(units : Bytes, len : Int32) -> Int32 = "sys_inject_text"

///|
extern "c" fn ffi_inject_available() -> Int32 = "sys_inject_available"

///|
#borrow(key)
extern "c" fn ffi_inject_key(key : Int32, mods : Int32, cp : Int32) -> Int32 = "sys_inject_key"

///|
#borrow(file, arg)
extern "c" fn ffi_sys_spawn_detached(file : Bytes, arg : Bytes) -> Int32 = "sys_spawn_detached"

///|
#borrow(ok)
extern "c" fn ffi_sys_getcwd(ok : Ref[Int32]) -> Bytes = "sys_getcwd"

///|
#borrow(ok)
extern "c" fn ffi_sys_exe_dir(ok : Ref[Int32]) -> Bytes = "sys_exe_dir"

///|
#borrow(target, ok)
extern "c" fn ffi_shell_open(target : Bytes, ok : Ref[Int32]) -> Int32 = "sys_shell_open"

///|
#borrow(path, ok)
extern "c" fn ffi_shell_reveal(path : Bytes, ok : Ref[Int32]) -> Int32 = "sys_shell_reveal"

///|
#borrow(app, path, ok)
extern "c" fn ffi_shell_open_with(
  app : Bytes,
  path : Bytes,
  ok : Ref[Int32],
) -> Int32 = "sys_shell_open_with"

///|
#borrow(ok)
extern "c" fn ffi_mon_mac(ok : Ref[Int32]) -> Bytes = "sys_mon_mac"

///|
#borrow(ok)
extern "c" fn ffi_mon_win(ok : Ref[Int32]) -> Bytes = "sys_mon_win"

///|
#borrow(ok)
extern "c" fn ffi_netif_list(ok : Ref[Int32]) -> Bytes = "sys_netif_list"

///|
#borrow(ramp, ok)
extern "c" fn ffi_nl_set_ramp(ramp : Bytes, ok : Ref[Int32]) -> Unit = "sys_nl_set_ramp"

///|
#borrow(ok)
extern "c" fn ffi_screen_tint_apply(percent : Int32, ok : Ref[Int32]) -> Unit = "wm_screen_tint_apply"

///|
#borrow(ok)
extern "c" fn ffi_permission_probe(kind : Int32, ok : Ref[Int32]) -> Int32 = "wm_permission_probe"

///|
extern "c" fn ffi_permission_request(kind : Int32) -> Unit = "wm_permission_request"

///|
#borrow(ok)
extern "c" fn ffi_pp_current_guid(ok : Ref[Int32]) -> Bytes = "sys_pp_current_guid"

///|
#borrow(guid, ok)
extern "c" fn ffi_pp_set(guid : Bytes, ok : Ref[Int32]) -> Int32 = "sys_pp_set"

///|
#borrow(ok)
extern "c" fn ffi_prt_list(ok : Ref[Int32]) -> Bytes = "sys_prt_list"

///|
#borrow(ok)
extern "c" fn ffi_prt_default(ok : Ref[Int32]) -> Bytes = "sys_prt_default"

///|
#borrow(path, ok)
extern "c" fn ffi_shell_print(path : Bytes, ok : Ref[Int32]) -> Int32 = "sys_shell_print"

///|
#borrow(file, args, cwd, out_path, err_path, env)
extern "c" fn ffi_proc_spawn(
  file : Bytes,
  args : Bytes,
  cwd : Bytes,
  out_path : Bytes,
  err_path : Bytes,
  env : Bytes,
) -> Int32 = "sys_proc_spawn"

///|
#borrow(status, code)
extern "c" fn ffi_proc_wait(
  pid : Int32,
  timeout_ms : Int32,
  status : Ref[Int32],
  code : Ref[Int32],
) -> Int32 = "sys_proc_wait"

///|
extern "c" fn ffi_proc_getpid() -> Int32 = "sys_proc_getpid"

///|
extern "c" fn ffi_sys_sleep_ms(ms : Int32) -> Unit = "sys_sleep_ms"

///|
extern "c" fn ffi_sys_pr_signal(pid : Int32, sig : Int32) -> Int32 = "sys_pr_signal"

///|
#borrow(path, ok)
extern "c" fn ffi_rf_file_mtime(path : Bytes, ok : Ref[Int32]) -> Int64 = "sys_file_mtime"

///|
#borrow(subkey, value, ok)
extern "c" fn ffi_reg_sz(
  subkey : Bytes,
  value : Bytes,
  ok : Ref[Int32],
) -> Bytes = "sys_reg_sz"

///|
#borrow(ok)
extern "c" fn ffi_wmi_machine(ok : Ref[Int32]) -> Bytes = "sys_wmi_machine"

///|
#borrow(total_kb, avail_kb, ok)
extern "c" fn ffi_memory_kb(
  total_kb : Ref[Int64],
  avail_kb : Ref[Int64],
  ok : Ref[Int32],
) -> Int32 = "sys_memory_kb"

///|
extern "c" fn ffi_uptime_seconds() -> Double = "sys_uptime_seconds"

///|
#borrow(ok)
extern "c" fn ffi_vol_get(ok : Ref[Int32]) -> Bytes = "sys_vol_get"

///|
#borrow(ok)
extern "c" fn ffi_vol_write(
  mode : Int32,
  value : Int32,
  ok : Ref[Int32],
) -> Int32 = "sys_vol_write"

///|
#borrow(ok)
extern "c" fn ffi_wallpaper_get(ok : Ref[Int32]) -> Bytes = "sys_wallpaper_get"

///|
#borrow(path, ok)
extern "c" fn ffi_wallpaper_set(path : Bytes, ok : Ref[Int32]) -> Int32 = "sys_wallpaper_set"

///|
#borrow(ok)
extern "c" fn ffi_win_list(ok : Ref[Int32]) -> Bytes = "sys_win_list"

///|
#borrow(ok)
extern "c" fn ffi_host_name(ok : Ref[Int32]) -> Bytes = "sys_host_name"

///|
#borrow(id_or_title, ok)
extern "c" fn ffi_win_activate(id_or_title : Bytes, ok : Ref[Int32]) -> Int32 = "sys_win_activate"

///|
#borrow(title, ok)
extern "c" fn ffi_win_close(title : Bytes, ok : Ref[Int32]) -> Int32 = "sys_win_close"
