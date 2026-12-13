// 工具侧进程原语（标准头 C，无 GUI 依赖）。
// 与 gui/sys 的 pr_* 同职责但只保留 dev 循环要的那几口：跑构建命令、起应用、
// 探活/杀、毫秒节拍。stdout/stderr 一律进文件或继承终端，不做捕获解析。
// 参数走 `\0` 分隔的 blob（C 侧不解析引号与空格）。

///|
#borrow(file, blob, env_blob)
extern "c" fn ffi_run_wait(
  file : Bytes,
  blob : Bytes,
  blob_len : Int32,
  env_blob : Bytes,
  env_blob_len : Int32,
  timeout_ms : Int32,
) -> Int32 = "mngpr_run_wait"

///|
#borrow(file, blob, out_path, env_blob)
extern "c" fn ffi_spawn(
  file : Bytes,
  blob : Bytes,
  blob_len : Int32,
  out_path : Bytes,
  env_blob : Bytes,
  env_len : Int32,
) -> Int32 = "mngpr_spawn"

///|
#borrow(file, blob, out_path, env_blob)
extern "c" fn ffi_spawn_wait(
  file : Bytes,
  blob : Bytes,
  blob_len : Int32,
  out_path : Bytes,
  env_blob : Bytes,
  env_len : Int32,
  timeout_ms : Int32,
) -> Int32 = "mngpr_spawn_wait"

///|
extern "c" fn ffi_alive(pid : Int32) -> Int32 = "mngpr_alive"

///|
extern "c" fn ffi_kill(pid : Int32) -> Int32 = "mngpr_kill"

///|
extern "c" fn ffi_sleep_ms(ms : Int32) -> Unit = "mngpr_sleep_ms"

///|
extern "c" fn ffi_last_errno() -> Int32 = "mngpr_last_errno"

///|
fn args_blob(args : Array[String]) -> Bytes {
  let buf = StringBuilder()
  for a in args {
    buf.write_string(a)
    buf.write_char('\u{0}')
  }
  @utf8.encode(buf.to_string())
}

///|
/// 环境注入项 → `\0` 分隔 blob，条目形态 `KEY=VALUE`。
fn env_blob(env : Array[(String, String)]) -> Bytes {
  let buf = StringBuilder()
  for kv in env {
    buf.write_string(kv.0)
    buf.write_char('=')
    buf.write_string(kv.1)
    buf.write_char('\u{0}')
  }
  @utf8.encode(buf.to_string())
}

///|
fn errno_msg() -> String {
  "errno=\{ffi_last_errno()}"
}

///|
/// 运行命令并等它结束（stdio 继承调用方）；返回退出码。
/// 超时先 SIGTERM 再 SIGKILL（子进程成组），返回 Err。
pub fn run_wait(
  file : String,
  args : Array[String],
  timeout_ms : Int32,
  env~ : Array[(String, String)] = [],
) -> Result[Int32, String] {
  let blob = args_blob(args)
  let envb = env_blob(env)
  let rc = ffi_run_wait(
    @utf8.encode(file),
    blob,
    blob.length(),
    envb,
    envb.length(),
    timeout_ms,
  )
  if rc == -2 {
    Err(file + " 超时（\{timeout_ms}ms）")
  } else if rc < 0 {
    Err(file + " 起不来（" + errno_msg() + "）")
  } else {
    Ok(rc)
  }
}

///|
/// 起一个后台进程，stdout/stderr 追加到 `out_path`；返回 pid。
/// `env` 注入子进程环境（KEY=VALUE 覆盖同名；其余继承本进程）。
pub fn spawn(
  file : String,
  args : Array[String],
  out_path : String,
  env~ : Array[(String, String)] = [],
) -> Result[Int32, String] {
  let blob = args_blob(args)
  let envb = env_blob(env)
  let pid = ffi_spawn(
    @utf8.encode(file),
    blob,
    blob.length(),
    @utf8.encode(out_path),
    envb,
    envb.length(),
  )
  if pid <= 0 {
    Err(file + " 起不来（" + errno_msg() + "）")
  } else {
    Ok(pid)
  }
}

