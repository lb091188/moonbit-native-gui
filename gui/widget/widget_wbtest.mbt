// 控件宿主回归：绝对矩形折算、命中优先级与显隐、事件本地化与冒泡、
// 按键按焦点 id 定位、绘制遍历的平移与裁剪。全程无头（位图在内存里）。

///|
test "内边距四边独立：上/右/下/左各自进子控件坐标与内容尺寸" {
  let root = column(sized(Widget::new(), 200.0, 100.0))
  let kid = sized(Widget::new(), 100.0, 40.0)
  root.append_child(kid)
  root.set_padding(top=6.0, right=2.0, bottom=3.0, left=10.0)
  root.relayout(200.0, 100.0)
  assert_eq((kid.rect.x, kid.rect.y), (10.0, 6.0))

  // 没给的边按 0：只给 left 时 y 不偏移
  let flat = column(sized(Widget::new(), 200.0, 100.0))
  let flat_kid = sized(Widget::new(), 100.0, 40.0)
  flat.append_child(flat_kid)
  flat.set_padding(left=12.0)
  flat.relayout(200.0, 100.0)
  assert_eq((flat_kid.rect.x, flat_kid.rect.y), (12.0, 0.0))

  // 四边同值简写与逐边写法等价
  let all = column(sized(Widget::new(), 200.0, 100.0))
  let all_kid = sized(Widget::new(), 100.0, 40.0)
  all.append_child(all_kid)
  all.set_padding_all(5.0)
  all.relayout(200.0, 100.0)
  assert_eq((all_kid.rect.x, all_kid.rect.y), (5.0, 5.0))
}

///|
fn sized(w : Widget, width : Double, height : Double) -> Widget {
  w.node.set_width(@yoga.fixed(width))
  w.node.set_height(@yoga.fixed(height))
  w
}

///|
fn column(w : Widget) -> Widget {
  w.node.set_flex_direction(@yoga.Column)
  w
}

///|
/// Option[Widget] 比不了 `==`（Widget 带闭包字段、Eq 派生不出来），
/// 一律换成取 id：命中不到给 -1。
fn hit_id(w : Widget, x : Double, y : Double) -> Int32 {
  match w.hit_test(x, y) {
    Some(k) => k.id
    None => -1
  }
}

///|
fn find_id(w : Widget, id : Int32) -> Int32 {
  match w.find_by_focus_id(id) {
    Some(k) => k.id
    None => -1
  }
}

///|
test "relayout 把父子相对偏移折算成窗口绝对矩形" {
  let root = column(Widget::new())
  let _ = sized(root, 200.0, 100.0)
  let a = sized(Widget::new(), 100.0, 40.0)
  let b = sized(Widget::new(), 100.0, 60.0)
  root.append_child(a)
  root.append_child(b)
  a.node.set_padding_left(@yoga.fixed(10.0))
  let inner = sized(Widget::new(), 20.0, 20.0)
  a.append_child(inner)

  root.relayout(200.0, 100.0)
  assert_eq(
    (root.rect.x, root.rect.y, root.rect.w, root.rect.h),
    (0.0, 0.0, 200.0, 100.0),
  )
  assert_eq((a.rect.x, a.rect.y, a.rect.w, a.rect.h), (0.0, 0.0, 100.0, 40.0))
  assert_eq((b.rect.x, b.rect.y, b.rect.w, b.rect.h), (0.0, 40.0, 100.0, 60.0))
  // 父控件的 padding 要进到子控件的绝对坐标里（只在这一处折算）
  assert_eq(
    (inner.rect.x, inner.rect.y, inner.rect.w, inner.rect.h),
    (10.0, 0.0, 20.0, 20.0),
  )
}

