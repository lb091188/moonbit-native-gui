// hello 页面 native 无头帧（web 对比基准）：挂载面与 webgen 入口一致
// （hello 页 + 图标验证页），800×600 视口。
fn main {
  let page = @ui.col(
    [
      @pages.hello(),
      @pages.icon_probe_page(),
    ],
    row_gap=16.0,
    width=800.0,
  )
  let t = @uitest.mount(page, 800.0, 600.0)
  t.frame()
  let dir = match @env.get_env_var("VISUAL_OUT") {
    Some(d) if d.length() > 0 => d
    _ => "/tmp"
  }
  let ok = t.shot(dir + "/hello-native.png")
  println("HELLO-VISUAL " + (if ok { "OK " + dir + "/hello-native.png" } else { "FAIL" }))
}
