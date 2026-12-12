// 呈现稳定性探针：开一扇窗、挂内容、显示，全程不投输入，600ms 后读呈现
// 档读数。GPU 呈现档已剥离，所有窗恒走 CPU 光栅；判据是「窗口存活且
// 读数非空」——真正的像素回归由视觉脚本（visual_smoke / visual_headless）
// 负责，这里只守窗口与呈现通道不进入异常态。
// 跑法：moon run experiment/frame_probe

///|
fn main {
  let status : Ref[String] = Ref("")
  let mounted = @ui.mount_window(
    [@ui.text("frame probe")],
    title="frame-probe",
    width=420,
    height=260,
    handle=fn(a : @widget.WindowHost) {
      let _ = a.timer(600, fn() {
        status.val = a.window().present_status()
        println("FRAMEPROBE status=\{status.val}")
        println(
          "FRAMEPROBE VERDICT " +
          (if status.val.length() > 0 { "PASS" } else { "FAIL 无读数" }),
        )
        a.quit()
      })
    },
  )
  match mounted {
    None => println("FRAMEPROBE SKIP (无显示服务)")
    Some(host) => {
      host.run()
      println("FRAMEPROBE DONE status=\{status.val}")
    }
  }
}
