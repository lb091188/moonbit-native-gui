// 主题定制工作台：主题集 + 主题系统的四个定制入口各占一区——
// ⓪ `themes/` 目录的主题集（节日配色等成品主题包，每包一个 JSON，点击
//    `from_json` 加载 + `theme_apply` 整套应用；新增主题只放文件，本页零改动）；
// ① `theme_from_accent` 换主色（一个颜色公式派生整套色板，图表系列色随动）；
// ② `theme_apply` 全量覆盖（内置浅/深基准整套替换）；
// ③ `follow_system_theme` 持续跟随（起窗默认已探测过一次，这里接的是轮询）；
// ④ `class` 类槽单组件覆盖（颜色写 token，换主题随动、不碰别的组件）。
// 跑法：moon run examples/theme-playground（需要显示服务；没有时打印提示退出）

///|
let accent_presets : Array[String] = [
  "#2D68C4", // 蓝（内置基准主色）
   "#2E9E5B", // 绿
   "#D9822B", // 橙
   "#8E5CC7", // 紫
   "#199FB0", // 青
   "#D64550", // 红
]

///|
/// 主题包：显示名 + JSON 原文（点击时 `from_json` 整套应用）。name 是
/// 元数据，from_json 只认配色字段，显示名由本页单独解析。
struct ThemePack {
  name : String
  src : String
}

///|
/// 主题目录稳健解析：从当前目录逐级向上找 `themes`——moon run 无论从仓库根
/// 还是模块目录起跑都能命中；再按可执行文件位置找 `themes`——发布形态
/// exe 与 themes 同级时命中。
fn resolve_themes_dir() -> String? {
  let cwd = @sys.current_dir()
  let dirs : Array[String] = [cwd]
  for i = 1; i < cwd.length(); i = i + 1 {
    let ch = cwd[i]
    if ch == '/' || ch == '\\' {
      dirs.push(cwd[0:i].to_owned())
    }
  }
  for d in dirs {
    let c = d + "/themes"
    if @sys.sys_path_exists(c) {
      return Some(c)
    }
  }
  let exe = @sys.exe_dir()
  if exe != "" && @sys.sys_path_exists(exe + "/themes") {
    return Some(exe + "/themes")
  }
  None
}

///|
/// 枚举加载主题目录全部 `.json` 主题包，按文件名排序保证按钮顺序稳定。
/// 目录缺失、列举失败、包体为空都如实报错给展示层。
fn load_theme_packs() -> Result[Array[ThemePack], String] {
  let dir = match resolve_themes_dir() {
    Some(d) => d
    None => return Err("未找到 themes/ 主题目录")
  }
  let entries = match @sys.fsx_list_dir(dir) {
    Ok(xs) => xs
    Err(_) => return Err("目录列举失败：" + dir)
  }
  let files : Array[String] = []
  for n in entries {
    if n.has_suffix(".json") {
      files.push(n)
    }
  }
  if files.length() == 0 {
    return Err("themes/ 目录里没有 .json 主题包：" + dir)
  }
  files.sort()
  let packs : Array[ThemePack] = []
  for n in files {
    let src = match @sys.sys_read_text_file(dir + "/" + n) {
      Some(s) => s
      None => return Err("主题文件读取失败：" + n)
    }
    // name 元数据单独解析；缺 name 时回落用文件名当显示名
    let mut label = ""
    match @sys.vsc_json_parse(src) {
      Some(@sys.VscJObj(pairs)) =>
        for kv in pairs {
          if kv.0 == "name" {
            match kv.1 {
              @sys.VscJStr(s) => label = s
              _ => ()
            }
          }
        }
      _ => ()
    }
    if label == "" {
      label = n
    }
    packs.push({ name: label, src })
  }
  Ok(packs)
}

