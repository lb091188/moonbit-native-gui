// 系统集成页：文件对话框 / 消息框 / 通知 / 剪贴板 / 定时器 / 托盘 / 自启 /
// 外部打开 / 系统信息 / 音量 / 单实例 / 平台专属能力（子进程、窗口管理、夜灯、
// 电源、剪贴板监视）。
//
// 四条口径：
// ① 未接的能力整段不放（按钮不摆，口径写进本草头与人工清单）：关闭拦截（无
//    should_close 钩子）、无边框透明窗（stub 无分层窗口透明度）、屏幕常亮（无
//    keep_awake）、休眠锁屏事件、电量与网络（无电源事件通道）——后四样待平台批；
// ② 演示位用「系统信息」（si_os/si_machine/si_memory/si_uptime + desktop_name），
//    另带「音量」段（vol_* 三平台门面已在）；
// ③ 通知走 `@shell.notify_send`（探测 + 结构化错误 + 后端名回显）；托盘走
//    `@shell.Tray`，dispatch 由 200ms 轮询表驱动（宿主循环没有每帧钩子）；
//    单实例走 `@shell.instance_*`：声称在 main 的启动路径，回调计数进 App.inst_wakes，
//    抽帧搭同一条 200ms 泵；
// ④ 文件对话框 parent 传宿主窗口 id（`App::wid().to_int64()`）。

///|
/// 自启动用的应用 id（reverse-DNS 形态：autostart_valid_app_id 要求至少一个点、
/// 元素不以数字或 '-' 开头）。
const AUTOSTART_APP_ID : String = "libyue.sysdemo"

///|
/// 宿主窗口 id → 对话框 parent（0 = 无父窗口；这里恒有父）。
fn dialog_parent(a : @widget.WindowHost) -> Int64 {
  a.wid().to_int64()
}

///|
/// 去掉最后一段目录（Windows 的 `\` 与 POSIX 的 `/` 都认），已到根就给空串。
fn demo_parent_dir(p : String) -> String {
  let mut end = p.length()
  while end > 0 {
    let c = p.unsafe_get(end - 1).to_int()
    if c == 47 || c == 92 {
      end = end - 1
    } else {
      break
    }
  }
  let mut i = end
  while i > 0 {
    let c = p.unsafe_get(i - 1).to_int()
    if c == 47 || c == 92 {
      break
    }
    i = i - 1
  }
  if i <= 1 {
    ""
  } else {
    p[0:i - 1].to_owned()
  }
}

///|
/// 「外部打开」演示用的文档：从工作目录逐级上溯找 `TODO.md`，找到就给绝对路径。
///
/// 为什么不写死相对路径：`open_file` 按**工作目录**归一，而示例应用可能从仓库根
/// （在仓库根 `moon run .`）、包目录（`cd examples/system && moon run .`）、
/// `_build/native/debug/build/…/` （直接双击 exe）启动，写死的 `"TODO.md"` 只
/// 在其中一种下成立，其余必然 `NotFound`——看着就像「文档路径过期了」。上溯
/// 8 级够覆盖 `_build` 那种深落点；都找不到才退回 `"TODO.md"`，让失败保持真实。
fn demo_doc_path() -> String {
  let mut dir = @sys.current_dir()
  if dir == "" {
    return "TODO.md"
  }
  // 分隔符跟着工作目录走：`C:\…` 用反斜杠，POSIX 用斜杠（混着给 Win32 也认，
  // 但回显出来难看，且 `explorer /select` 只认反斜杠）
  let sep = if dir.length() > 1 && dir.unsafe_get(1).to_int() == 58 {
    "\\"
  } else {
    "/"
  }
  let mut i = 0
  while i < 8 {
    let p = dir + sep + "TODO.md"
    if @sys.sys_path_exists(p) {
      return p
    }
    dir = demo_parent_dir(dir)
    if dir == "" {
      break
    }
    i = i + 1
  }
  "TODO.md"
}

///|
/// 「用指定程序打开」的演示对象：Windows 记事本、Linux gedit、macOS 给
/// TextEdit 的可执行路径（这一档按 argv 直传，`open -a 应用名` 那种形态随
/// mac 平台批再接）。挑不到的平台给空串，按钮直接演示 SpawnFailed。
fn open_probe_app() -> String {
  match @sys.sys_platform() {
    "windows" => "notepad.exe"
    "linux" => "gedit"
    "macos" => "/System/Applications/TextEdit.app/Contents/MacOS/TextEdit"
    _ => ""
  }
}

///|
/// 自绘档演示位图：32×32 实心琥珀圆，SNI 口径的大端 ARGB（每像素 `A R G B`）。
/// 同一份字节交给 Win/mac 时由库内转成 BGRA 小端预乘，三平台拿到同一张脸。
fn amber_pixmap() -> (Int32, Int32, Bytes) {
  let w = 32
  let h = 32
  let r = 14.0
  (
    w,
    h,
    Bytes::makei(w * h * 4, fn(i) {
      let px = i / 4
      let x = (px % w).to_double() - 15.5
      let y = (px / w).to_double() - 15.5
      let off = i % 4
      if x * x + y * y > r * r {
        b'\x00'
      } else if off == 0 {
        b'\xff' // A
      } else if off == 1 {
        b'\xe8' // R
      } else if off == 2 {
        b'\xa3' // G
      } else {
        b'\x17' // B
      }
    }),
  )
}

///|
/// 消息框返回值 → 可读串（编号归一的语义枚举，不记数字）。
fn msgbox_result_label(r : @win.MessageBoxResult) -> String {
  match r {
    @win.Ok => @shared.tx("确定")
    @win.Cancel => @shared.tx("取消")
    @win.Abort => @shared.tx("中止")
    @win.Retry => @shared.tx("重试")
    @win.Ignore => @shared.tx("忽略")
    @win.Yes => @shared.tx("是")
    @win.No => @shared.tx("否")
    @win.Failed => @shared.tx("弹框失败")
  }
}

