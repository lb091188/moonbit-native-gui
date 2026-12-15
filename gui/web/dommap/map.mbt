// DOM 映射器主体：控件树 → DOM 树翻译、帧尾语义 walk、三档 diff → patch。
//
// 口径（设计文档第一节定案）：
// - 布局归浏览器：不读几何列，不跑 yoga 排版；样式来自 `style_for(w)`（用户面）
//   与按 kind 选择器的组件基础样式单（内置观感面，随 dev 宿主页注入）。
// - patch 三档：文本 / 属性（样式串 + class + ARIA）/ 结构（按 widget id 对号）。
//   单帧合批：一拍 walk 出全部变更后连续 apply（DOM 原位更新，节点不重建——
//   焦点、滚动位、输入内容跨帧保留是底线；bind_node 重挂换 id 的子树按结构档
//   删旧建新，输入状态保活由批 2 表单批的原生受控组件承担）。
// - when / swap 的显隐走 display 切换（节点保留）；hover / focus 态由 CSS
//   伪类接管，不进 patch。

///|
/// 语义指纹：一帧 walk 对单个控件收集的全部「参与 diff」读数。
pub struct Snap {
  priv text : String
  priv css : String
  priv cls : String
  priv role : String
  priv state : String
  priv kids : Array[Int32]
}

///|
pub struct Mapper {
  /// 映射器自己的根容器（挂在挂载点内，语义树的第一层）。
  priv frame_el : Element
  /// 重排锚的哨兵（无锚时传它 + has_anchor=false）。
  priv sentinel : Element
  els : Map[Int32, Element]
  prev : Map[Int32, Snap]
}

///|
/// 建映射器：清空挂载点、注入根容器与 SVG 精灵占位（精灵块由 dev 构建期注入）。
pub fn Mapper::new(root_el : Element) -> Mapper {
  // 挂载点清空防双实例叠加（挂载点生命周期定案）
  el_clear_children(root_el)
  let frame = el_create("div")
  el_set_attr(frame, "id", "natigui-frame")
  el_set_style_prop(frame, "display", "flex")
  el_set_style_prop(frame, "flex-direction", "column")
  el_set_style_prop(frame, "min-height", "100vh")
  el_append(root_el, frame)
  { frame_el: frame, sentinel: frame, els: Map([]), prev: Map([]), }
}

///|
/// DOM 标签选型：按 kind 家族映射（设计文档第三节批 1 面）。
fn dom_tag_of(kind : String) -> String {
  if kind == "ui-button" {
    "button"
  } else if kind == "ui-text" {
    "span"
  } else {
    "div"
  }
}

///|
/// 单控件语义收集：文本面 / 样式串 / class 串 / ARIA / 显隐 / 子序。
fn snap_of(w : @widget.Widget) -> Snap {
  let text = match w.a11y_text_now() {
    Some(t) => t
    None => w.label
  }
  let mut css = style_to_css(@style.style_for(w))
  // 表单件尺寸口径：native 走 yoga 固定宽高，web 原生控件从 FormSpec 折进 CSS
  if w.form is Some(spec) {
    if spec.width.length() > 0 {
      css = css + "width:" + spec.width + ";"
    }
    if spec.height.length() > 0 {
      css = css + "height:" + spec.height + ";"
    }
  }
  // dev 热更覆盖层：来源类名的覆盖串按序叠加（mng dev web 推送，页面侧登记）
  if w.class_names.length() > 0 {
    for name in w.class_names.split(" ") {
      match @style.class_style_override(name.to_owned()) {
        Some(extra) => css = css + extra
        None => ()
      }
    }
  }
  if !w.visible {
    css = css + "display:none;"
  }
  // 结构语义 class：kind 本名（.ui-button 这类，基础样式单按它选）+ 来源类名
  let mut cls = w.kind
  if w.class_names.length() > 0 {
    cls = cls + " " + w.class_names
  }
  let state = match w.a11y_state_now() {
    Some((st, _v)) => st
    None => ""
  }
  let kids : Array[Int32] = []
  // 表单件在 DOM 侧是单个原生控件（叶节点），子件不参与 DOM 树
  if w.form is None {
    for k in w.kids {
      kids.push(k.id)
    }
  }
  { text, css, cls, role: w.role, state, kids, }
}

///|
/// "a|b" 拆两段（区间日期串收发用；无分隔符时第二段为空）。
fn split_pipe(s : String) -> (String, String) {
  match s.find("|") {
    Some(i) => (s[0:i].to_owned(), s[i + 1:].to_owned())
    None => (s, "")
  }
}