///|
test "命中取最深、同层后画者优先、出界与隐藏都不命中" {
  let root = sized(Widget::new(), 200.0, 200.0)
  let first = sized(Widget::new(), 100.0, 100.0)
  root.append_child(first)
  // 后追加 + 绝对定位覆盖在同一片区域：命中要取到它（后画在上）
  let last = sized(Widget::new(), 100.0, 100.0)
  last.node.set_position(@yoga.Absolute)
  last.node.set_top(@yoga.fixed(0.0))
  last.node.set_left(@yoga.fixed(0.0))
  last.node.set_padding_left(@yoga.fixed(20.0))
  last.node.set_padding_top(@yoga.fixed(20.0))
  root.append_child(last)
  let leaf = sized(Widget::new(), 20.0, 20.0)
  last.append_child(leaf)
  root.relayout(200.0, 200.0)
  assert_eq((leaf.rect.x, leaf.rect.y), (20.0, 20.0))

  assert_eq(hit_id(root, 25.0, 25.0), leaf.id)
  assert_eq(hit_id(root, 60.0, 60.0), last.id)
  assert_eq(hit_id(root, 150.0, 150.0), root.id)
  assert_eq(hit_id(root, 200.0, 50.0), -1)
  assert_eq(hit_id(root, -1.0, 50.0), -1)

  // 零尺寸控件不命中（半开区间，w/h 为 0 直接否）
  let zero = sized(Widget::new(), 0.0, 0.0)
  zero.node.set_position(@yoga.Absolute)
  root.append_child(zero)
  root.relayout(200.0, 200.0)
  assert_eq(zero.rect.w, 0.0)
  assert_eq(hit_id(zero, 0.0, 0.0), -1)

  // 隐藏：自身与后代都不命中、也不占位
  last.set_visible(false)
  root.relayout(200.0, 200.0)
  assert_eq(leaf.rect.w, 0.0)
  assert_eq(hit_id(last, 60.0, 60.0), -1)
  last.set_visible(true)
}

///|
test "指针事件：本地坐标换算 + 沿祖先链冒泡 + 消费即停" {
  let root = column(Widget::new())
  let _ = sized(root, 100.0, 100.0)
  let mid = sized(Widget::new(), 80.0, 40.0)
  let leaf = sized(Widget::new(), 20.0, 20.0)
  root.append_child(mid)
  mid.append_child(leaf)
  root.relayout(100.0, 100.0)

  let order : Array[String] = []
  leaf.on_pointer = Some(fn(_widget : Widget, ev : PointerEvent) -> Bool {
    // 三棵树原点都在 (0,0)：本地坐标应与窗口坐标相同（有偏移的树见下一条用例）
    order.push("leaf@\{ev.x.to_string()},\{ev.y.to_string()}")
    false
  })
  mid.on_pointer = Some(fn(_widget : Widget, ev : PointerEvent) -> Bool {
    order.push("mid@\{ev.x.to_string()},\{ev.y.to_string()}")
    false
  })
  root.on_pointer = Some(fn(_widget : Widget, ev : PointerEvent) -> Bool {
    order.push("root@\{ev.x.to_string()},\{ev.y.to_string()}")
    true
  })
  let handled = root.dispatch_pointer({
    kind: Down,
    x: 15.0,
    y: 15.0,
    button: 1,
    mods: 0,
  })
  assert_eq(handled, true)
  assert_eq(order.length(), 3)
  assert_eq(order[0], "leaf@15,15")
  assert_eq(order[1], "mid@15,15")
  // 命中点 (15,15)：leaf 原点 (0,0)? —— leaf 在 mid 内、mid 在 root 内均为 (0,0) 起，
  // 故三者本地坐标相同；下面用带偏移的一棵树的断言区分平移是否生效

  // 消费即停：leaf 返回 true 时父层不见事件
  let order2 : Array[String] = []
  leaf.on_pointer = Some(fn(_widget : Widget, _ev : PointerEvent) -> Bool {
    order2.push("leaf")
    true
  })
  mid.on_pointer = Some(fn(_widget : Widget, _ev : PointerEvent) -> Bool {
    order2.push("mid")
    true
  })
  assert_eq(
    root.dispatch_pointer({ kind: Up, x: 15.0, y: 15.0, button: 1, mods: 0, }),
    true,
  )
  assert_eq(order2.length(), 1)
  assert_eq(order2[0], "leaf")
}

