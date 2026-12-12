// 无头视觉探针：不建窗口、不要显示服务，用 uitest 把一棵组件树渲染成位图
// 再落 PNG（`Tester::frame` + `Tester::shot`）。与 scripts/visual_smoke.sh
// 的区别是**跳过窗口与 present 层**——所以它能在任何 runner 上跑（含无桌面的
// CI），专注守「组件树 → 像素」这一段；窗口/上屏那段由 visual_smoke 与
// wm_l1_health 覆盖。
//
// 跑法：VISUAL_OUT=<目录> moon run experiment/visual_probe
// 产物：<目录>/components.png（800×600）

///|
fn main {
  // 后端初始化要跑一次：无头档不建窗，但写盘/字体这些路径依赖平台侧初始化
  // 时建立的进程级状态（Windows 上不初始化就 png_write_bitmap 写盘失败）。
  let _ = @win.init_backend()
  let page = @ui.col(
    [
      @ui.card(
        [
          @ui.text("视觉基线页", class=[@style.text_title]),
          @ui.row(
            [
              @ui.button("主要操作"),
              @ui.button("次要操作", variant=@ui.Soft),
            ],
            column_gap=8.0,
          ),
          @ui.input(@base.Store::new("输入框文本")),
          @ui.checkbox("勾选项", @base.Store::new(true)),
          @ui.progress(@base.Store::new(0.42), width=260.0),
        ],
        title="组件基线",
      ),
    ],
    padding=24.0,
    row_gap=12.0,
  )
  let t = @uitest.mount(page, 800.0, 600.0)
  t.frame()
  let dir = match @env.get_env_var("VISUAL_OUT") {
    Some(d) if d.length() > 0 => d
    _ => "/tmp"
  }
  // Windows 上 _wfopen 对正斜杠路径会失败（实测：同目录正斜杠 false、
  // 反斜杠 true），统一按平台用分隔符。
  let is_win = @env.get_env_var("OS") == Some("Windows_NT")
  let sep = if is_win { "\\" } else { "/" }
  let ok = t.shot(dir + sep + "components.png")
  println("VISUAL-PROBE " + (if ok { "OK \{dir}/components.png" } else { "FAIL 写盘失败" }))
}
