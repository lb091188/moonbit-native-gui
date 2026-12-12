// 浮层宿主：整窗覆盖的图层 + 已开浮层栈。
//
// 两条设计取舍（都为了不打扰内容的事件流）：
// ① **空图层不可见**——`display:none` 的控件不在任何命中路径上，所以没有浮层时
//    点击原样落到内容控件；一旦开了第一层就把图层置可见并**立刻重排一次**（图层
//    此前不可见、矩形还是清零的，不重排就换算不出它自己的原点），这样浮层按窗口
//    坐标摆位时能把图层原点扣掉。
// ② **点浮层外的策略随最上层浮层声明**——图层是浮层的父控件，浮层内部被点时
//    最深的命中者是浮层里的控件（事件往上冒时图层会看到坐标落在子浮层内，于是
//    不关）；点在所有子浮层之外时最深命中者就是图层本身。默认（菜单/对话框这类
//    模态语义）**收起最上面一层并消费掉这次按下**；声明「放行」的浮层（轻提示这
//    类无点外收起语义的）**不消费**，这一击穿到底下的页面控件——否则轻提示在屏
//    那两秒点按钮既无反应、提示还被这一击误收（2026-10-15 真机反馈）。多层叠开
//    只看最上层：轻提示压在对话框上时点外会穿到页面而不关对话框，记档取舍。
//
// 图层坐标口径：图层是根控件的绝对定位子控件（insets 全 0 → 铺满根的 padding 盒），
// 所以「窗口坐标 → 图层坐标」只差一个图层原点。

///|
/// 浮层句柄取号：进程级递增。多窗形态每窗一套浮层栈，若各自从 1 数起，
/// 「a 窗的 1 号」与「b 窗的 1 号」会在诊断与跨窗排查里撞号。
let overlay_next_cid : Ref[Int32] = Ref(0)

///|
fn overlay_cid() -> Int32 {
  overlay_next_cid.val = overlay_next_cid.val + 1
  overlay_next_cid.val
}

///|
/// 浮层宿主：持有根控件（开层时要立刻重排）与图层、已开浮层栈。
pub(all) struct OverlayHost {
  root : Widget
  layer : Widget
  mut items : Array[OverlayItem]
}

///|
/// 一层已开浮层：句柄、包裹控件、「点浮层外」的策略——`dismiss=true` 收起并消费
/// 这一击（菜单/对话框的模态语义），`false` 放行给底下的页面控件（轻提示）。
/// `full` 另表「铺满整窗的遮罩档」（对话框/消息框走 `overlay_show_full`）：这一层
/// 开着时**焦点链只收它子树**，见 `WindowHost::sync_focus`。
pub(all) struct OverlayItem {
  id : Int32
  w : Widget
  dismiss : Bool
  full : Bool
}

///|
/// 焦点链归属：有「铺满遮罩档」浮层（对话框/消息框）开着时是**那一层的子树**，
/// 否则整棵树。其上再叠的轻提示/气泡不改变归属——弹框还开着，焦点就不该回到
/// 被遮住的页面。宿主每次对齐焦点栈都问它（见 `WindowHost::sync_focus`）。
pub fn OverlayHost::focus_root(self : OverlayHost) -> Widget? {
  let mut i = self.items.length() - 1
  while i >= 0 {
    if self.items[i].full {
      return Some(self.items[i].w)
    }
    i = i - 1
  }
  None
}

///|
/// 建宿主并把图层挂到根控件最后（后画在上），图层默认不可见。
pub fn make_overlay_host(root : Widget) -> OverlayHost {
  let layer = Widget::new()
  layer.kind = "OverlayLayer"
  // 图层铺满整窗、又要收「点外收起」的那一击：点击照常命中它，
  // 悬停让给下面的页面控件（否则锚点的 hover 会被图层夺走 ——
  // 开关提示会在指针微动时反复开合、下拉触发件的 hover 底色闪）
  layer.hover_transparent = true
  layer.node.set_position(@yoga.Absolute)
  layer.node.set_top(@yoga.fixed(0.0))
  layer.node.set_left(@yoga.fixed(0.0))
  layer.node.set_right(@yoga.fixed(0.0))
  layer.node.set_bottom(@yoga.fixed(0.0))
  layer.set_visible(false)
  root.append_child(layer)
  let host : OverlayHost = { root, layer, items: [], }
  layer.on_pointer = Some(fn(self : Widget, ev : PointerEvent) -> Bool {
    let inside = {
      let ax = ev.x + self.rect.x
      let ay = ev.y + self.rect.y
      let mut hit = false
      for k in self.kids {
        if k.visible && k.rect.contains(ax, ay) {
          hit = true
        }
      }
      hit
    }
    match ev.kind {
      // 按下与抬起都消费（不让这一击漏到内容里），**收起放在抬起**：
      // 若放在按下，同一击的抬起会重新命中触发件、把刚关掉的浮层又打开。
      // 点在浮层之外且最上层声明「放行」时例外：按下就不消费——这一击会由
      // 底下的页面控件接住（按下即捕获），图层的抬起分支自然不会再走到。
      Down => if inside { true } else { overlay_top_dismiss(self) }
      Up => {
        if !inside {
          overlay_hide_top()
        }
        true
      }
      _ => false
    }
  })
  host
}