///|
test "指针本地坐标随控件原点平移（有偏移的一棵树）" {
  let root = column(Widget::new())
  let _ = sized(root, 100.0, 100.0)
  let spacer = sized(Widget::new(), 100.0, 30.0)
  let box_ = sized(Widget::new(), 40.0, 40.0)
  root.append_child(spacer)
  root.append_child(box_)
  root.relayout(100.0, 100.0)
  assert_eq((box_.rect.x, box_.rect.y), (0.0, 30.0))

  let seen : Array[(Double, Double)] = []
  box_.on_pointer = Some(fn(_widget : Widget, ev : PointerEvent) -> Bool {
    seen.push((ev.x, ev.y))
    true
  })
  let _ = root.dispatch_pointer({
    kind: Down,
    x: 12.0,
    y: 45.0,
    button: 1,
    mods: 0,
  })
  assert_eq(seen.length(), 1)
  assert_eq(seen[0], (12.0, 15.0))
}

///|
test "滚轮冒泡到滚动容器" {
  let scroller = column(Widget::new())
  let _ = sized(scroller, 100.0, 100.0)
  let row = sized(Widget::new(), 100.0, 20.0)
  scroller.append_child(row)
  scroller.relayout(100.0, 100.0)

  let got : Array[String] = []
  scroller.on_scroll = Some(fn(_ev : ScrollEvent) -> Bool {
    got.push("scroller")
    true
  })
  assert_eq(
    scroller.dispatch_scroll({ x: 50.0, y: 10.0, dx: 0.0, dy: -1.0, mods: 0, }),
    true,
  )
  assert_eq(got.length(), 1)
  // 命中点在容器外不路由
  assert_eq(
    scroller.dispatch_scroll({ x: 500.0, y: 10.0, dx: 0.0, dy: -1.0, mods: 0, }),
    false,
  )
}

///|
test "按键按焦点 id 定位并冒泡；未知 id 不做任何事" {
  let root = column(Widget::new())
  let _ = sized(root, 100.0, 100.0)
  let wrapper = sized(Widget::new(), 60.0, 20.0)
  let field = sized(Widget::new(), 60.0, 20.0)
  root.append_child(wrapper)
  wrapper.append_child(field)
  field.focus_id = 7
  root.relayout(100.0, 100.0)

  let log : Array[String] = []
  field.on_key = Some(fn(ev : KeyEvent) -> Bool {
    log.push("field:\{ev.keysym}")
    false
  })
  wrapper.on_key = Some(fn(_ev : KeyEvent) -> Bool {
    log.push("wrapper")
    true
  })
  let ev = { press: true, keysym: 97, mods: 0, }
  assert_eq(root.dispatch_key(7, ev), true)
  assert_eq(log.length(), 2)
  assert_eq(log[0], "field:97")
  assert_eq(log[1], "wrapper")

  // 焦点 id 查得到控件本体（供高亮等判断）
  assert_eq(find_id(root, 7), field.id)
  assert_eq(find_id(root, 99), -1)
  assert_eq(root.dispatch_key(99, ev), false)

  // 隐藏的控件不可达
  wrapper.set_visible(false)
  root.relayout(100.0, 100.0)
  assert_eq(find_id(root, 7), -1)
}

///|
fn color_of(
  bm : @render.Bitmap,
  x : Int32,
  y : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let c = bm.pixel(x, y)
  (c.r, c.g, c.b, c.a)
}