///|
/// 系统集成页。页内私有状态（回显/托盘句柄/周期表句柄）不进共享 App。
pub fn system_sections(app : @shared.App) -> Array[@shared.Section] {
  // 应用更新:演示后端(延时假结果)与真实后端(直连 @sys.update_*)各一棵
  let demo_open : @base.Store[Bool] = @base.Store::new(false)
  let demo_flow = @ui.make_update_flow()
  let demo_actions = demo_update_actions(demo_flow, demo_open, app)
  let real_open : @base.Store[Bool] = @base.Store::new(false)
  let real_flow = @ui.make_update_flow()
  let real_actions = @ui.sys_update_actions(
    real_flow,
    REAL_UPDATE_URL,
    pkg_version,
    fn() {
      match app.host.val {
        Some(a) => a.quit()
        None => ()
      }
    },
  )
  // 本地服务后端:scripts/update_local_server.py 起的明文清单(allow_http 放行),
  // 不推 CI 就能走「检查 → 下载 → 安装重启」全链路
  let local_open : @base.Store[Bool] = @base.Store::new(false)
  let local_flow = @ui.make_update_flow()
  let local_actions = @ui.sys_update_actions(
    local_flow,
    LOCAL_UPDATE_URL,
    pkg_version,
    fn() {
      match app.host.val {
        Some(a) => a.quit()
        None => ()
      }
    },
    allow_http=true,
  )
  let file_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（还没选过文件）"),
  )
  let mb_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（还没弹过框）"),
  )
  let nt_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（还没发过通知）"),
  )
  let cb_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（还没动过剪贴板）"),
  )
  let timer_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（表未起）"),
  )
  let ticks : @base.Store[Int32] = @base.Store::new(0)
  let auto_state : @base.Store[String] = @base.Store::new(
    @shared.tx("（未读）"),
  )
  let ext_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（还没打开过外部）"),
  )
  // 「外部打开」三个按钮共用的文档路径：建页时解析一次（见 demo_doc_path）
  let ext_doc : String = demo_doc_path()
  let si_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（点「刷新」读一次）"),
  )
  let vol_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（还没读过音量）"),
  )
  // 平台专属能力：一个回显行管全部，剪贴板监视另带自己的行与句柄
  let plat_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（还没动过）"),
  )
  let watch_out : @base.Store[String] = @base.Store::new(
    @shared.tx("（监视未启动）"),
  )
  let watcher : Ref[@sys.ClipboardWatcher?] = Ref(None)
  // 周期表句柄（0 = 没起）；停表用
  let tick_id : Ref[Int32] = Ref(0)
  // 自启动开关：Store 是唯一态，subscribe 落进真实系统状态。
  // priming 标志：初值读取不算「用户改动」，不能反向写一遍系统
  let auto_on : @base.Store[Bool] = @base.Store::new(false)
  let auto_primed : Ref[Bool] = Ref(false)
  auto_on.subscribe(fn(v : Bool) -> Unit {
    if !auto_primed.val {
      return
    }
    if !@sys.autostart_supported() {
      auto_state.set(@shared.tx("本平台不支持开机自启"))
      return
    }
    let r = if v {
      @sys.autostart_enable(AUTOSTART_APP_ID)
    } else {
      @sys.autostart_disable(AUTOSTART_APP_ID)
    }
    match r {
      Ok(_) =>
        auto_state.set(
          if v {
            @shared.tx("已开启（重新登录后生效）")
          } else {
            @shared.tx("已关闭")
          },
        )
      Err(e) =>
        auto_state.set(
          @shared.tr_with(
            "dyn.autostart_write_failed",
            [("e", "\{e}")],
            "写入失败：\{e}",
          ),
        )
    }
  })
  match @sys.autostart_is_enabled(AUTOSTART_APP_ID) {
    Ok(v) => {
      auto_on.set(v)
      auto_state.set(
        if v {
          @shared.tx("已开启（重新登录后生效）")
        } else {
          @shared.tx("已关闭")
        },
      )
    }
    Err(_) => auto_state.set(@shared.tx("读不到当前自启状态"))
  }
  auto_primed.val = true
  [
    @shared.section(
      "文件",
      "文件对话框",
      "原生模态文件对话框：打开回显所选路径；保存把一行文本写进你选的文件。对话框挂在本窗口上（parent = 宿主窗口 id）。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("打开文件…"), on_click=fn() {
              match app.host.val {
                Some(a) => {
                  let dlg = @sys.FileDialog::new_open()
                  dlg.set_filters(
                    @shared.tx("文本文件:txt,md|所有文件:*"),
                  )
                  if dlg.run_for_window(dialog_parent(a)) {
                    let p = dlg.get_result()
                    file_out.set(
                      @shared.tr_with(
                        "dyn.file_picked",
                        [("p", p)],
                        "已选：\{p}",
                      ),
                    )
                    match @sys.sys_read_text_file(p) {
                      Some(t) =>
                        file_out.set(
                          @shared.tr_with(
                            "dyn.file_picked_chars",
                            [("p", p), ("n", t.length().to_string())],
                            "已选：\{p}（读回 \{t.length()} 字符）",
                          ),
                        )
                      None =>
                        file_out.set(
                          @shared.tr_with(
                            "dyn.file_picked_unreadable",
                            [("p", p)],
                            "已选：\{p}（读不出内容或不是文本）",
                          ),
                        )
                    }
                  } else {
                    file_out.set(@shared.tx("已取消"))
                  }
                  dlg.destroy()
                }
                None => ()
              }
            }),
            @ui.button(@shared.tx("保存文件…"), variant=@ui.Soft, on_click=fn() {
              match app.host.val {
                Some(a) => {
                  let dlg = @sys.FileDialog::new_save()
                  dlg.set_filters(@shared.tx("文本文件:txt|所有文件:*"))
                  dlg.set_filename("showcase.txt")
                  if dlg.run_for_window(dialog_parent(a)) {
                    let p = dlg.get_result()
                    file_out.set(
                      if @sys.sys_write_text_file(p, "libyue 演示板写入\n") {
                        "已写入：\{p}"
                      } else {
                        "写入失败：\{p}"
                      },
                    )
                  } else {
                    file_out.set(@shared.tx("已取消"))
                  }
                  dlg.destroy()
                }
                None => ()
              }
            }),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(file_out, fn(s) { s }),
      ],
      code=[
        "let dlg = @sys.FileDialog::new_open()", "dlg.set_filters(\"文本文件:txt,md|所有文件:*\")",
        "let parent = a.wid().to_int64() // 宿主窗口 id", "if dlg.run_for_window(parent) {",
        "  let p = dlg.get_result()", "  ignore(@sys.sys_read_text_file(p))", "}",
        "dlg.destroy()",
      ],
    ),
    @shared.section(
      "消息框",
      "原生消息框",
      "模态消息框（Win32 MessageBoxW / GTK 对话框）：信息档 × 是/否，错误档 × 是/否/取消。返回值归一成语义枚举，不记编号。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("信息 是/否"), on_click=fn() {
              let r = @win.show_message_box(
                @shared.tx("libyue 演示板"),
                @shared.tx(
                  "原生消息框：点「是」或「否」看回显。",
                ),
                @win.Information,
                @win.YesNo,
              )
              mb_out.set(
                @shared.tr_with(
                  "dyn.msgbox_info",
                  [("r", msgbox_result_label(r))],
                  "信息档 → \{msgbox_result_label(r)}",
                ),
              )
            }),
            @ui.button(
              @shared.tx("错误 是/否/取消"),
              variant=@ui.Danger,
              on_click=fn() {
                let r = @win.show_message_box(
                  @shared.tx("libyue 演示板"),
                  @shared.tx("错误档：三个按钮都能收回语义。"),
                  @win.Error,
                  @win.YesNoCancel,
                )
                mb_out.set(
                  @shared.tr_with(
                    "dyn.msgbox_error",
                    [("r", msgbox_result_label(r))],
                    "错误档 → \{msgbox_result_label(r)}",
                  ),
                )
              },
            ),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(mb_out, fn(s) { s }),
      ],
      code=[
        "let r = @win.show_message_box(", "  \"libyue 演示板\",", "  \"原生消息框：点「是」或「否」看回显。\",",
        "  Information,", "  YesNo,", ")", "match r { Yes => ... No => ... _ => ... }",
      ],
    ),
    @shared.section(
      "通知",
      "系统通知",
      "系统通知中心：普通通知、带进度条通知与「非紧急」通知。后端不可用（无 dbus 会话等）时明说失败，不假装成功。`urgent=false` 是打扰档，只有 macOS 吃——前台忙时静默、只进通知中心，Linux / Windows 收下忽略。macOS 只认从 .app bundle 里跑的进程——裸 `moon run` 下会报不可用，打包口 `scripts/make_app.sh showcase`。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("普通通知"), on_click=fn() {
              match
                @shell.notify_send(
                  @shared.tx("libyue 演示板"),
                  @shared.tx("构建完成"),
                  @shared.tx("3 个目标已产出"),
                ) {
                Ok(id) =>
                  nt_out.set(
                    @shared.tr_with(
                      "dyn.notif_sent",
                      [("i", id.to_string())],
                      "已发送 #\{id}",
                    ),
                  )
                Err(e) =>
                  nt_out.set(
                    @shared.tr_with(
                      "dyn.notif_failed",
                      [("e", "\{e}")],
                      "发送失败：\{e}",
                    ),
                  )
              }
            }),
            @ui.button(@shared.tx("带进度 60%"), variant=@ui.Soft, on_click=fn() {
              match
                @shell.notify_send(
                  @shared.tx("libyue 演示板"),
                  @shared.tx("同步中"),
                  @shared.tx("已完成 60%"),
                  kind=1,
                  progress=60,
                ) {
                Ok(id) =>
                  nt_out.set(
                    @shared.tr_with(
                      "dyn.notif_sent_progress",
                      [("i", id.to_string())],
                      "已发送 #\{id}（带进度）",
                    ),
                  )
                Err(e) => nt_out.set("发送失败：\{e}")
              }
            }),
            @ui.button(@shared.tx("非紧急通知"), variant=@ui.Text, on_click=fn() {
              match
                @shell.notify_send(
                  @shared.tx("libyue 演示板"),
                  @shared.tx("后台同步完成"),
                  @shared.tx(
                    "urgent=false：macOS 前台忙时静默，只进通知中心",
                  ),
                  urgent=false,
                ) {
                Ok(id) =>
                  nt_out.set(
                    @shared.tr_with(
                      "dyn.notif_sent",
                      [("i", id.to_string())],
                      "已发送 #\{id}",
                    ),
                  )
                Err(e) =>
                  nt_out.set(
                    @shared.tr_with(
                      "dyn.notif_failed",
                      [("e", "\{e}")],
                      "发送失败：\{e}",
                    ),
                  )
              }
            }),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(nt_out, fn(s) { s }),
        @ui.text(
          if @shell.notify_supported() {
            @shared.tx("通知后端可用")
          } else {
            @shared.tx("通知后端不可用（按钮会报失败）")
          },
          class=[@style.text_secondary],
        ),
      ],
      code=[
        "match @shell.notify_send(", "  \"libyue 演示板\", \"构建完成\", \"3 个目标已产出\") {",
        "  Ok(id) => println(\"已发送 #\\{id}\")", "  Err(e) => println(\"失败: \\{e}\")",
        "}", "// 带进度：progress=60, kind=1", "// 打扰档（仅 macOS 吃）：urgent=false",
      ],
    ),
    @shared.section(
      "剪贴板",
      "剪贴板",
      "读写系统剪贴板文本。写入后点「读取」验证（也可以直接粘到别的程序里）。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("写入文本"), on_click=fn() {
              cb_out.set(
                if @sys.clipboard_set_text(
                    @shared.tx("libyue 演示板 · 剪贴板写入"),
                  ) {
                  @shared.tx("已写入（去别处粘贴试试）")
                } else {
                  @shared.tx("写入失败（剪贴板不可用）")
                },
              )
            }),
            @ui.button(@shared.tx("读取剪贴板"), variant=@ui.Soft, on_click=fn() {
              match @sys.clipboard_get_text() {
                Some(t) =>
                  cb_out.set(
                    @shared.tr_with(
                      "dyn.clip_read",
                      [("t", t)],
                      "读到：\{t}",
                    ),
                  )
                None => cb_out.set(@shared.tx("读不到（空或不可用）"))
              }
            }),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(cb_out, fn(s) { s }),
      ],
      code=[
        "@sys.clipboard_set_text(\"libyue 演示板 · 剪贴板写入\")", "match @sys.clipboard_get_text() {",
        "  Some(t) => println(\"读到: \\{t}\")", "  None => println(\"空或不可用\")",
        "}",
      ],
    ),
    @shared.section(
      "定时器",
      "定时器与延时任务",
      "宿主 `timer` 周期表（句柄可停）+ `set_timeout` 进程级单次延时。两族都自重排，不需要外部循环配合。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("1.5 秒后提示"), on_click=fn() {
              ignore(
                @shell.set_timeout(1500, fn() {
                  app.toast_push(@shared.tx("延时任务触发"), @ui.Success)
                }),
              )
              timer_out.set(@shared.tx("已排 1.5s 单次"))
            }),
            @ui.button(@shared.tx("起周期表(1s)"), variant=@ui.Soft, on_click=fn() {
              if tick_id.val != 0 {
                timer_out.set(@shared.tx("表已经在跑"))
              } else {
                match app.host.val {
                  Some(a) => {
                    let tick : Ref[() -> Unit] = Ref(fn() { () })
                    tick.val = fn() -> Unit {
                      ticks.update(fn(n) { n + 1 })
                      // 自重排的周期表：每次重排都要把**新句柄**记回 tick_id，
                      // 否则「停表」取消的是已经跑掉的那一号，表照旧在响
                      tick_id.val = a.timer(1000, tick.val)
                    }
                    tick_id.val = a.timer(1000, tick.val)
                    timer_out.set(@shared.tx("表已起（1s 一拍）"))
                  }
                  None => ()
                }
              }
            }),
            @ui.button(@shared.tx("停表"), variant=@ui.Text, on_click=fn() {
              match app.host.val {
                Some(a) =>
                  if tick_id.val != 0 {
                    ignore(a.cancel_timer(tick_id.val))
                    tick_id.val = 0
                    timer_out.set(@shared.tx("表已停"))
                  } else {
                    timer_out.set(@shared.tx("表没在跑"))
                  }
                None => ()
              }
            }),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(timer_out, fn(s) { s }),
        @ui.bind_label(ticks, fn(n) {
          @shared.tr_with(
            "dyn.timer_ticks",
            [("n", n.to_string())],
            "周期表已响 \{n} 次",
          )
        }),
      ],
      code=[
        "// 单次延时（进程级）", "ignore(@shell.set_timeout(1500, fn() {",
        "  app.toast_push(\"延时任务触发\", Success)", "}))", "// 周期表：回调里自重排，且每次都要记回新句柄才可停",
        "let id = a.timer(1000, tick)", "ignore(a.cancel_timer(id))",
      ],
    ),
    @shared.section(
      "托盘",
      "系统托盘",
      "托盘是应用级单例：由 main 在挂载期建好、默认挂上右键菜单并接左键计数，这一页只做「换提示 / 换图标」这类操作。句柄放页里不行——切语言会原地重挂本页，页内 Ref 每挂一次换一个新的，旧图标就成孤儿。提示语与菜单都登记在语言口上，换语言随广播重算；派发表也归 main（200ms 一拍，起表时宿主已就绪）。图标不传就是库内置月兔剪影，三平台同一张脸。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("改提示"), variant=@ui.Soft, on_click=fn() {
              match app.tray.val {
                Some(t) => {
                  // 重新登记取串口：文案随语言、计数随左键一起走
                  t.set_tooltip_localized(
                    fn() -> String { @shared.tx("libyue 演示板") },
                    fn() -> String {
                      @shared.tr_with(
                        "dyn.tray_tooltip",
                        [("n", app.tray_clicks.get().to_string())],
                        "提示已改 · \{app.tray_clicks.get()} 次左键",
                      )
                    },
                  )
                  app.tray_note.set(
                    @shared.tx("提示已改（悬停托盘图标可见）"),
                  )
                }
                None =>
                  app.tray_note.set(@shared.tx("本平台没有托盘后端"))
              }
            }),
            @ui.button(@shared.tx("换自绘图标"), variant=@ui.Soft, on_click=fn() {
              match app.tray.val {
                Some(t) => {
                  let (w, h, px) = amber_pixmap()
                  t.set_icon_pixmap(w, h, px)
                  app.tray_note.set(
                    @shared.tx("图标已换成自绘琥珀圆"),
                  )
                }
                None =>
                  app.tray_note.set(@shared.tx("本平台没有托盘后端"))
              }
            }),
            @ui.button(@shared.tx("回内置图标"), variant=@ui.Text, on_click=fn() {
              match app.tray.val {
                Some(t) => {
                  t.set_icon_builtin()
                  app.tray_note.set(@shared.tx("图标已回库内置月兔剪影"))
                }
                None =>
                  app.tray_note.set(@shared.tx("本平台没有托盘后端"))
              }
            }),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(app.tray_note, fn(s) { s }),
        @ui.bind_label(app.tray_clicks, fn(n) {
          @shared.tr_with(
            "dyn.left_clicks",
            [("n", n.to_string())],
            "左键 \{n} 次",
          )
        }),
      ],
      code=[
        "// 建托盘（main 挂载期，应用级单例）：不传 icon = 库内置月兔剪影",
        "match @shell.Tray::new(\"libyue-showcase-tray\") {", "  Ok(t) => {", "    // 提示语/右键菜单登记进语言口：换语言随广播重算",
        "    t.set_tooltip_localized(", "      fn() { \"libyue 演示板\" },", "      fn() { \"左键计数 · W 族门面\" },",
        "    )", "    t.set_menu_localized(fn() { menu })", "    t.on_click(fn() { clicks.update(fn(n) { n + 1 }) })",
        "  }", "  Err(e) => ...", "}", "// 换图标：大端 ARGB 自绘位图（Win/mac 内部转 BGRA 预乘）",
        "t.set_icon_pixmap(32, 32, argb_bytes)", "t.set_icon_builtin() // 回库内置月兔剪影",
        "// 派发表：宿主循环没有每帧钩子，200ms 一拍", "let _ = @shell.dispatch_tray_event()",
      ],
    ),
    @shared.section(
      "自启",
      "开机自启动",
      "开关直连真实自启动状态（Linux 写 ~/.config/autostart，Windows 写 Run 键）。重新登录后生效；关闭即撤销。",
      [
        @ui.row(
          [
            @ui.switch(
              auto_on,
              on_text=@shared.tx("开启自启"),
              off_text=@shared.tx("关闭自启"),
            ),
            @ui.bind_label(auto_state, fn(s) { s }),
          ],
          column_gap=8.0,
          align_items=@yoga.AlignItems::Center,
        ),
      ],
      code=[
        "// 读当前真实状态", "match @sys.autostart_is_enabled(\"libyue.showcase\") {",
        "  Ok(v) => on.set(v)", "  Err(_) => ...", "}", "// 开关即写系统",
        "@sys.autostart_enable(\"libyue.showcase\")", "@sys.autostart_disable(\"libyue.showcase\")",
      ],
    ),
    @shared.section(
      "外部",
      "打开外部",
      "把 URL 交给默认浏览器、把文件交给默认程序或指定程序、把路径交给文件管理器。文件走 `@sys.open_file` / `@sys.open_file_with`（相对路径按工作目录归一，路径不存在先给 `NotFound`，不把「打不开」说成「已交给系统」）；定位走 `@shell.reveal_in_file_manager`：Linux 先试会话总线的 `FileManager1.ShowItems`（打开并**选中**），不在线才退回 `xdg-open` 打开父目录（选中态丢失），Windows 直调 `explorer /select`（分隔符统一成反斜杠才会选中）。Ok 只表示已交给系统，之后归操作系统。演示用的文档从工作目录逐级上溯解析（本机解析到：`\{ext_doc}`）——写死相对路径的话，从 `_build` 里直接起 exe 就会 `NotFound`。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("打开 libyue.com"), on_click=fn() {
              match @sys.open_url("https://libyue.com") {
                Ok(_) => ext_out.set(@shared.tx("已交给默认浏览器"))
                Err(e) =>
                  ext_out.set(
                    @shared.tr_with(
                      "dyn.open_failed",
                      [("e", "\{e}")],
                      "打开失败：\{e}",
                    ),
                  )
              }
            }),
            @ui.button(
              @shared.tx("在文件管理器显示 TODO.md"),
              variant=@ui.Soft,
              on_click=fn() {
                match @shell.reveal_in_file_manager(ext_doc) {
                  Ok(_) => ext_out.set(@shared.tx("已交给文件管理器"))
                  Err(e) =>
                    ext_out.set(
                      @shared.tr_with(
                        "dyn.reveal_failed",
                        [("e", "\{e}")],
                        "显示失败：\{e}",
                      ),
                    )
                }
              },
            ),
            @ui.button(
              @shared.tx("用默认程序打开 TODO.md"),
              variant=@ui.Soft,
              on_click=fn() {
                match @sys.open_file(ext_doc) {
                  Ok(_) => ext_out.set(@shared.tx("已交给默认程序"))
                  Err(e) =>
                    ext_out.set(
                      @shared.tr_with(
                        "dyn.default_open_failed",
                        [("e", "\{e}")],
                        "默认程序打开失败：\{e}",
                      ),
                    )
                }
              },
            ),
            @ui.button(
              @shared.tx("用指定程序打开 TODO.md"),
              variant=@ui.Soft,
              on_click=fn() {
                let app = open_probe_app()
                match @sys.open_file_with(app, ext_doc) {
                  Ok(_) =>
                    ext_out.set(
                      @shared.tr_with(
                        "dyn.opened_with",
                        [("a", app)],
                        "已交给 \{app}",
                      ),
                    )
                  Err(e) =>
                    ext_out.set(
                      @shared.tr_with(
                        "dyn.chosen_open_failed",
                        [("a", app), ("e", "\{e}")],
                        "指定程序（\{app}）打开失败：\{e}",
                      ),
                    )
                }
              },
            ),
            @ui.button(
              @shared.tx("用指定程序打开不存在的路径"),
              variant=@ui.Soft,
              on_click=fn() {
                match
                  @sys.open_file_with(open_probe_app(), "no-such-file-zzz.md") {
                  Ok(_) => ext_out.set(@shared.tx("已交给指定程序"))
                  Err(e) =>
                    ext_out.set(
                      @shared.tr_with(
                        "dyn.blocked_as_expected",
                        [("e", "\{e}")],
                        "按预期被拦下：\{e}",
                      ),
                    )
                }
              },
            ),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(ext_out, fn(s) { s }),
      ],
      code=[
        "match @sys.open_url(\"https://libyue.com\") {", "  Ok(_) => println(\"已交给默认浏览器\")",
        "  Err(e) => println(\"失败: \\{e}\")", "}", "// 相对路径按工作目录归一；换目录跑就 NotFound，所以先上溯解析成绝对路径",
        "let doc = demo_doc_path()", "// 打开并选中：Linux 走 FileManager1.ShowItems，退回 xdg-open 父目录\n",
        "match @shell.reveal_in_file_manager(doc) { ... }", "// 用默认程序打开",
        "match @sys.open_file(doc) { ... }", "// 用指定程序打开：app 可以是 PATH 里的命令名或完整可执行路径",
        "match @sys.open_file_with(\"notepad.exe\", doc) { ... }",
      ],
    ),
    @shared.section(
      "信息音量",
      "系统信息与音量",
      "信息：发行版 / 机器 / 内存 / 开机时长 + 桌面环境（替代旧页「电量网络」——电源与网络事件本栈未接，随平台批）。音量：读当前音量/静音、设百分比、切静音（Linux pactl / Windows CoreAudio），后端不可用时按钮明说。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("刷新系统信息"), on_click=fn() {
              si_out.set(read_sysinfo())
            }),
            @ui.button(@shared.tx("读音量"), on_click=fn() {
              match @sys.vol_get() {
                Ok(v) =>
                  vol_out.set(
                    @shared.tr_with(
                      "dyn.volume_now",
                      [
                        ("v", v.volume.to_string()),
                        ("m", v.muted.to_string()),
                        ("s", v.sink),
                      ],
                      "音量 \{v.volume}% 静音=\{v.muted}（\{v.sink}）",
                    ),
                  )
                Err(e) =>
                  vol_out.set(
                    @shared.tr_with(
                      "dyn.read_failed",
                      [("e", "\{e}")],
                      "读取失败：\{e}",
                    ),
                  )
              }
            }),
            @ui.button(@shared.tx("设为 50%"), variant=@ui.Soft, on_click=fn() {
              match @sys.vol_set(50) {
                Ok(_) => vol_out.set(@shared.tx("已设为 50%"))
                Err(e) => vol_out.set("设置失败：\{e}")
              }
            }),
            @ui.button(@shared.tx("静音切换"), variant=@ui.Text, on_click=fn() {
              match @sys.vol_get() {
                Ok(v) =>
                  match @sys.vol_set_mute(!v.muted) {
                    Ok(_) =>
                      vol_out.set(
                        if v.muted {
                          @shared.tx("已取消静音")
                        } else {
                          @shared.tx("已静音")
                        },
                      )
                    Err(e) => vol_out.set("设置失败：\{e}")
                  }
                Err(e) => vol_out.set("读取失败：\{e}")
              }
            }),
          ],
          column_gap=8.0,
        ),
        @ui.bind_label(si_out, fn(s) { s }),
        @ui.bind_label(vol_out, fn(s) { s }),
      ],
      code=[
        "match @sys.si_os() {", "  Ok(o) => println(\"\\{o.pretty_name} \\{o.version_id}\")",
        "  Err(_) => ...", "}", "// 同族：si_machine / si_memory / si_uptime / desktop_name",
        "match @sys.vol_get() {", "  Ok(v) => println(\"\\{v.volume}% muted=\\{v.muted}\")",
        "  Err(e) => ...", "}", "@sys.vol_set(50)", "@sys.vol_set_mute(true)",
      ],
    ),
    @shared.section(
      "单实例",
      "防多开与唤起已有实例",
      "三平台各一条原生通道、门面同一个 API：Windows 用 Local\\ 命名互斥体 + 隐藏窗口收 WM_COPYDATA；Linux 先争 D-Bus 知名名，没有会话总线时落 AF_UNIX 套接字；macOS 用 AF_UNIX 套接字。演示板启动时就声称了这个 app_id（见下方回显）。「读本机档」回显用的是哪一档、本进程收到过几条唤起；「自环唤起」由本进程给自己发一条，下一拍派发后切回首页并冒提示——真机双进程的验法：再开一个终端跑同一条 `moon run`，第二个进程打印 SHOWCASE-INST 后退出，已有窗口被唤回。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("读本机档"), on_click=fn() {
              let arm = match @shell.instance_arm(@shared.sys_app_id) {
                Some(b) => @shell.instance_backend_name(b)
                None => "-"
              }
              app.inst_note.set(
                @shared.tr_with(
                  "dyn.inst_state",
                  [
                    ("a", arm),
                    ("n", app.inst_wakes.get().to_string()),
                    ("i", @shared.sys_app_id),
                  ],
                  "app_id \{@shared.sys_app_id} · 后端 \{arm} · 已收到唤起 \{app.inst_wakes.get()} 次",
                ),
              )
            }),
            @ui.button(@shared.tx("自环唤起"), variant=@ui.Soft, on_click=fn() {
              match
                @shell.instance_wake(@shared.sys_app_id, ["系统集成页"]) {
                Ok(_) =>
                  app.inst_note.set(
                    @shared.tx(
                      "已发出唤起：下一拍切回首页并冒提示",
                    ),
                  )
                Err(e) =>
                  app.inst_note.set(
                    @shared.tr_with(
                      "dyn.inst_wake_failed",
                      [("e", e.to_string())],
                      "唤起失败：\{e}",
                    ),
                  )
              }
            }),
            @ui.text(
              @shared.tx(
                "唤起回调由 main 挂：切回首页 + 提示 + 计数",
              ),
              class=[@style.text_secondary],
            ),
          ],
          column_gap=8.0,
          align_items=@yoga.AlignItems::Center,
        ),
        @ui.bind_label(app.inst_note, fn(s) { s }),
      ],
      code=[
        "match @shell.instance_claim(\"com.moonbitlibyue.showcase\") {", "  Ok(@shell.Primary) => ...   // 首实例：窗口照常开",
        "  Ok(@shell.Existing) => ...  // 已有实例：唤起后自己退出",
        "  Err(e) => println(\"降级：\\{e}\"),", "}", "@shell.on_instance_wake(fn(args) { show_window() })",
        "// 宿主每拍抽一次（套接字/Win32 臂）；D-Bus 臂在 dbus_pump 里直达",
        "let _ = @shell.dispatch_instance_wake()",
      ],
    ),
    @shared.section(
      "平台专属",
      "子进程与平台专属能力",
      "这一组在路线图上都是「已实现」，但**对位只在部分平台**：按钮全摆出来，本机没有就当场报原因，不藏也不假装能用。`pr_run` 三平台都有（带超时与输出捕获）；窗口管理走 `wmctrl`、夜间色温走 `redshift` 或 `xrandr`、剪贴板监视轮询 `xclip` / `xsel`，这三样只有 Linux X11；电源计划 Linux 走 `powerprofilesctl`、Windows 走 PowerGet / SetActiveScheme。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("跑子进程"), on_click=fn() {
              let is_win = @sys.sys_platform() == "windows"
              let r = if is_win {
                @sys.pr_run("cmd", ["/c", "echo hello from pr_run"])
              } else {
                @sys.pr_run("sh", ["-c", "echo hello from pr_run"])
              }
              match r {
                Ok(o) =>
                  plat_out.set(
                    @shared.tr_with(
                      "dyn.proc_ok",
                      [
                        ("c", o.exit_code.to_string()),
                        ("s", o.stdout.trim().to_owned()),
                      ],
                      "子进程退出码 \{o.exit_code}，输出：\{o.stdout.trim()}",
                    ),
                  )
                Err(e) => plat_out.set("子进程失败：\{e}")
              }
            }),
            @ui.button(@shared.tx("跑超时档"), variant=@ui.Soft, on_click=fn() {
              let is_win = @sys.sys_platform() == "windows"
              let r = if is_win {
                @sys.pr_run(
                  "cmd",
                  ["/c", "ping -n 3 127.0.0.1"],
                  timeout_ms=150,
                )
              } else {
                @sys.pr_run("sh", ["-c", "sleep 2"], timeout_ms=150)
              }
              match r {
                Ok(o) =>
                  plat_out.set(
                    "超时档竟然跑完了，退出码 \{o.exit_code}",
                  )
                Err(e) => plat_out.set("超时档按预期失败：\{e}")
              }
            }),
            @ui.text(
              @shared.tx(
                "pr_run：命令 + 参数 + 超时，回 stdout 与退出码",
              ),
              class=[@style.text_secondary],
            ),
          ],
          column_gap=8.0,
          align_items=@yoga.AlignItems::Center,
        ),
        @ui.row(
          [
            @ui.button(@shared.tx("列窗口"), on_click=fn() {
              if !@sys.win_supported() {
                plat_out.set(
                  @shared.tx("窗口管理：本平台没有窗口枚举后端"),
                )
              } else {
                // 读全窗口标题要屏幕录制权限：未授就弹引导并提示重试
                if !@sys.permission_ensure(@sys.PermScreenRecording) {
                  plat_out.set(
                    @shared.tx(
                      "读全窗口标题要屏幕录制权限——已弹系统授权框，授权后再点一次",
                    ),
                  )
                  return
                }
                match @sys.win_list() {
                  Ok(ws) => {
                    let sb = StringBuilder()
                    sb.write_string(
                      "窗口 \{ws.length()} 个（列前 5）：\n",
                    )
                    let n = if ws.length() > 5 { 5 } else { ws.length() }
                    for i in 0..<n {
                      sb.write_string("  \{ws[i].id} · \{ws[i].title}\n")
                    }
                    plat_out.set(sb.to_string())
                  }
                  Err(e) => plat_out.set("窗口列表读不到：\{e}")
                }
              }
            }),
            @ui.button(@shared.tx("激活第一扇"), variant=@ui.Soft, on_click=fn() {
              if !@sys.win_supported() {
                plat_out.set(
                  @shared.tx("激活窗口：本平台没有窗口枚举后端"),
                )
              } else {
                match @sys.win_list() {
                  Ok(ws) =>
                    if ws.length() == 0 {
                      plat_out.set(@shared.tx("没有可激活的窗口"))
                    } else {
                      match @sys.win_activate(ws[0].id) {
                        Ok(_) => plat_out.set("已激活：\{ws[0].title}")
                        Err(e) => plat_out.set("激活失败：\{e}")
                      }
                    }
                  Err(e) => plat_out.set("窗口列表读不到：\{e}")
                }
              }
            }),
            @ui.text(@shared.tx("win_list / win_activate / win_close"), class=[
              @style.text_secondary,
            ]),
          ],
          column_gap=8.0,
          align_items=@yoga.AlignItems::Center,
        ),
        @ui.row(
          [
            @ui.button(@shared.tx("夜间色温 60%"), on_click=fn() {
              match @sys.nl_set_temperature(60) {
                Ok(_) =>
                  plat_out.set(
                    @shared.tx(
                      "夜间色温已设 60%（Windows gamma 直调 / Linux redshift 或 xrandr）",
                    ),
                  )
                Err(@sys.NightlightError::Unsupported) =>
                  plat_out.set(
                    @shared.tx(
                      "夜间色温：本平台没有可用的色温后端",
                    ),
                  )
                Err(e) => plat_out.set("夜间色温设置失败：\{e}")
              }
            }),
            @ui.button(@shared.tx("色温复位"), variant=@ui.Text, on_click=fn() {
              match @sys.nl_reset() {
                Ok(_) => plat_out.set(@shared.tx("夜间色温已复位"))
                Err(@sys.NightlightError::Unsupported) =>
                  plat_out.set(
                    @shared.tx(
                      "夜间色温：本平台没有可用的色温后端",
                    ),
                  )
                Err(e) => plat_out.set("复位失败：\{e}")
              }
            }),
            @ui.button(@shared.tx("读电源计划"), variant=@ui.Soft, on_click=fn() {
              if !@sys.pp_supported() {
                plat_out.set(
                  @shared.tx(
                    "电源计划：本机没有 powerprofilesctl（Linux）或 PowerGet（Windows）",
                  ),
                )
              } else {
                match @sys.pp_current() {
                  Ok(cur) =>
                    match @sys.pp_profiles() {
                      Ok(ps) => {
                        let names : Array[String] = []
                        for x in ps {
                          names.push(x.to_string())
                        }
                        plat_out.set(
                          @shared.tr_with(
                            "dyn.pp_now",
                            [("c", cur.to_string()), ("a", names.join(" / "))],
                            "当前电源计划：\{cur}；可选：\{names.join(" / ")}",
                          ),
                        )
                      }
                      Err(e) =>
                        plat_out.set("电源计划列表读不到：\{e}")
                    }
                  Err(e) => plat_out.set("当前电源计划读不到：\{e}")
                }
              }
            }),
            @ui.button(@shared.tx("切性能档"), variant=@ui.Text, on_click=fn() {
              match @sys.pp_set(@sys.PowerProfile::PPerformance) {
                Ok(_) =>
                  plat_out.set(@shared.tx("电源计划已切到性能档"))
                Err(e) => plat_out.set("切换失败：\{e}")
              }
            }),
          ],
          column_gap=8.0,
        ),
        @ui.row(
          [
            @ui.button(@shared.tx("启动剪贴板监视"), on_click=fn() {
              match watcher.val {
                Some(_) =>
                  watch_out.set(
                    @shared.tx(
                      "监视已经在跑（改一下剪贴板试试）",
                    ),
                  )
                None => {
                  let w = @sys.cbw_start_watch(
                    fn(ms : Int32, f : () -> Unit) -> Unit {
                      match app.host.val {
                        Some(a) => ignore(a.timer(ms, f))
                        None => ()
                      }
                    },
                    interval_ms=800,
                    fn(text : String) -> Unit {
                      let t = if text.length() > 40 {
                        sp_clip_text(text, 40)
                      } else {
                        text
                      }
                      watch_out.set("剪贴板变了：\{t}")
                    },
                  )
                  watcher.val = Some(w)
                  watch_out.set(
                    @shared.tx(
                      "剪贴板监视已启动（800ms 轮询，仅 Linux X11）",
                    ),
                  )
                }
              }
            }),
            @ui.button(@shared.tx("停止监视"), variant=@ui.Text, on_click=fn() {
              match watcher.val {
                Some(w) => {
                  @sys.cbw_stop(w)
                  watcher.val = None
                  watch_out.set(@shared.tx("剪贴板监视已停止"))
                }
                None => watch_out.set(@shared.tx("监视本来就没起"))
              }
            }),
            @ui.text(
              @shared.tx("cbw_start_watch：宿主 timer 当排期通道"),
              class=[@style.text_secondary],
            ),
          ],
          column_gap=8.0,
          align_items=@yoga.AlignItems::Center,
        ),
        @ui.bind_label(plat_out, fn(s) { s }),
        @ui.bind_label(watch_out, fn(s) { s }),
      ],
      code=[
        "// 子进程（三平台）：命令 + 参数 + 超时，回 stdout 与退出码",
        "match @sys.pr_run(\"sh\", [\"-c\", \"echo hello\"], timeout_ms=2000) {",
        "  Ok(o) => println(\"{o.exit_code}: {o.stdout}\")", "  Err(e) => println(\"{e}\")",
        "}", "// 窗口管理（仅 Linux X11，走 wmctrl）", "match @sys.win_list() {",
        "  Ok(ws) => @sys.win_activate(ws[0].id)", "  Err(e) => ...", "}", "// 夜间色温（仅 Linux）",
        "@sys.nl_set_temperature(60)", "@sys.nl_reset()", "// 电源计划（Linux / Windows）",
        "@sys.pp_set(@sys.PowerProfile::PPerformance)", "// 剪贴板监视（仅 Linux X11）：排期通道由宿主 timer 给",
        "let w = @sys.cbw_start_watch(fn(ms, f) { app.timer(ms, f) }, cb=fn(t) { ... })",
        "@sys.cbw_stop(w)",
      ],
    ),
    @shared.section(
      "更新",
      "应用自更新",
      "「检查 → 有新版 → 下载 → 安装重启」的现成对话框(update_dialog):组件只管状态机与视图,网络/磁盘动作由调用方注入闭包。演示后端延时喂假结果走完全部状态(不碰网络与磁盘);真实后端用库侧 sys_update_actions 直连 @sys.update_*(拉本仓库 Release 的 update.json——CI 首跑 tag app-v0.1.0 之前是 404,失败提示也是链路的一部分;真实安装会替换文件并重启,别在没发布过的版本上点「重启并安装」);本地服务后端拉 scripts/update_local_server.py 起的本机清单(allow_http=true 放行明文,免 CI 免发布走全链路——先 mng package,再起脚本,装好旧版本应用后点它)。已知取舍:sys 走子进程同步执行,大文件下载期间界面停摆(异步执行器随平台线程批)。",
      [
        @ui.row(
          [
            @ui.button(@shared.tx("检查更新(演示)"), on_click=fn() {
              demo_open.set(true)
            }),
            @ui.button(
              @shared.tx("检查更新(真实清单)"),
              variant=@ui.Soft,
              on_click=fn() { real_open.set(true) },
            ),
            @ui.button(
              @shared.tx("检查更新(本地服务)"),
              variant=@ui.Soft,
              on_click=fn() { local_open.set(true) },
            ),
            @ui.text(
              @shared.tx("当前版本:演示版 0.3.1 / 打包口径 0.1.0"),
              class=[@style.text_secondary],
            ),
          ],
          column_gap=8.0,
          align_items=@yoga.AlignItems::Center,
        ),
        // 三棵对话框锚点(0 高占位,开时进浮层图层)
        // 演示框的「当前版本」取库版本号(与侧栏同源,见 main.mbt)
        @ui.update_dialog(
          demo_open,
          demo_flow,
          demo_actions,
          current_version="0.3.1",
        ),
        @ui.update_dialog(
          real_open,
          real_flow,
          real_actions,
          current_version=pkg_version,
        ),
        @ui.update_dialog(
          local_open,
          local_flow,
          local_actions,
          current_version=pkg_version,
        ),
      ],
      code=[
        "// 组件:状态机账本 + 动作注入,按钮触发动作、report 口收结果",
        "let flow = @ui.make_update_flow()", "let actions = @ui.sys_update_actions(",
        "  flow, \"https://…/releases/latest/download/update.json\", \"0.1.0\",",
        "  quit=fn() { a.quit() },  // 安装成功:relaunch 已发起,立刻退",
        ")", "@ui.update_dialog(open_store, flow, actions, current_version=\"0.1.0\")",
        "// 本地更新服务(测试):URL 换 http://127.0.0.1:8765/update.json,加 allow_http=true",
        "// 自定义调度(后台线程/子进程)就换掉 actions 里的三个闭包,",
        "// 组件面不动:flow.report_check / report_download / report_install",
      ],
    ),
  ]
}