///|
/// 递归建子树（挂载期全量；结构档的新建也走这里）。
fn Mapper::build(
  self : Mapper,
  w : @widget.Widget,
  parent_el : Element,
) -> Element {
  // 表单件：原生控件直用（input 的键盘 / IME / 自动填充白给），值读写走
  // FormSpec 语义槽（用户输入经同一条 Store 通道回写——两端组件逻辑一套）
  if w.form is Some(spec) {
    let s = snap_of(w)
    // 区间日期：一个语义控件对应两个原生 date 输入（"start|end" 串收发）
    if spec.kind == "date-range" {
      let wrap = el_create("span")
      el_set_attr(wrap, "data-wid", w.id.to_string())
      el_set_attr(wrap, "data-kind", w.kind)
      if w.comp.length() > 0 {
        el_set_attr(wrap, "data-comp", w.comp)
      }
      if s.cls.length() > 0 {
        el_set_class(wrap, s.cls)
      }
      let want = (spec.value_get)()
      let (wa, wb) = split_pipe(want)
      let i0 = el_create("input")
      let i1 = el_create("input")
      el_set_attr(i0, "type", "date")
      el_set_attr(i1, "type", "date")
      el_set_attr(i0, "data-idx", "0")
      el_set_attr(i1, "data-idx", "1")
      el_set_value(i0, wa)
      el_set_value(i1, wb)
      let on_range = fn(_ev : DomEvent) -> Unit {
        (spec.value_set)(el_get_value(i0) + "|" + el_get_value(i1))
      }
      el_on(i0, "change", on_range)
      el_on(i1, "change", on_range)
      if !w.enabled {
        el_set_attr(i0, "disabled", "")
        el_set_attr(i1, "disabled", "")
      }
      el_append(wrap, i0)
      el_append(wrap, i1)
      el_set_style_text(wrap, s.css)
      let _ = self.els.set(w.id, wrap)
      let _ = self.prev.set(w.id, s)
      el_append(parent_el, wrap)
      return wrap
    }
    let is_checked = spec.kind == "checkbox" || spec.kind == "radio"
    let tag = if spec.kind == "textarea" {
      "textarea"
    } else if spec.kind == "select" {
      "select"
    } else {
      "input"
    }
    // checkbox / switch / radio：原生 input 外裹一层 label 承担可点文案（原生
    // 控件自身只是框/轨道，标签文字和点击区由 label 提供）
    let el = if is_checked { el_create("label") } else { el_create(tag) }
    el_set_attr(el, "data-wid", w.id.to_string())
    el_set_attr(el, "data-kind", w.kind)
    if w.comp.length() > 0 {
      el_set_attr(el, "data-comp", w.comp)
    }
    if s.cls.length() > 0 {
      el_set_class(el, s.cls)
    }
    if is_checked {
      let inp = el_create("input")
      el_set_attr(inp, "type", spec.kind)
      el_set_checked(inp, (spec.value_get)() == "true")
      // 勾选/单选走 change（用户点击/空格都会触发）；写回后由 Store 驱动重绘
      el_on(inp, "change", fn(_ev : DomEvent) -> Unit {
        (spec.value_set)(if el_get_checked(inp) { "true" } else { "false" })
      })
      if !w.enabled {
        el_set_attr(inp, "disabled", "")
      }
      el_append(el, inp)
      if s.text.length() > 0 {
        let lab = el_create("span")
        el_set_text(lab, s.text)
        el_append(el, lab)
      }
    } else {
      if spec.kind == "select" {
        // 原生 select：候选项按 options 落 <option>（value 与按钮文案同串）；
        // placeholder 非空时首项给空值占位（与 native 未选态同口径）
        if spec.placeholder.length() > 0 {
          let opt = el_create("option")
          el_set_attr(opt, "value", "")
          el_set_text(opt, spec.placeholder)
          el_append(el, opt)
        }
        for o in spec.options {
          let opt = el_create("option")
          el_set_attr(opt, "value", o)
          el_set_text(opt, o)
          el_append(el, opt)
        }
        el_set_value(el, (spec.value_get)())
        if !w.enabled {
          el_set_attr(el, "disabled", "")
        }
        // select 用 change 事件（选择即改值）
        el_on(el, "change", fn(_ev : DomEvent) -> Unit {
          (spec.value_set)(el_get_value(el))
        })
      } else {
        if tag == "input" {
          el_set_attr(el, "type", spec.kind)
        }
        if spec.placeholder.length() > 0 {
          el_set_attr(el, "placeholder", spec.placeholder)
        }
        if spec.read_only {
          el_set_attr(el, "readonly", "")
        }
        if spec.min.length() > 0 {
          el_set_attr(el, "min", spec.min)
        }
        if spec.max.length() > 0 {
          el_set_attr(el, "max", spec.max)
        }
        if spec.step.length() > 0 {
          el_set_attr(el, "step", spec.step)
        }
        if spec.kind == "color" {
          // 浏览器 color 控件不接受空串（落 #000000），与 Store 空值口径对齐
          let v = (spec.value_get)()
          el_set_value(el, if v.length() == 0 { "#000000" } else { v })
        } else {
          el_set_value(el, (spec.value_get)())
        }
        if !w.enabled {
          el_set_attr(el, "disabled", "")
        }
        // 用户输入 → FormSpec 写回（Store 单源）→ invalidate → 帧内受控同步
        el_on(el, "input", fn(_ev : DomEvent) -> Unit {
          (spec.value_set)(el_get_value(el))
        })
      }
    }
    el_set_style_text(el, s.css)
    if s.role.length() > 0 {
      el_set_attr(el, "role", s.role)
    }
    if s.state.length() > 0 {
      el_set_attr(el, "aria-checked", s.state)
    }
    let _ = self.els.set(w.id, el)
    let _ = self.prev.set(w.id, s)
    el_append(parent_el, el)
    return el
  }
  // 图标控件：svg + use 引精灵（svg 必须走 createElementNS——HTML 命名空间
  // 的 "svg" 是 UnknownElement，无渲染语义）
  if w.kind == "ui-icon" && w.icon_kind >= 0 {
    let el = el_create_svg()
    el_set_attr(el, "data-wid", w.id.to_string())
    el_set_attr(el, "data-kind", "ui-icon")
    if w.class_names.length() > 0 {
      el_set_class(el, w.class_names)
    }
    let s = snap_of(w)
    el_set_style_text(el, s.css)
    // viewBox 折算 0.88 光学边距：native 的 fill_icon_path 是 数字×s×0.88/1000
    // （内容占盒 88%），SVG 侧同观感 → viewBox 半宽 = 1000/0.88 ≈ 1136.36
    el_set_attr(el, "viewBox", "-1136.36 -1136.36 2272.73 2272.73")
    el_set_attr(el, "width", icon_size_px(w))
    el_set_attr(el, "height", icon_size_px(w))
    // d 串直接内联（<use> 引 symbol 的两级 viewBox 尺寸语义跨浏览器不稳，实测踩档；
    // 同图标多实例的体积优化留待实测读数再回精灵）
    el_set_inner_html(
      el,
      "<path fill=\"currentColor\" d=\"" + @icons.icon_d_at(w.icon_kind) + "\"/>",
    )
    let _ = self.els.set(w.id, el)
    let _ = self.prev.set(w.id, s)
    self.wire_events(w, el)
    el_append(parent_el, el)
    return el
  }
  let el = el_create(dom_tag_of(w.kind))
  // id 与 kind 落属性：devtools 定位与 keyed 对号共用
  el_set_attr(el, "data-wid", w.id.to_string())
  if w.kind.length() > 0 {
    el_set_attr(el, "data-kind", w.kind)
  }
  if w.comp.length() > 0 {
    el_set_attr(el, "data-comp", w.comp)
  }
  let s = snap_of(w)
  if s.cls.length() > 0 {
    el_set_class(el, s.cls)
  }
  if s.css.length() > 0 {
    el_set_style_text(el, s.css)
  }
  if s.role.length() > 0 {
    el_set_attr(el, "role", s.role)
  }
  if !w.enabled {
    el_set_attr(el, "aria-disabled", "true")
  }
  if s.text.length() > 0 {
    // 可见文本面：有原生可见文字的控件（文本件 / 按钮）进 textContent，
    // 其余（容器 / 输入件 / 图标）走 aria-label——native 端按钮文字是自绘的，
    // DOM 端 button 的可见文字就是 textContent（两端观感对齐的落点）
    let visible_text = w.kind == "ui-text" || w.role == "text" || w.kind == "ui-button"
    if visible_text {
      el_set_text(el, s.text)
    } else {
      el_set_attr(el, "aria-label", s.text)
    }
  }
  let _ = self.els.set(w.id, el)
  let _ = self.prev.set(w.id, s)
  for k in w.kids {
    let ke = self.build(k, el)
    el_append(el, ke)
  }
  self.wire_events(w, el)
  el_append(parent_el, el)
  el
}

