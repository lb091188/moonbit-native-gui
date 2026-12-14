// js 目标的 shell 能力补位（仅 js 目标编译）：定义住 dbus 族文件的三个函数在
// web 端的降级形态——js 下没有托盘 / AT-SPI / 退出信号，调用方按安全值降级不崩。

///|
/// js 下无托盘，清托盘为空操作。
pub fn remove_all_trays() -> Unit {
  ()
}

///|
/// js 下无 AT-SPI 桥，读屏推送空操作（web 端走 DOM 的 ARIA 语义）。
pub fn atspi_tick() -> Unit {
  ()
}

///|
/// js 下无进程退出信号，页面生命周期归浏览器，恒返回「未请求退出」。
pub fn quit_requested() -> Bool {
  false
}

///|
/// js 下无单实例套接字通道，恒「未装备」——mount_window 不排唤起泵。
pub fn instance_armed() -> Bool {
  false
}

///|
/// js 下无唤起队列可抽，恒返回「本拍无件」。
pub fn dispatch_instance_wake() -> Bool {
  false
}