///|
/// 本示例版本号(真实更新链路拿它比对清单,CI 按 app-v* 标签版本发 update.json)。
let pkg_version : String = "0.1.0"

///|
/// 真实清单地址:本仓库 Release 的 latest update.json(release-app 工作流出)。
const REAL_UPDATE_URL : String = "https://github.com/lb091188/moonbit-native-gui/releases/latest/download/update.json"

///|
/// 本地服务清单地址:scripts/update_local_server.py 默认端口起的本机明文清单。
const LOCAL_UPDATE_URL : String = "http://127.0.0.1:8765/update.json"

///|
/// 演示后端:延时喂假结果,不碰网络与磁盘——检查 0.6s 出「0.9.9」,
/// 下载 1.2s 出假载体,安装 0.9s 关框并冒提示(不真替换文件)。
fn demo_update_actions(
  flow : @ui.UpdateFlow,
  open : @base.Store[Bool],
  app : @shared.App,
) -> @ui.UpdateActions {
  {
    check: fn() {
      let _ = @shell.set_timeout(600, fn() {
        let m : @sys.UpdateManifest = {
          version: "0.9.9",
          notes: "演示后端编的新版本:走完全部状态,不会真下载。",
          pub_date: "2026-11-08T00:00:00Z",
          assets: [],
        }
        flow.report_check(Ok(Some(m)))
      })
    },
    download: fn() {
      let _ = @shell.set_timeout(1200, fn() {
        flow.report_download(Ok("/tmp/(演示)showcase-0.9.9.carrier"))
      })
    },
    install: fn() {
      let _ = @shell.set_timeout(900, fn() {
        open.set(false)
        app.toast_push(
          @shared.tx("演示安装完成:真实链路会替换文件并重启"),
          @ui.Success,
        )
      })
    },
  }
}