///|
fn main {
  let primary_label : @base.Signal[String] = @base.Signal::new(
    "当前主色：#2D68C4",
  )
  let app_box : Ref[@widget.WindowHost?] = Ref(None)
  let stop_follow : Ref[(() -> Unit)?] = Ref(None)
  let following : @base.Store[Bool] = @base.Store::new(false)
  let apply_accent = fn(hex : String) -> Unit {
    @theme.theme_apply(@theme.theme_from_accent(hex))
    primary_label.set("当前主色：" + hex)
  }
  // 主题集：themes/ 目录的成品主题包，每包一个按钮，点击 from_json 整套应用
  let pack_label : @base.Signal[String] = @base.Signal::new(
    "当前主题：内置基准",
  )
  let pack_nodes : Array[@widget.Node] = []
  match load_theme_packs() {
    Ok(packs) =>
      for p in packs {
        let label = p.name
        let src = p.src
        pack_nodes.push(
          @ui.button(
            label,
            on_click=fn() {
              match @theme.from_json(src) {
                Ok(t) => {
                  @theme.theme_apply(t)
                  pack_label.set("当前主题：" + label)
                }
                Err(e) => pack_label.set("主题加载失败：" + label + "——" + e)
              }
            },
          ),
        )
      }
    Err(e) =>
      pack_nodes.push(
        @ui.text("主题集加载失败：" + e, class=[@style.text_secondary]),
      )
  }
  let app = match
    @ui.mount_window(
      [
        @ui.col(
          [
            // ⓪ 主题集：themes/ 目录的成品主题包，点击整套应用
            @ui.card(
              [
                @ui.row(pack_nodes, column_gap=8.0),
                @ui.text_dyn(pack_label, class=[@style.text_secondary]),
                @ui.text(
                  "主题包放仓库根 themes/ 目录，每包一个 JSON；新增主题只放文件，本页零改动。",
                  class=[@style.text_secondary],
                  wrap=true,
                ),
              ],
              title="⓪ 主题集 · from_json",
            ),
            // ① 换主色：主色/悬停/浅底/语义色/图表色板整套随动
            @ui.card(
              [
                @ui.color_picker(
                  @base.Store::new("#2D68C4"),
                  colors=accent_presets,
                  on_change=apply_accent,
                ),
                @ui.text_dyn(primary_label, class=[@style.text_secondary]),
              ],
              title="① 换主色 · theme_from_accent",
            ),
            // ② 全量覆盖：整套色板替换，浅/深一键切换
            @ui.card(
              [
                @ui.row(
                  [
                    @ui.button("浅色基准", on_click=fn() {
                      @theme.theme_apply(@theme.default_theme())
                    }),
                    @ui.button("深色基准", on_click=fn() {
                      @theme.theme_apply(@theme.dark_theme())
                    }),
                  ],
                  column_gap=8.0,
                ),
                @ui.text(
                  "全量替换整套色板：文字/边框/底色/图表色全部回到基准档。",
                  class=[@style.text_secondary],
                ),
              ],
              title="② 全量覆盖 · theme_apply",
            ),
            // ③ 持续跟随：轮询系统偏好（opt-in；起窗默认已一次性探测）
            @ui.card(
              [
                @ui.row(
                  [
                    @ui.switch(
                      following,
                      on_text="跟随中",
                      off_text="已停",
                      on_change=fn(on) {
                        if on {
                          match app_box.val {
                            Some(a) =>
                              stop_follow.val = Some(
                                a.follow_system_theme(interval_ms=2000),
                              )
                            None => ()
                          }
                        } else {
                          match stop_follow.val {
                            Some(stop) => stop()
                            None => ()
                          }
                          stop_follow.val = None
                        }
                      },
                    ),
                    @ui.text(
                      "每 2s 读一次系统深浅与主色，变了整套切换。",
                      class=[@style.text_secondary],
                    ),
                  ],
                  column_gap=12.0,
                ),
              ],
              title="③ 持续跟随 · follow_system_theme",
            ),
            // ④ 类槽单组件覆盖：只有挂类槽的组件消费 primary 令牌
            @ui.card(
              [
                @ui.row(
                  [
                    @ui.view([], width=48.0, height=16.0),
                    @ui.view([], width=48.0, height=16.0, class=[
                      @style.style(
                        background_color="primary",
                        border_radius=6.0,
                      ),
                    ]),
                    @ui.text("默认正文"),
                    @ui.text("主色正文", class=[
                      @style.style(color="primary"),
                    ]),
                  ],
                  column_gap=12.0,
                ),
                @ui.text(
                  "只有挂了类槽的组件吃 primary 令牌——换主色后色块与「主色正文」随动，左边不动。",
                  class=[@style.text_secondary],
                  wrap=true,
                ),
              ],
              title="④ 类槽单组件覆盖 · class",
            ),
          ],
          row_gap=12.0,
          padding=16.0,
          grow=1.0,
        ),
      ],
      title="主题定制工作台",
      width=800,
      height=600,
      handle=fn(a : @widget.WindowHost) -> Unit { app_box.val = Some(a) },
    ) {
    None => {
      println(
        "THEME-PLAYGROUND-SKIP: 本平台没有窗口后端或没有显示服务",
      )
      return
    }
    Some(a) => a
  }
  app.run()
}
