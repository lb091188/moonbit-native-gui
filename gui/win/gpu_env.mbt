// GPU 档环境闸：虚拟化 / 虚拟显卡 / 软渲染的判据只在 native-env 留一份，
// 首个窗口挂载前把结论交给窗口层 C 桩（`wm_gpu_env_gate`），C 侧不再自己判。
// 窗口层的内联判定保留为「库未接入」时的兜底，真机复验后可删。

///|
extern "c" fn wm_gpu_env_gate(verdict : Int32) -> Unit = "wm_gpu_env_gate"

///|
let g_gpu_env_gate_installed : Ref[Bool] = Ref(false)

///|
/// 把 native-env 的 GPU 档判定交给窗口层（进程内只做一次）。
/// 口径：Hardware 放行；Virtual / Software / GpuNone 一律关档。
pub fn gpu_env_gate_install() -> Unit {
  if g_gpu_env_gate_installed.val {
    return
  }
  g_gpu_env_gate_installed.val = true
  let verdict = match @env.gpu_tier() {
    @env.Hardware => 1
    _ => 0
  }
  wm_gpu_env_gate(verdict)
}
