// web 壳层：页面装配与运行时驱动——web 环境的 shell + win 同位对接件。
//
// 装配序列（挂载点生命周期定案）：
//   查 #natigui-root（缺 = 宿主 html 不合规，出声不崩）→ 注入主题变量与组件
//   基础样式单 → 装 shell 的 timer 钩子（js setTimeout；anim 表据此走通用通道）
//   → 建无头同口径根控件并挂页面节点 → 映射器首帧全量建树 → 装 repaint 钩子
//   （置脏排 rAF，帧内 walk + diff + patch）。
//
// 帧口径：invalidate（Store 更新）只置脏 + 排 rAF；rAF 一拍做一次语义 walk，
// 表空即停的动画口径不变（anim 表经 shell timer 钩子自续）。

///|
/// 页面装配：把节点挂进 #natigui-root 并启动帧循环。返回是否成功
/// （挂载点缺失 / 重复装配给 false，调用方打印提示即可）。
pub fn mount_page(
  children : Array[@widget.Node],
  title~ : String = "",
  dark~ : Bool? = None,
) -> Bool {
  // 单例位：重复 mount 拒绝（同页多实例留挂载点 id 后缀约定，未实现）
  if g_page_armed.val {
    return false
  }
  if !@dommap.dom_query_exists("#natigui-root") {
    syslog_page(
      "挂载点 #natigui-root 不存在——宿主 html 必须显式 <body> 与挂载点（挂载点生命周期定案）",
    )
    return false
  }
  let root_el = @dommap.dom_query_el("#natigui-root")
  if title.length() > 0 {
    js_set_document_title(title)
  }
  // 主题：显式 dark 优先，否则跟 prefers-color-scheme；变量单注入一次
  let is_dark = match dark {
    Some(v) => v
    None => sysweb_prefers_dark()
  }
  @theme.theme_apply(
    if is_dark {
      @theme.dark_theme()
    } else {
      @theme.default_theme()
    },
  )
  inject_theme_style(is_dark)
  inject_base_style()
  // shell timer 钩子：js setTimeout 接进通用通道（anim 表 / 组件 timer 同走）
  @shell.set_timer_hooks(
    fn(ms : Int32, f : () -> Unit) -> Int32 {
      @dommap.js_set_timeout(ms, f)
      0
    },
    fn(_id : Int32) -> Unit {
      // js 侧句柄未回传，取消为空操作（web 端 timer 生命周期随页面）
      ()
    },
  )
  // 无头同口径根控件（不进 WindowHost；web 端没有原生窗）
  let root = @widget.Widget::new()
  root.kind = "Window"
  root.role = "window"
  // 撑满视口由 Mapper 根容器的 min-height:100vh 承载（yoga 无 vh 单位，
  // web 端不跑布局，min-height 落 CSS）
  root.node.set_flex_direction(@yoga.Column)
  root.node.set_width(@yoga.percent(100.0))
  @widget.mount_children(root, children)
  @widget.note_web_frame_root(root)
  let mapper = @dommap.Mapper::new(root_el)
  let _ = mapper.frame(root)
  // repaint 钩子：置脏排 rAF——一拍一帧，帧内 diff patch
  g_root.val = Some(root)
  g_mapper.val = Some(mapper)
  @widget.set_repaint_hook(fn() -> Unit { schedule_frame() })
  g_page_armed.val = true
  true
}

///|
/// 运行时单例位与句柄。
let g_page_armed : Ref[Bool] = Ref(false)

///|
let g_root : Ref[@widget.Widget?] = Ref(None)

///|
let g_mapper : Ref[@dommap.Mapper?] = Ref(None)

///|
let g_frame_armed : Ref[Bool] = Ref(false)

///|
/// 排一帧：已在飞不重排（rAF 天然合批）。
fn schedule_frame() -> Unit {
  if g_frame_armed.val {
    return
  }
  g_frame_armed.val = true
  @dommap.js_request_animation_frame(fn() -> Unit {
    g_frame_armed.val = false
    match (g_root.val, g_mapper.val) {
      (Some(root), Some(m)) => {
        let _ = m.frame(root)
        // anim 表的 tick 里再 invalidate 时由下一次置脏重新排帧（表空即停）
      }
      _ => ()
    }
  })
}

// ---- 样式单 ----

///|
/// 主题变量单：:root 的 token 变量（深浅切换 = 重注；dev 热更走同一入口）。
fn inject_theme_style(is_dark : Bool) -> Unit {
  let t = @theme.theme_current()
  let _ = t
  // 深浅切换单独重取主题（theme_apply 已落全局，这里现取现出）
  @dommap.js_inject_style(
    "natigui-theme-vars",
    @dommap.theme_css_vars(@theme.theme_current()),
  )
  ignore(is_dark)
}

///|
/// 组件基础样式单：按 kind 选择器承载组件的**内置观感**——native 端这些值
/// 硬编码在绘制闭包与 yoga 直调里（按钮高度 control_height、内边距 12、
/// 文本行高等），web 端由这份样式单对齐。token 全走 var(--…)。
fn inject_base_style() -> Unit {
  let css = @dommap.base_component_css()
  @dommap.js_inject_style("natigui-base", css)
}

// ---- 杂项 ----

///|
/// 页面级出声（console.warn；挂载点缺失这类装配期问题不弹 toast）。
extern "js" fn syslog_page(msg : String) -> Unit =
  #| (msg) => console.warn("[natigui]", msg)

///|
extern "js" fn js_set_document_title(t : String) -> Unit =
  #| (t) => { document.title = t }

///|
/// 深浅偏好经 sysweb 登记面查（web 原生能力接通面集中一处）。
fn sysweb_prefers_dark() -> Bool {
  @sysweb.prefers_dark()
}