///|
test "绘制遍历：逐层平移到控件原点；显式 overflow:Hidden 裁到自身矩形" {
  let root = column(Widget::new())
  let _ = sized(root, 40.0, 40.0)
  let child = sized(Widget::new(), 20.0, 20.0)
  // 默认不裁；这里显式声明 overflow:Hidden 验证「裁到自身矩形」这一档
  child.clip_content = true
  // holder 从根起，靠自身 padding 推出子控件原点 → child 落在 (10,10)
  let holder = sized(Widget::new(), 30.0, 30.0)
  holder.node.set_padding_left(@yoga.fixed(10.0))
  holder.node.set_padding_top(@yoga.fixed(10.0))
  holder.append_child(child)
  root.append_child(holder)
  root.relayout(40.0, 40.0)
  assert_eq((child.rect.x, child.rect.y), (10.0, 10.0))

  root.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#ff0000")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  child.on_draw = Some(fn(_w : Widget, p : @render.Painter, _r : Rect) -> Unit {
    p.set_fill_color("#0000ff")
    // 故意画出自己的盒子：局部 (-5,-5) 起、30×30 → 设备 (5,5)-(35,35)
    // 被 child 自己的 overflow:Hidden 裁回 (10,10)-(30,30)
    p.fill_rect(-5.0, -5.0, 30.0, 30.0)
  })

  let bm = @render.Bitmap::new(40, 40)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()

  assert_eq(color_of(bm, 2, 2), (255, 0, 0, 255))
  // 越界部分被裁掉：设备 (6,6) 仍在 child 的绘制范围内，但不该出现蓝色
  assert_eq(color_of(bm, 6, 6), (255, 0, 0, 255))
  assert_eq(color_of(bm, 12, 12), (0, 0, 255, 255))
  assert_eq(color_of(bm, 29, 29), (0, 0, 255, 255))
  assert_eq(color_of(bm, 31, 31), (255, 0, 0, 255))

  // 隐藏控件及其后代不绘制
  child.set_visible(false)
  let bm2 = @render.Bitmap::new(40, 40)
  let p2 = @render.Painter::new(bm2)
  root.paint(p2)
  p2.end()
  assert_eq(color_of(bm2, 12, 12), (255, 0, 0, 255))
  child.set_visible(true)
}

///|
test "圆角裁切：子件方底通铺被裁进圆角，弧外露父层底色" {
  let root = column(Widget::new())
  let _ = sized(root, 40.0, 40.0)
  let card = sized(Widget::new(), 20.0, 20.0)
  // holder 靠自身 padding 把卡片推到 (10,10)，四角外侧都有父层可读
  let holder = sized(Widget::new(), 30.0, 30.0)
  holder.node.set_padding_left(@yoga.fixed(10.0))
  holder.node.set_padding_top(@yoga.fixed(10.0))
  holder.append_child(card)
  root.append_child(holder)
  root.relayout(40.0, 40.0)
  assert_eq((card.rect.x, card.rect.y), (10.0, 10.0))
  root.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#ff0000")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  // 现行组件惯例：on_draw 里读半径、自画圆角底、声明圆角裁切护子件
  card.on_draw = Some(fn(w : Widget, p : @render.Painter, r : Rect) -> Unit {
    w.clip_rounded = true
    w.style_clip_radius = 6.0
    p.set_fill_color("#0000ff")
    p.fill_round_rect(0.0, 0.0, r.w, r.h, 6.0)
  })
  // 方底子件铺满卡片：没有圆角裁切时四角会被它啃成蓝
  let square = sized(Widget::new(), 20.0, 20.0)
  square.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#0000ff")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  card.append_child(square)

  let bm = @render.Bitmap::new(40, 40)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()

  // 卡片落在 (10,10)-(30,30)：正中是蓝，角盒弧外是父层红且**不透明**
  assert_eq(color_of(bm, 20, 20), (0, 0, 255, 255))
  assert_eq(color_of(bm, 10, 10), (255, 0, 0, 255))
  assert_eq(color_of(bm, 29, 29), (255, 0, 0, 255))
  // 弧内仍是蓝（含子件的方底覆盖）；取点离 AA 带至少 1px
  assert_eq(color_of(bm, 15, 15), (0, 0, 255, 255))
  assert_eq(color_of(bm, 28, 24), (0, 0, 255, 255))
  assert_eq(color_of(bm, 24, 28), (0, 0, 255, 255))
  // 整幅不留 a=0：光栅后端（mac/Windows）透明像素会露出黑/白底
  let mut holes = 0
  for y = 0; y < 40; y = y + 1 {
    for x = 0; x < 40; x = x + 1 {
      if bm.pixel(x, y).a == 0 {
        holes += 1
      }
    }
  }
  assert_eq(holes, 0)
}