///|
/// 浮层宿主的取用通道。单窗形态直接给一个宿主（`set_overlay_host`）；多窗形态
/// 由宿主层装成「取当前窗的宿主」（`set_overlay_provider`）——浮层开在用户正在
/// 操作的那扇窗上，而不是固定第一扇。
let overlay_slot : Ref[() -> OverlayHost?] = Ref(fn() { None })

///|
/// 安装浮层宿主（`WindowHost::new` 调用；无宿主时所有浮层 API 都是空操作）。
pub fn set_overlay_host(h : OverlayHost) -> Unit {
  overlay_slot.val = fn() -> OverlayHost? { Some(h) }
}

///|
/// 安装浮层宿主的取用函数（多窗宿主用；调用方自己保证返回当前窗的宿主）。
pub fn set_overlay_provider(f : () -> OverlayHost?) -> Unit {
  overlay_slot.val = f
}

///|
fn overlay_host() -> OverlayHost? {
  (overlay_slot.val)()
}

///|
/// 最上层浮层是否「点外收起」。没有浮层时给 true（图层本不可见，防御值）。
fn overlay_top_dismiss(layer : Widget) -> Bool {
  let _ = layer
  match overlay_host() {
    None => true
    Some(h) =>
      if h.items.length() == 0 {
        true
      } else {
        h.items[h.items.length() - 1].dismiss
      }
  }
}

///|
/// 已开浮层数（诊断与测试用）。
pub fn overlay_count() -> Int32 {
  let layer_n = match overlay_host() {
    Some(h) => h.items.length()
    None => 0
  }
  layer_n + overlay_native_count()
}

///|
/// 当前窗已开浮层的句柄，按开层先后排列（排在后的画在上）。句柄是**进程级**
/// 递增的（多窗各自从 1 数起会撞号），所以调用方拿返回值、不要把数字写死。
pub fn overlay_ids() -> Array[Int32] {
  match overlay_host() {
    Some(h) => {
      let out : Array[Int32] = []
      for it in h.items {
        out.push(it.id)
      }
      out
    }
    None => []
  }
}

///|
/// 最上面一层的句柄（没有浮层给 0，与「查不到」的返回值同形）。
pub fn overlay_top_id() -> Int32 {
  match overlay_host() {
    Some(h) =>
      if h.items.length() > 0 {
        h.items[h.items.length() - 1].id
      } else {
        0
      }
    None => 0
  }
}

///|
/// 图层当前是否可见（有浮层就该可见）。
pub fn overlay_visible() -> Bool {
  let native = overlay_native_count() > 0
  let layer = match overlay_host() {
    Some(h) => h.layer.visible
    None => false
  }
  native || layer
}

///|
/// 弹层收位的纯规则（图层档）：请求位 `(x, y)` 配尺寸 `(w, h)` 越出图层边界
/// `(bounds_w, bounds_h)` 时，有锚点就先翻到锚点另一侧（下方放不下就顶到锚点上方、
/// 右方放不下就与锚点右缘对齐），翻完仍越界（弹层比可用空间还大）就钳回边界内——
/// 宁可压住锚点，也不把弹层切成半截。没锚点（轻提示、右键菜单）只钳不翻。
/// 边界给 0 视为未知，一律原样返回。
pub fn popup_fit(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  bounds_w : Double,
  bounds_h : Double,
  anchor~ : Rect? = None,
) -> (Double, Double) {
  let mut px = x
  let mut py = y
  match anchor {
    Some(a) => {
      if bounds_h > 0.0 && py + h > bounds_h {
        // 请求位就是「锚点下缘 + 间距」，间距从两者之差里还原，翻上去同间距
        let gap = (y - (a.y + a.h)).max(0.0)
        py = (a.y - h - gap).max(0.0)
      }
      if bounds_w > 0.0 && px + w > bounds_w {
        px = (a.x + a.w - w).max(0.0)
      }
    }
    None => ()
  }
  if bounds_w > 0.0 {
    px = px.min((bounds_w - w).max(0.0))
  }
  if bounds_h > 0.0 {
    py = py.min((bounds_h - h).max(0.0))
  }
  (px, py)
}