///|
/// 交互接线（批 1 面）：button 类挂 click——DOM 命中天然最深，事件桥把 click
/// 翻译成 Down + Up 两投给 `on_pointer`（native 的 Up 落在自己范围内才算一次，
/// click 语义与之等价）；输入类控件的事件随批 2 表单批。
fn Mapper::wire_events(self : Mapper, w : @widget.Widget, el : Element) -> Unit {
  ignore(self)
  let interactive = w.kind == "ui-button" || w.role == "button"
  if interactive && w.on_pointer is Some(_) {
    let wid = w.id
    let _ = wid
    el_on(el, "click", fn(_ev : DomEvent) -> Unit {
      // 点击回调经控件回调表驱动：Store 更新 → invalidate → rAF 帧 → patch
      dispatch_click(w)
    })
  }
}

///|
/// 点击派发：投 Down + Up 给控件自己的 on_pointer（坐标按控件本地 0,0——
/// 组件的 Up 落点判定以 rect 为界，click 已保证落点在本元素内）。
/// 控件句柄不进闭包（引用环纪律）：经 id 从登记表取。
fn dispatch_click(w : @widget.Widget) -> Unit {
  match w.on_pointer {
    Some(f) => {
      let down : @widget.PointerEvent = {
        kind: @widget.Down,
        x: 0.0,
        y: 0.0,
        button: 0,
        mods: 0,
      }
      let up : @widget.PointerEvent = {
        kind: @widget.Up,
        x: 0.0,
        y: 0.0,
        button: 0,
        mods: 0,
      }
      let _ = f(w, down)
      let _ = f(w, up)
    }
    None => ()
  }
}