///|
test "圆角裁切：贴窗口边时弧外露下层已画内容，不打洞" {
  let root = column(Widget::new())
  let _ = sized(root, 20.0, 20.0)
  let card = sized(Widget::new(), 20.0, 20.0)
  root.append_child(card)
  root.relayout(20.0, 20.0)
  root.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#ff0000")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  card.on_draw = Some(fn(w : Widget, p : @render.Painter, r : Rect) -> Unit {
    w.clip_rounded = true
    w.style_clip_radius = 6.0
    p.set_fill_color("#0000ff")
    p.fill_round_rect(0.0, 0.0, r.w, r.h, 6.0)
  })
  let bm = @render.Bitmap::new(20, 20)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  // 贴边卡片的四角弧外 = 根层红（真裁不落像素，下层画过什么露什么）
  assert_eq(color_of(bm, 0, 0), (255, 0, 0, 255))
  assert_eq(color_of(bm, 19, 19), (255, 0, 0, 255))
  assert_eq(color_of(bm, 10, 10), (0, 0, 255, 255))
  let mut holes = 0
  for y = 0; y < 20; y = y + 1 {
    for x = 0; x < 20; x = x + 1 {
      if bm.pixel(x, y).a == 0 {
        holes += 1
      }
    }
  }
  assert_eq(holes, 0)
}

///|
test "点击接管焦点：命中链上最近的可聚焦控件（自身无则向上找）" {
  let root = sized(Widget::new(), 100.0, 40.0)
  let outer = sized(Widget::new(), 60.0, 40.0)
  outer.focus_id = 5
  let inner = sized(Widget::new(), 20.0, 40.0)
  inner.focus_id = 7
  outer.append_child(inner)
  root.append_child(outer)
  root.relayout(100.0, 40.0)
  assert_eq((inner.rect.x, inner.rect.w), (0.0, 20.0))

  // 命中链最深处优先
  assert_eq(root.focusable_at(5.0, 10.0), Some(7))
  // 深处不可聚焦时向上找：点 outer 自己那一段
  assert_eq(root.focusable_at(40.0, 10.0), Some(5))
  // 全链都没声明 focus_id（root 是 0）→ 不改焦点
  assert_eq(root.focusable_at(80.0, 10.0), None)
  // 出界同样无命中
  assert_eq(root.focusable_at(5.0, 60.0), None)

  // 隐藏的控件不在命中链上，焦点交给可见的祖先
  inner.set_visible(false)
  root.relayout(100.0, 40.0)
  assert_eq(root.focusable_at(5.0, 10.0), Some(5))
}

///|
test "右键祖先优先：走完路径不越界，顺序根→叶" {
  let root = Widget::new()
  let mid = Widget::new()
  let leaf = Widget::new()
  root.append_child(mid)
  mid.append_child(leaf)
  root.set_size(100.0, 100.0)
  mid.set_size(100.0, 100.0)
  leaf.set_size(100.0, 100.0)
  root.relayout(100.0, 100.0)
  let order : Array[String] = []
  leaf.on_pointer = Some(fn(_w : Widget, _ev : PointerEvent) -> Bool {
    order.push("leaf")
    false
  })
  mid.on_pointer = Some(fn(_w : Widget, _ev : PointerEvent) -> Bool {
    order.push("mid")
    false
  })
  root.on_pointer = Some(fn(_w : Widget, _ev : PointerEvent) -> Bool {
    order.push("root")
    false
  })
  // 祖先优先：根先收；无人消费要能走完路径并返回 false
  // （早先取下标前自增：走完末项 i 恰好等于长度，path[i] 越界，真机右键必崩）
  assert_eq(
    root.dispatch_pointer({ kind: Down, x: 50.0, y: 50.0, button: 3, mods: 0, }),
    false,
  )
  assert_eq(order, ["root", "mid", "leaf"])
  // 只有根这一层的路径同样不能越界
  let solo = Widget::new()
  solo.set_size(50.0, 50.0)
  solo.relayout(50.0, 50.0)
  assert_eq(
    solo.dispatch_pointer({ kind: Down, x: 10.0, y: 10.0, button: 3, mods: 0, }),
    false,
  )
}