///|
/// 在窗口坐标 `(x, y)` 处开一层浮层，内容挂在图层里的一个绝对定位包裹控件上。
/// 返回句柄；没有宿主时返回 0（浮层不出现）。
///
/// `anchor` 给触发件在窗口坐标里的矩形：弹层量完尺寸后按图层边界收位（见
/// `popup_fit`），贴窗口底边的下拉因此翻到上方而不是被切掉。不给就只在越界时钳位。
pub fn overlay_show_at(
  content : Node,
  x : Double,
  y : Double,
  dismiss_on_outside~ : Bool = true,
  anchor~ : Rect? = None,
) -> Int32 {
  match overlay_host() {
    None => 0
    Some(h) => {
      let cid = overlay_cid()
      let native = overlay_native_tier()
      if g_native_probe_on.val {
        (g_native_probe.val)(
          "POPUP-REQ cid=\{cid} tier=\{if native { 1 } else { 0 }} req=(\{x.round().to_int()},\{y.round().to_int()})",
        )
      }
      if native &&
        overlay_native_open(
          cid, content, x, y, 0.0, 0.0, false, dismiss_on_outside,
        ) {
        // 原生档：所在窗有网页区，图层盖不住，改开真窗口（见 overlay_native.mbt）
        invalidate()
        return cid
      }
      if h.items.length() == 0 {
        h.layer.set_visible(true)
      }
      // 图层此前可能是不可见的（矩形清零），摆位前先让它按当前布局就位
      h.root.relayout(h.root.rect.w, h.root.rect.h)
      let wrap = Widget::new()
      wrap.kind = "Popup"
      wrap.node.set_position(@yoga.Absolute)
      wrap.node.set_left(@yoga.fixed(x - h.layer.rect.x))
      wrap.node.set_top(@yoga.fixed(y - h.layer.rect.y))
      let _ = content.mount_into(wrap)
      h.layer.append_child(wrap)
      // 弹层尺寸要挂进树并布局一次才量得出，量完再按图层边界收位
      h.root.relayout(h.root.rect.w, h.root.rect.h)
      let lx = x - h.layer.rect.x
      let ly = y - h.layer.rect.y
      let local_anchor : Rect? = match anchor {
        Some(a) =>
          Some({
            x: a.x - h.layer.rect.x,
            y: a.y - h.layer.rect.y,
            w: a.w,
            h: a.h,
          })
        None => None
      }
      let (fx, fy) = popup_fit(
        lx,
        ly,
        wrap.rect.w,
        wrap.rect.h,
        h.layer.rect.w,
        h.layer.rect.h,
        anchor=local_anchor,
      )
      wrap.node.set_left(@yoga.fixed(fx))
      wrap.node.set_top(@yoga.fixed(fy))
      h.root.relayout(h.root.rect.w, h.root.rect.h)
      if g_native_probe_on.val {
        (g_native_probe.val)(
          "POPUP-LAYER cid=\{cid} fit=(\{fx.round().to_int()},\{fy.round().to_int()}) size=(\{wrap.rect.w.round().to_int()},\{wrap.rect.h.round().to_int()}) bounds=(\{h.layer.rect.w.round().to_int()},\{h.layer.rect.h.round().to_int()})",
        )
      }
      h.items.push({
        id: cid,
        w: wrap,
        dismiss: dismiss_on_outside,
        full: false,
      })
      invalidate()
      cid
    }
  }
}

///|
/// 开一层**铺满窗口**的浮层（insets 全 0，内容自己决定怎么用这块地方）：
/// 对话框的遮罩、整屏面板都用它。
pub fn overlay_show_full(content : Node) -> Int32 {
  match overlay_host() {
    None => 0
    Some(h) => {
      let cid = overlay_cid()
      if overlay_native_tier() {
        // 铺满档（对话框遮罩）在原生档下按 owner 的内容区大小开一扇窗
        match host_active() {
          None => return 0
          Some(a) => {
            let (sw, sh) = a.window().size()
            if overlay_native_open(
                cid,
                content,
                0.0,
                0.0,
                sw.to_double(),
                sh.to_double(),
                true,
                false,
              ) {
              invalidate()
              return cid
            }
            return 0
          }
        }
      }
      if h.items.length() == 0 {
        h.layer.set_visible(true)
      }
      h.root.relayout(h.root.rect.w, h.root.rect.h)
      let wrap = Widget::new()
      wrap.kind = "Sheet"
      wrap.node.set_position(@yoga.Absolute)
      wrap.node.set_top(@yoga.fixed(0.0))
      wrap.node.set_left(@yoga.fixed(0.0))
      wrap.node.set_right(@yoga.fixed(0.0))
      wrap.node.set_bottom(@yoga.fixed(0.0))
      let _ = content.mount_into(wrap)
      h.layer.append_child(wrap)
      h.items.push({ id: cid, w: wrap, dismiss: true, full: true, })
      invalidate()
      cid
    }
  }
}