///|
/// 帧尾 walk + diff + patch：一拍收集变更后连续 apply。返回本拍变更数
/// （读数用，0 = 界面无变化）。
pub fn Mapper::frame(self : Mapper, root : @widget.Widget) -> Int32 {
  let mut changes = 0
  // walk：收集本帧全部快照（先 walk 后 apply——半帧抖动防线）
  let touched : Map[Int32, Snap] = Map([])
  let alive : Map[Int32, Bool] = Map([])
  let form_widgets : Array[@widget.Widget] = []
  let form_ids : Map[Int32, Bool] = Map([])
  fn walk(w : @widget.Widget, depth : Int32) -> Unit {
    ignore(depth)
    let s = snap_of(w)
    let _ = touched.set(w.id, s)
    let _ = alive.set(w.id, true)
    // 表单件收集：受控同步在 diff 后统一做（外部 Store 变化 → DOM value）
    if w.form is Some(_) {
      form_widgets.push(w)
      let _ = form_ids.set(w.id, true)
      // 表单件是叶节点：子件不进 DOM 遍历
      return
    }
    for k in w.kids {
      walk(k, 0)
    }
  }

  walk(root, 0)
  // 结构档：从根开始对号（新序里存在的复用、消失的摘除、新增的建）
  changes += self.reconcile(root, self.frame_el, touched, alive)
  // 文本 / 属性档：逐个 touched 比对上帧
  for id, s in touched {
    match self.prev.get(id) {
      Some(old) => {
        if old.text != s.text && !form_ids.contains(id) {
          match self.els.get(id) {
            Some(el) => el_set_text(el, s.text)
            None => ()
          }
          changes += 1
        }
        if old.css != s.css {
          match self.els.get(id) {
            Some(el) => el_set_style_text(el, s.css)
            None => ()
          }
          changes += 1
        }
        if old.cls != s.cls {
          match self.els.get(id) {
            Some(el) => el_set_class(el, s.cls)
            None => ()
          }
          changes += 1
        }
        if old.role != s.role {
          match self.els.get(id) {
            Some(el) =>
              if s.role.length() > 0 {
                el_set_attr(el, "role", s.role)
              } else {
                el_remove_attr(el, "role")
              }
            None => ()
          }
          changes += 1
        }
        if old.state != s.state && s.state.length() > 0 {
          match self.els.get(id) {
            Some(el) => el_set_attr(el, "aria-checked", s.state)
            None => ()
          }
          changes += 1
        }
      }
      None => changes += 1
    }
    let _ = self.prev.set(id, s)
  }
  // 摘除死账：上帧在、本帧不在树上的控件
  let dead : Array[Int32] = []
  for id, _s in self.prev {
    if !alive.contains(id) {
      dead.push(id)
    }
  }
  for id in dead {
    let _ = self.els.remove(id)
    let _ = self.prev.remove(id)
  }
  // 表单受控同步：想要值（Store/Editor）≠ DOM value 时才写——用户键入路径
  // 两侧一致不回写（防光标跳）；外部写 Store（重置按钮等）经此落到控件
  for w in form_widgets {
    match (self.els.get(w.id), w.form) {
      (Some(el), Some(spec)) => {
        let want = (spec.value_get)()
        if spec.kind == "checkbox" || spec.kind == "radio" {
          let inp = el_query_child(el, "input")
          let want_on = want == "true"
          if el_get_checked(inp) != want_on {
            el_set_checked(inp, want_on)
            changes += 1
          }
        } else if spec.kind == "date-range" {
          let i0 = el_query_child(el, "input[data-idx=\"0\"]")
          let i1 = el_query_child(el, "input[data-idx=\"1\"]")
          let dom_v = el_get_value(i0) + "|" + el_get_value(i1)
          if dom_v != want {
            let (wa, wb) = split_pipe(want)
            el_set_value(i0, wa)
            el_set_value(i1, wb)
            changes += 1
          }
        } else if spec.kind == "color" {
          // color 控件值小写归一 + 空值映射 #000000（见 build 分支）
          let dom_v = el_get_value(el).to_lower()
          let want_dom = if want.length() == 0 {
            "#000000"
          } else {
            want.to_lower()
          }
          if dom_v != want_dom {
            el_set_value(el, want_dom)
            changes += 1
          }
        } else {
          let dom_v = el_get_value(el)
          if dom_v != want {
            el_set_value(el, want)
            changes += 1
          }
        }
      }
      _ => ()
    }
  }
  changes
}