///|
/// 起一个子进程（stdout/stderr 追加到 `out_path`）并等它结束，返回退出码
/// （信号终止为 128+信号号）。超时先 TERM 后 KILL 整组，返回 Err。
/// `env` 注入子进程环境，同 [spawn]。
pub fn spawn_wait(
  file : String,
  args : Array[String],
  out_path : String,
  timeout_ms : Int32,
  env~ : Array[(String, String)] = [],
) -> Result[Int32, String] {
  let blob = args_blob(args)
  let envb = env_blob(env)
  let rc = ffi_spawn_wait(
    @utf8.encode(file),
    blob,
    blob.length(),
    @utf8.encode(out_path),
    envb,
    envb.length(),
    timeout_ms,
  )
  if rc == -2 {
    Err(file + " 超时（\{timeout_ms}ms）")
  } else if rc < 0 {
    Err(file + " 起不来（" + errno_msg() + "）")
  } else {
    Ok(rc)
  }
}

///|
/// 进程是否还活着（僵尸按已死算，顺带收尸）。
pub fn alive(pid : Int32) -> Bool {
  ffi_alive(pid) == 1
}

///|
/// 请求终止（先整组再单进程的 SIGTERM）。
pub fn kill(pid : Int32) -> Bool {
  ffi_kill(pid) == 1
}

///|
extern "c" fn ffi_watch(pid : Int32) -> Unit = "mngpr_watch"

///|
/// 看守一个子进程：本进程收到 SIGINT/SIGTERM 时把它（整组）带走再退出。
/// 重复调用换目标（COLD 重启后对新 pid 再调）。Windows 上是空实现。
pub fn watch(pid : Int32) -> Unit {
  ffi_watch(pid)
}

///|
extern "c" fn ffi_ui_lang() -> Int32 = "mngpr_ui_lang"

///|
/// 系统 UI 语言主 ID（Windows：GetUserDefaultUILanguage 的 PRIMARYLANGID，
/// 0x04 = 中文）；POSIX 无此口恒返回 0（未知），调用方走缺省。
pub fn ui_lang() -> Int32 {
  ffi_ui_lang()
}

///|
/// 毫秒节拍。
pub fn sleep_ms(ms : Int32) -> Unit {
  ffi_sleep_ms(ms)
}

///|
#borrow(out)
extern "c" fn ffi_read_stdin(out : Bytes, cap : Int32) -> Int32 = "mngpr_read_stdin"

///|
#borrow(data)
extern "c" fn ffi_write_stdout(data : Bytes, len : Int32) -> Int32 = "mngpr_write_stdout"

///|
/// 从 stdin 读一段（阻塞）；0 = EOF，<0 = 出错。LSP 报文循环用。
pub fn read_stdin(out : Bytes, cap : Int32) -> Int32 {
  ffi_read_stdin(out, cap)
}

///|
/// 写一段到 stdout（全量写出返回 len，否则返回实际字节数）。
pub fn write_stdout(data : Bytes, len : Int32) -> Int32 {
  ffi_write_stdout(data, len)
}

///|
#borrow(out)
extern "c" fn ffi_self_path(out : Bytes, cap : Int32) -> Int32 = "mngpr_self_path"

///|
/// 本进程可执行文件全路径。argv[0] 是 shell 敲进去的名字（裸 `mng` 无目录），
/// 找兄弟可执行文件（mng→mngui）必须用真实路径。
pub fn self_path() -> String? {
  let buf = Bytes::make(1024, 0)
  let n = ffi_self_path(buf, 1024)
  if n <= 0 {
    None
  } else {
    Some(@utf8.decode(buf[0:n].to_owned()) catch { _ => "" })
  }
}