///|
/// 抬起事件路由（G10）：key-up 只投给声明了 `on_key_release` 的控件，焦点链
/// 最深优先、吃到即停；`on_key` 永不收抬起，没人声明就整条丢弃。
test "dispatch_key_release：声明制、最深优先、on_key 不掺和" {
  let root = Widget::new()
  let wrapper = sized(Widget::new(), 60.0, 20.0)
  let field = sized(Widget::new(), 60.0, 20.0)
  root.append_child(wrapper)
  wrapper.append_child(field)
  field.focus_id = 7
  root.relayout(100.0, 100.0)
  let log : Array[String] = []
  field.on_key = Some(fn(_ev : KeyEvent) -> Bool {
    log.push("field:on_key")
    false
  })
  field.on_key_release = Some(fn(ev : KeyEvent) -> Bool {
    log.push("field:rel:\{ev.keysym}")
    false
  })
  wrapper.on_key_release = Some(fn(_ev : KeyEvent) -> Bool {
    log.push("wrapper:rel")
    true
  })
  let up = { press: false, keysym: 97, mods: 0, }
  // 深处不吃、祖先吃：两站都到，on_key 没被调
  assert_eq(root.dispatch_key_release(7, up), true)
  assert_eq(log.length(), 2)
  assert_eq(log[0], "field:rel:97")
  assert_eq(log[1], "wrapper:rel")
  // 深处吃了就停
  field.on_key_release = Some(fn(_ev : KeyEvent) -> Bool { true })
  log.clear()
  assert_eq(root.dispatch_key_release(7, up), true)
  assert_eq(log.length(), 0)
  // 没人声明：整条丢弃
  field.on_key_release = None
  wrapper.on_key_release = None
  assert_eq(root.dispatch_key_release(7, up), false)
  // id 不可达（隐藏/不存在）同样丢弃
  assert_eq(root.dispatch_key_release(99, up), false)
}

///|
test "命中穿透：覆盖层不参与命中与语义树，下层照常收事件" {
  let root = Widget::new()
  root.set_size(200.0, 200.0)
  root.set_column()
  let target = Widget::new()
  target.kind = "Target"
  // 语义面（真实按钮都带 role）：纯 kind 件按新口径不进语义树
  target.role = "button"
  target.set_size(100.0, 100.0)
  root.append_child(target)
  let cover = Widget::new()
  cover.kind = "Cover"
  cover.hit_pass_through = true
  cover.set_size(100.0, 100.0)
  cover.node.set_position(@yoga.Absolute)
  cover.node.set_left(@yoga.fixed(0.0))
  cover.node.set_top(@yoga.fixed(0.0))
  root.append_child(cover)
  root.relayout(200.0, 200.0)
  // 命中穿透：同位置最深命中应是下层目标，不是覆盖层
  match root.hit_test(50.0, 50.0) {
    Some(w) => assert_eq(w.kind, "Target")
    None => fail("应命中下层目标")
  }
  // 命中路径不含覆盖层
  assert_true(!root.hit_path(50.0, 50.0).exists(fn(w) { w.kind == "Cover" }))
  // 语义快照排除覆盖层（读屏与 inspector 树都不该读到调试件）
  let _ = a11y_frame_sync(root)
  assert_true(!a11y_last_frame().exists(fn(n) { n.kind == "Cover" }))
  assert_true(a11y_last_frame().exists(fn(n) { n.kind == "Target" }))
}

///|
test "应用级键钩子：按注册序问、吃掉即停" {
  g_app_key_hooks.clear()
  let seen : Array[String] = []
  add_app_key_hook(fn(_ev : KeyEvent) -> Bool {
    seen.push("a")
    false
  })
  add_app_key_hook(fn(_ev : KeyEvent) -> Bool {
    seen.push("b")
    true
  })
  add_app_key_hook(fn(_ev : KeyEvent) -> Bool {
    seen.push("c")
    true
  })
  let ev : KeyEvent = { press: true, keysym: 97, mods: 0, }
  assert_true(fire_app_key_hooks(ev))
  // 第一个吃掉的截断：c 没被问
  assert_eq(seen, ["a", "b"])
}

///|
test "应用级键钩子走真宿主管线：F12 press 到得了、release 不进" {
  g_app_key_hooks.clear()
  // 不登记进注册表（fake_app 而非 fake_open）：别抢别的用例的主窗裁决
  let a = fake_app()
  let hits : Array[(Int32, Bool)] = []
  add_app_key_hook(fn(ev : KeyEvent) -> Bool {
    hits.push((ev.keysym, ev.press))
    true
  })
  // press F12 → 钩子吃到；release F12 → 兜底链不收抬起，钩子不该被问
  a.test_pump_key(65481, 0)
  a.test_pump_key(65481, 0, press=false)
  assert_eq(hits, [(65481, true)])
}