///|
/// 结构对号：按 widget id 对号入座（widget id 即 key）。复用节点按新序重排、
/// 新 id 递归建、消失 id 摘除。返回变更数。
fn Mapper::reconcile(
  self : Mapper,
  w : @widget.Widget,
  parent_el : Element,
  touched : Map[Int32, Snap],
  alive : Map[Int32, Bool],
) -> Int32 {
  let mut changes = 0
  // 自身节点确保存在
  let self_el = match self.els.get(w.id) {
    Some(el) => el
    None => {
      changes += 1
      let _ = self.build(w, parent_el)
      return changes
    }
  }
  // 表单件叶节点：不再下探子件
  if w.form is Some(_) {
    return changes
  }
  // 子序对号：目标序 = w.kids 的 id 序
  let target = touched.get_or_default(w.id, snap_of(w)).kids
  // 摘除不在新序的
  match self.prev.get(w.id) {
    Some(old) =>
      for oid in old.kids {
        if !target.contains(oid) {
          match self.els.get(oid) {
            Some(oe) => {
              el_remove(parent_el, oe)
              changes += 1
            }
            None => ()
          }
          self.drop_subtree(oid, alive)
        }
      }
    None => ()
  }
  // 按新序重排（从后往前 insertBefore：anchor 链成目标序）
  // anchor 哨兵形态：has_anchor=false 时 js 侧按 append 处理
  let mut anchor = self.sentinel
  let mut has_anchor = false
  let mut i = target.length() - 1
  while i >= 0 {
    let kid_id = target[i]
    match self.els.get(kid_id) {
      Some(ke) => {
        el_insert_before2(parent_el, ke, has_anchor, anchor)
        anchor = ke
        has_anchor = true
      }
      None =>
        // 新建：找 widget 子件递归 build（插到锚前）
        for k in w.kids {
          if k.id == kid_id {
            let ne = self.build(k, parent_el)
            el_insert_before2(parent_el, ne, has_anchor, anchor)
            anchor = ne
            has_anchor = true
            changes += 1
            break
          }
        }
    }
    i -= 1
  }
  // 递归子件
  for k in w.kids {
    changes += self.reconcile(k, self_el, touched, alive)
  }
  changes
}

///|
/// 图标盒子边长 → px 串（Widget 语义槽记录的构造参数；0 回落 16 缺省）。
fn icon_size_px(w : @widget.Widget) -> String {
  let size = if w.icon_size > 0.0 { w.icon_size } else { 16.0 }
  let r = size.round()
  if size == r {
    return r.to_int().to_string()
  }
  size.to_string()
}

///|
/// 摘除子树的登记账（DOM 节点由父层 remove，登记表随账清）。
fn Mapper::drop_subtree(
  self : Mapper,
  id : Int32,
  alive : Map[Int32, Bool],
) -> Unit {
  let _ = alive.set(id, false)
  let _ = self.els.remove(id)
  let _ = self.prev.remove(id)
}