///|
/// 系统信息一次读完拼成一屏（读不到的项标注原因，不静默丢）。
fn read_sysinfo() -> String {
  let sb = StringBuilder()
  match @sys.si_os() {
    Ok(o) => {
      sb.write_string("系统：\{o.pretty_name}")
      if o.version_id.length() > 0 {
        sb.write_string("（\{o.version_id}）")
      }
      sb.write_string("\n")
    }
    Err(_) => sb.write_string("系统：本平台读不到发行版\n")
  }
  match @sys.si_machine() {
    Ok(m) => sb.write_string("机器：\{m.vendor} \{m.product}\n")
    Err(_) => sb.write_string("机器：本平台读不到\n")
  }
  match @sys.si_memory() {
    Ok(mm) =>
      sb.write_string(
        "内存：可用 \{mm.available_kb / 1024} MB / 共 \{mm.total_kb / 1024} MB\n",
      )
    Err(_) => sb.write_string("内存：本平台读不到\n")
  }
  match @sys.si_uptime() {
    Ok(u) => sb.write_string("开机：\{u.to_int()} 秒\n")
    Err(_) => sb.write_string("开机时长：本平台读不到\n")
  }
  sb.write_string("桌面：\{@sys.desktop_name()}")
  sb.to_string()
}

///|
/// 按字符截断到前 n 个（超出补省略号）：剪贴板回显用，避免长文本顶穿一行。
fn sp_clip_text(s : String, n : Int32) -> String {
  let buf = StringBuilder()
  let mut i = 0
  for ch in s {
    if i >= n {
      break
    }
    buf.write_char(ch)
    i = i + 1
  }
  if i >= n {
    buf.write_string("…")
  }
  buf.to_string()
}