///|
test "transform：平移随绘制走，布局矩形不动" {
  let root = column(Widget::new())
  let _ = sized(root, 40.0, 40.0)
  let holder = sized(Widget::new(), 30.0, 30.0)
  holder.node.set_padding_left(@yoga.fixed(10.0))
  holder.node.set_padding_top(@yoga.fixed(10.0))
  let child = sized(Widget::new(), 10.0, 10.0)
  holder.append_child(child)
  root.append_child(holder)
  root.relayout(40.0, 40.0)
  assert_eq((child.rect.x, child.rect.y), (10.0, 10.0))
  root.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#ff0000")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  child.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#0000ff")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  // 平移 (+10, 0)：画在 (20..30, 10..20)，布局矩形仍在 (10,10)
  child.tr_tx = 10.0
  let bm = @render.Bitmap::new(40, 40)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  assert_eq((child.rect.x, child.rect.y), (10.0, 10.0))
  assert_eq(color_of(bm, 12, 15), (255, 0, 0, 255))
  assert_eq(color_of(bm, 25, 15), (0, 0, 255, 255))
  assert_eq(color_of(bm, 28, 18), (0, 0, 255, 255))
}

///|
test "transform：旋转 90 度绕中心，绘制区与外接矩形换轴" {
  let root = column(Widget::new())
  let _ = sized(root, 40.0, 40.0)
  let holder = sized(Widget::new(), 40.0, 40.0)
  holder.node.set_padding_left(@yoga.fixed(10.0))
  holder.node.set_padding_top(@yoga.fixed(15.0))
  let child = sized(Widget::new(), 20.0, 10.0)
  holder.append_child(child)
  root.append_child(holder)
  root.relayout(40.0, 40.0)
  assert_eq(
    (child.rect.x, child.rect.y, child.rect.w, child.rect.h),
    (10.0, 15.0, 20.0, 10.0),
  )
  root.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#ff0000")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  child.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#0000ff")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  child.tr_rot = 90.0
  // 外接矩形：20×10 绕中心转 90° → 10×20，中心 (20,20) 不动
  let eb = child.transform_expanded_rect(child.rect)
  assert_eq((eb.x, eb.y, eb.w, eb.h), (15.0, 10.0, 10.0, 20.0))
  let bm = @render.Bitmap::new(40, 40)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  // 旋转后落位 (15..25, 10..30)：原区域内 (12,17) 现在弧外是红，
  // 原区域外 (17,12) 现在弧内是蓝；中心恒蓝
  assert_eq(color_of(bm, 20, 20), (0, 0, 255, 255))
  assert_eq(color_of(bm, 17, 12), (0, 0, 255, 255))
  assert_eq(color_of(bm, 12, 17), (255, 0, 0, 255))
  assert_eq(color_of(bm, 11, 16), (255, 0, 0, 255))
}

///|
test "transform_expanded_rect：缩放与平移的外接、无变换原样" {
  let w = Widget::new()
  let r : Rect = { x: 100.0, y: 50.0, w: 20.0, h: 10.0, }
  let eb0 = w.transform_expanded_rect(r)
  assert_eq((eb0.x, eb0.y, eb0.w, eb0.h), (100.0, 50.0, 20.0, 10.0))
  w.tr_sx = 2.0
  let eb = w.transform_expanded_rect(r)
  assert_eq((eb.x, eb.y, eb.w, eb.h), (90.0, 50.0, 40.0, 10.0))
  w.tr_tx = 5.0
  let eb2 = w.transform_expanded_rect(r)
  assert_eq((eb2.x, eb2.y, eb2.w, eb2.h), (95.0, 50.0, 40.0, 10.0))
}