///|
/// 移动一层浮层到窗口坐标 `(x, y)`（图层档）。原生档那扇弹层窗的位置开出来就归
/// 窗口系统管，这里对它返回 false、不作移动。
pub fn overlay_set_pos(id : Int32, x : Double, y : Double) -> Bool {
  match overlay_host() {
    None => false
    Some(h) => {
      let mut ok = false
      for it in h.items {
        if it.id == id {
          it.w.node.set_left(@yoga.fixed(x - h.layer.rect.x))
          it.w.node.set_top(@yoga.fixed(y - h.layer.rect.y))
          ok = true
        }
      }
      if ok {
        invalidate()
      }
      ok
    }
  }
}

///|
/// 关掉指定浮层（句柄 0 或不存在时空操作）；关完最后一层就收起图层。
pub fn overlay_hide(id : Int32) -> Unit {
  if overlay_native_close(id) {
    // 原生档：关掉那扇弹层窗就完事，不碰图层栈
    invalidate()
    return
  }
  match overlay_host() {
    None => ()
    Some(h) => {
      let kept : Array[OverlayItem] = []
      for it in h.items {
        if it.id == id {
          let _ = h.layer.remove_child(it.w)
        } else {
          kept.push(it)
        }
      }
      h.items = kept
      if h.items.length() == 0 {
        h.layer.set_visible(false)
      }
      invalidate()
    }
  }
}

///|
/// 关掉最上面一层（点浮层外收起用）。图层栈为空而原生档浮层开着（带网页区的
/// 窗，弹层走真窗口档，弹层内容不在任何图层栈里）时关最新那扇弹层窗——关窗
/// 挪 0ms 延时：调用点（菜单项点击等）就在弹层自己窗的派发现场里，当场拆窗
/// 等于派发中途拆派发所在的窗（与 Esc 收起同一口径）。
pub fn overlay_hide_top() -> Unit {
  match overlay_host() {
    Some(h) =>
      if h.items.length() > 0 {
        overlay_hide(h.items[h.items.length() - 1].id)
        return
      }
    None => ()
  }
  let top = overlay_native_top()
  if top != 0 {
    let _ = @shell.set_timeout(0, fn() -> Unit {
      let _ = overlay_native_close(top)
      invalidate()
    })
  }
}

///|
/// 关掉全部浮层。
pub fn overlay_clear() -> Unit {
  overlay_close_all_native()
  match overlay_host() {
    Some(h) => {
      for it in h.items {
        let _ = h.layer.remove_child(it.w)
      }
      h.items = []
      h.layer.set_visible(false)
      invalidate()
    }
    None => ()
  }
}

///|
/// 把本宿主的图层挪回最后一个子控件（后画的覆盖在前、命中也最先，浮层必须始终
/// 压在内容之上）。多窗形态每窗有自己的图层，挂完内容要升的是**自己**那层的。
/// 名字不叫 `raise`：那是 MoonBit 的关键字，`Type::raise` 直接解析不过去。
pub fn OverlayHost::raise_layer(self : OverlayHost) -> Unit {
  let idx = self.root.index_of(self.layer)
  let n = self.root.children().length()
  if idx >= 0 && idx < n - 1 {
    self.root.move_child(idx, n - 1)
  }
}

///|
/// 把**当前窗**的图层挪回最后（`WindowHost::mount` 之后调用）。
pub fn overlay_raise() -> Unit {
  match overlay_host() {
    Some(h) => h.raise_layer()
    None => ()
  }
}

///|
/// 指定浮层的包裹控件（诊断与测试用：浮层内容挂在它的子控件里）。
pub fn overlay_root_of(id : Int32) -> Widget? {
  match overlay_host() {
    Some(h) => {
      for it in h.items {
        if it.id == id {
          return Some(it.w)
        }
      }
      None
    }
    None => None
  }
}

///|
/// 指定浮层在窗口坐标里的矩形（诊断与测试用）。
pub fn overlay_rect_of(id : Int32) -> Rect? {
  match overlay_host() {
    Some(h) => {
      for it in h.items {
        if it.id == id {
          let r = it.w.rect
          return Some({
            x: r.x + h.layer.rect.x,
            y: r.y + h.layer.rect.y,
            w: r.w,
            h: r.h,
          })
        }
      }
      None
    }
    None => None
  }
}
