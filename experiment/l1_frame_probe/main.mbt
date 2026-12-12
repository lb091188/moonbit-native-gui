// L1 首帧探针（mac/win 通用）：开一扇窗、挂内容、显示，**全程不投任何输入**，
// 600ms 后读呈现档健康读数。判据不是「肉眼有内容」（mac 截图要屏幕录制权限，
// 自动化跑不通），而是「不会停在挂了却 present 一直失败」这个坏状态：
//   0 = 未挂 GPU 档（CPU 贴帧，有内容）
//   1 = 已挂且最近一次 present 正常
//   2 = 已回退（dead，摘了 Metal 层走 CPU）
// 三态都算通过；真机反复开窗时只要不出现「健康但空白」，这一族就收口了。
//
// 跑法：moon run experiment/l1_frame_probe（可外部循环十次）

///|
fn main {
  let health : Ref[Int32] = Ref(-1)
  let mounted = @ui.mount_window(
    [@ui.text("L1 frame probe")],
    title="l1-frame-probe",
    width=420,
    height=260,
    handle=fn(a : @widget.WindowHost) {
      // 600ms：足够 arm_first_paint_retries 三拍（30/120/400）与平台显示完成
      let _ = a.timer(600, fn() {
        let h = a.window().l1_health()
        health.val = h
        println("L1PROBE health=\{h}")
        a.quit()
      })
    },
  )
  match mounted {
    None => println("L1PROBE SKIP (无显示服务)")
    Some(host) => {
      host.run()
      println("L1PROBE DONE health=\{health.val}")
    }
  }
}