///|
test "backdrop_blur：进控件先把已画内容糊掉再画自己" {
  // Direct2D 档（backend_kind 3）的画布目标是自持缓冲，毛玻璃「就地改位图
  // 再重灌」的像素口径与 cairo / CoreGraphics 有差，待真机观感复验后收紧。
  // 见体验文档 windows.md「Direct2D 画布目标是自持缓冲」一节与 TODO 同名条。
  if @render.backend_kind() >= 3 {
    return
  }
  let root = column(Widget::new())
  let _ = sized(root, 40.0, 40.0)
  let holder = sized(Widget::new(), 30.0, 30.0)
  holder.node.set_padding_left(@yoga.fixed(10.0))
  holder.node.set_padding_top(@yoga.fixed(10.0))
  let glass = sized(Widget::new(), 20.0, 20.0)
  holder.append_child(glass)
  root.append_child(holder)
  root.relayout(40.0, 40.0)
  // 底：左红右黑，分界正好穿过 glass 区域（x=20）
  root.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#ff0000")
    p.fill_rect(0.0, 0.0, 20.0, r.h)
    p.set_fill_color("#000000")
    p.fill_rect(20.0, 0.0, r.w - 20.0, r.h)
  })
  glass.backdrop_blur_paint = 4.0
  glass.on_draw = Some(fn(_w : Widget, p : @render.Painter, r : Rect) -> Unit {
    p.set_fill_color("#ffffff40")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  let bm = @render.Bitmap::new(40, 40)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  // 分界线像素：底是纯红黑相接，被毛玻璃糊开后红黑混合（非纯端值）
  let c = bm.pixel(20, 15)
  assert_true(c.r > 30 && c.r < 220)
  assert_true(c.b > 30 && c.b < 220)
  // 无模糊对照：玻璃下分界左侧的像素应是纯红垫底（白色 40 透明度叠红）
  glass.backdrop_blur_paint = 0.0
  let bm2 = @render.Bitmap::new(40, 40)
  let p2 = @render.Painter::new(bm2)
  root.paint(p2)
  p2.end()
  let c2 = bm2.pixel(19, 15)
  assert_eq((c2.r, c2.g, c2.b), (255, 64, 64))
}

///|
/// 悬停归属与点击命中的分流：铺满整窗的浮层图层声明 `hover_transparent`
/// 后，点击仍落在图层（点外收起要用），悬停要穿过图层落到下面的页面控件；
/// 图层自己的子件（气泡/菜单）照常认领悬停。
test "hover_hit_test：满窗浮层让出悬停、保留点击，子浮层仍认领" {
  let root = Widget::new()
  root.set_size(200.0, 200.0)
  root.set_column()
  let page = Widget::new()
  page.node.set_height(@yoga.fixed(50.0))
  root.append_child(page)
  let layer = Widget::new()
  layer.node.set_position(@yoga.Absolute)
  layer.node.set_top(@yoga.fixed(0.0))
  layer.node.set_left(@yoga.fixed(0.0))
  layer.node.set_right(@yoga.fixed(0.0))
  layer.node.set_bottom(@yoga.fixed(0.0))
  layer.hover_transparent = true
  root.append_child(layer)
  // 气泡：图层里的一块（模拟 tooltip/菜单）
  let bubble = Widget::new()
  bubble.node.set_position(@yoga.Absolute)
  bubble.node.set_top(@yoga.fixed(100.0))
  bubble.node.set_left(@yoga.fixed(100.0))
  bubble.node.set_width(@yoga.fixed(60.0))
  bubble.node.set_height(@yoga.fixed(40.0))
  layer.append_child(bubble)
  root.relayout(200.0, 200.0)
  // 1) 图层空白处（页面控件上方）：点击命中图层，悬停落到页面
  match root.hit_test(10.0, 10.0) {
    Some(w) => assert_eq(w.id, layer.id, msg="点击应命中图层自身")
    None => abort("点击命中不该为空")
  }
  match root.hover_hit_test(10.0, 10.0) {
    Some(w) =>
      assert_eq(w.id, page.id, msg="悬停应穿过图层落到页面控件")
    None => abort("悬停不该为空")
  }
  // 2) 气泡范围内：两个入口都命中气泡
  match root.hover_hit_test(120.0, 110.0) {
    Some(w) =>
      assert_eq(w.id, bubble.id, msg="悬停应命中图层里的气泡")
    None => abort("气泡上悬停不该为空")
  }
  match root.hit_test(120.0, 110.0) {
    Some(w) => assert_eq(w.id, bubble.id, msg="点击应命中气泡")
    None => abort("气泡上点击不该为空")
  }
}
