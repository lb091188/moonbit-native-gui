// GPU 呈现档（L1）的诊断读数：C 侧进程级探测一次，结论与回退原因如实带出。

///|
extern "c" fn wm_l1_gpu_status() -> Bytes = "wm_l1_gpu_status"

///|
/// 呈现档读数：GPU 呈现档已剥离，恒为 CPU 光栅贴帧的说明文本。
/// 保留该函数供 PROF 与示例页展示，不再表示可切换的呈现后端。
pub fn gpu_present_status() -> String {
  @utf8.decode_lossy(wm_l1_gpu_status())
}

///|
extern "c" fn wm_window_present_status(id : Int64) -> Bytes = "wm_window_present_status"

///|
/// 每窗呈现档实时读数：GPU 呈现档已剥离，所有窗恒为「cpu」。
/// 保留该函数供 PROF tier 行与示例页展示。
pub fn Window::present_status(self : Window) -> String {
  @utf8.decode_lossy(wm_window_present_status(self.id))
}
