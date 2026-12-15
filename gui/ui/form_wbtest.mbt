// 表单控件首批回归：Store 值随点击变化、滑块的拖动与吸附、进度条的填充比例、
// 步进器的夹取。事件都投给挂好的控件（本地坐标），布局用 basic_wbtest 的助手。

///|

///|
/// 点击 = 按下 + 抬起。坐标是**窗口坐标**（`dispatch_pointer` 按坐标命中，
/// 与宿主真实投递一致），所以调用方传 `w.rect.x + 局部x`。
fn click(w : @widget.Widget, x : Double, y : Double) -> Bool {
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x,
    y,
    button: 1,
    mods: 0,
  })
  let last = w.dispatch_pointer({
    kind: @widget.PointerKind::Up,
    x,
    y,
    button: 1,
    mods: 0,
  })
  last
}

///|
test "复选框：点一下换状态，再点回来；禁用态不动作" {
  let on = @base.Store::new(false)
  let root = mount_root([checkbox("同意", on)], 240.0, 60.0)
  let w = kid(root, 0)
  assert_eq(on.get(), false)
  let _ = click(w, w.rect.w / 2.0, w.rect.h / 2.0)
  assert_eq(on.get(), true)
  let _ = click(w, w.rect.x + 4.0, w.rect.y + 4.0)
  assert_eq(on.get(), false)
  // 松开落在控件外：不算一次操作
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: w.rect.x + 6.0,
    y: w.rect.y + 6.0,
    button: 1,
    mods: 0,
  })
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Up,
    x: w.rect.x + 6.0,
    y: w.rect.y + w.rect.h + 30.0,
    button: 1,
    mods: 0,
  })
  assert_eq(on.get(), false)

  let off = @base.Store::new(false)
  let root2 = mount_root([checkbox("禁用", off, disabled=true)], 240.0, 60.0)
  let w2 = kid(root2, 0)
  let consumed = click(w2, w2.rect.x + 6.0, w2.rect.y + 6.0)
  assert_false(consumed)
  assert_eq(off.get(), false)
  // 复选框的宽度含文本：比纯色块宽
  assert_true(w.rect.w > 14.0)
}

///|
test "单选组：点第几项就写第几项，横向排列" {
  let pick = @base.Store::new(0)
  let root = mount_root([radio_group(["甲", "乙", "丙"], pick)], 300.0, 60.0)
  let group = kid(root, 0)
  assert_eq(group.children().length(), 3)
  let second = group.children()[1]
  assert_true(second.rect.x > group.children()[0].rect.x)
  let _ = click(
    second,
    second.rect.x + 6.0,
    second.rect.y + second.rect.h / 2.0,
  )
  assert_eq(pick.get(), 1)
  let third = group.children()[2]
  let _ = click(third, third.rect.x + 6.0, third.rect.y + 6.0)
  assert_eq(pick.get(), 2)
  // 点已选中项仍是它（单选语义：不取消）
  let _ = click(third, third.rect.x + 6.0, third.rect.y + 6.0)
  assert_eq(pick.get(), 2)
}

///|
test "单选组光标：整行手型（与 checkbox/switch 行同口径），整组禁用出禁止光标" {
  let pick = @base.Store::new(0)
  let root = mount_root([radio_group(["甲", "乙"], pick)], 300.0, 60.0)
  let group = kid(root, 0)
  for row in group.children() {
    assert_eq(
      root.cursor_at(row.rect.x + 6.0, row.rect.y + row.rect.h / 2.0),
      @widget.CURSOR_HAND,
    )
  }
  let off = @base.Store::new(0)
  let root2 = mount_root(
    [radio_group(["甲", "乙"], off, disabled=true)],
    300.0,
    60.0,
  )
  let row2 = kid(root2, 0).children()[0]
  assert_eq(
    root2.cursor_at(row2.rect.x + 6.0, row2.rect.y + row2.rect.h / 2.0),
    @widget.CURSOR_NOT_ALLOWED,
  )
}

///|
test "开关：胶囊尺寸固定，点击换值，绘制跟随 Store 现值" {
  let on = @base.Store::new(false)
  let root = mount_root(
    [switch(on, on_text="开", off_text="关")],
    240.0,
    60.0,
  )
  let row = kid(root, 0)
  let pill = row.children()[0]
  assert_eq((pill.rect.w, pill.rect.h), (40.0, 20.0))
  let _ = click(row, row.rect.x + 10.0, row.rect.y + 10.0)
  assert_eq(on.get(), true)

  // 绘制只读 Store 现值：不改结构、不重建，换值后画面就不同
  let bm = @render.Bitmap::new(60, 40)
  let sy = pill.rect.y.round().to_int()
  on.set(false)
  let p = @render.Painter::new(bm)
  pill.paint(p)
  p.end()
  let off_left = color_of(bm, 6, sy + 4)
  let off_right = color_of(bm, 34, sy + 4)
  on.set(true)
  let p2 = @render.Painter::new(bm)
  pill.paint(p2)
  p2.end()
  assert_true(color_of(bm, 6, sy + 4) != off_left)
  assert_true(color_of(bm, 34, sy + 4) != off_right)
}

///|
test "滑块：按下即取值，捕获期拖动跟手，step 吸附" {
  let v = @base.Store::new(0.0)
  let root = mount_root([slider(v, width=120.0)], 240.0, 60.0)
  let w = kid(root, 0)
  assert_eq((w.rect.w, w.rect.h), (120.0, @theme.control_height))
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: 60.0,
    y: 10.0,
    button: 1,
    mods: 0,
  })
  let mid = v.get()
  assert_true(mid > 40.0 && mid < 60.0)

  // 拖出轨道仍然连续：靠宿主的「按身份投递」（真实事件流里由捕获期触发）。
  // 按坐标命中的 dispatch_pointer 投不进来——坐标已经出了控件矩形，命中测试
  // 就把事件给了别的（或不给），这正是宿主要做捕获的原因。
  let drag = fn(kind : @widget.PointerKind, x : Double) -> Unit {
    let _ = root.dispatch_pointer_to(w.id, {
      kind,
      x,
      y: w.rect.y + 10.0,
      button: 1,
      mods: 0,
    })
  }
  drag(@widget.PointerKind::Move, w.rect.x - 20.0)
  assert_eq(v.get(), 0.0)
  drag(@widget.PointerKind::Move, w.rect.x + 400.0)
  assert_eq(v.get(), 100.0)
  drag(@widget.PointerKind::Up, w.rect.x + 400.0)
  // 松开之后再拖动不改值
  drag(@widget.PointerKind::Move, w.rect.x + 20.0)
  assert_eq(v.get(), 100.0)

  // 步长 25：只落在刻度上
  let s = @base.Store::new(0.0)
  let root2 = mount_root([slider(s, width=100.0, step=25.0)], 240.0, 60.0)
  let w2 = kid(root2, 0)
  // 轨道宽 = 控件宽 - 2×手柄半径(6) = 88：x=50 → 比值 0.5 → 50（正好在刻度上）
  let _ = w2.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: w2.rect.x + 50.0,
    y: w2.rect.y + 10.0,
    button: 1,
    mods: 0,
  })
  assert_eq(s.get(), 50.0)
  // x=94 → 比值 1.0 → 100
  let _ = w2.dispatch_pointer({
    kind: @widget.PointerKind::Move,
    x: w2.rect.x + 94.0,
    y: w2.rect.y + 10.0,
    button: 1,
    mods: 0,
  })
  assert_eq(s.get(), 100.0)

  // 禁用：不消费、不改值
  let d = @base.Store::new(10.0)
  let root3 = mount_root([slider(d, width=100.0, disabled=true)], 240.0, 60.0)
  let w3 = kid(root3, 0)
  let consumed = w3.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: w3.rect.x + 50.0,
    y: w3.rect.y + 10.0,
    button: 1,
    mods: 0,
  })
  assert_false(consumed)
  assert_eq(d.get(), 10.0)
}

///|
test "进度条：填充比例按 Store 值，绘制像素两侧不同色" {
  let v = @base.Store::new(0.0)
  let root = mount_root([progress(v, width=100.0, height=6.0)], 200.0, 40.0)
  let w = kid(root, 0)
  let bm = @render.Bitmap::new(120, 20)
  v.set(0.5)
  let p = @render.Painter::new(bm)
  w.paint(p)
  p.end()
  let left = color_of(bm, 20, 3)
  let right = color_of(bm, 80, 3)
  assert_true(left != right)
  v.set(1.0)
  let p2 = @render.Painter::new(bm)
  w.paint(p2)
  p2.end()
  assert_true(color_of(bm, 80, 3) != right)
}

///|
test "步进器：加减按步长夹在区间内，触边界那侧禁用" {
  let n = @base.Store::new(0)
  let root = mount_root([stepper(n, min=0, max=2)], 260.0, 60.0)
  let row = kid(root, 0)
  assert_eq(row.children().length(), 3)
  let minus = row.children()[0]
  let plus = row.children()[2]
  // 下界：减号那侧禁用，点了不动
  let m_at = (minus.rect.x + 10.0, minus.rect.y + 10.0)
  let p_at = (plus.rect.x + 10.0, plus.rect.y + 10.0)
  let _ = click(minus, m_at.0, m_at.1)
  assert_eq(n.get(), 0)
  let _ = click(plus, p_at.0, p_at.1)
  assert_eq(n.get(), 1)
  let _ = click(plus, p_at.0, p_at.1)
  assert_eq(n.get(), 2)
  // 上界：加号那侧不再增长
  let _ = click(plus, p_at.0, p_at.1)
  assert_eq(n.get(), 2)
  let _ = click(minus, m_at.0, m_at.1)
  assert_eq(n.get(), 1)
}

///|
test "Store 订阅随回收袋退订：反复重挂不在 Store 上堆积订阅" {
  let v = @base.Store::new(false)
  let s2 = @base.Store::new(0.0)
  let mut i = 0
  while i < 5 {
    // 每一代都开袋挂载（bind_node 的形态），旧代订阅整袋退订
    @base.sub_bag_begin()
    let holder = @widget.Widget::new()
    @widget.mount_children(holder, [
      checkbox("勾选", v),
      slider(s2, width=80.0),
    ])
    let offs = @base.sub_bag_end()
    @base.sub_bag_discard(offs)
    i = i + 1
  }
  assert_eq((v.signal().sub_count(), s2.signal().sub_count()), (0, 0))
  // 不套袋的常规挂载：订阅随应用存活，注册一条就留一条
  let holder2 = @widget.Widget::new()
  @widget.mount_children(holder2, [checkbox("另一处", v)])
  assert_eq(v.signal().sub_count(), 1)
}

///|
/// 单独画一个控件到贴合它的位图上：`paint_at(p, 自己的原点)` 把绝对落位抵消掉，
/// 于是位图坐标=控件局部坐标（浮层里的控件绝对 y 在几十到几百，用 `paint` 会画到
/// 位图外，取样永远读不到）。返回值仍是三元组，取样直接用局部坐标。
fn shot(w : @widget.Widget) -> (@render.Bitmap, Int32, Int32) {
  let bm = @render.Bitmap::new(
    w.rect.w.round().to_int() + 2,
    w.rect.h.round().to_int() + 2,
  )
  let p = @render.Painter::new(bm)
  w.paint_at(p, w.rect.x, w.rect.y)
  p.end()
  (bm, 0, 0)
}

///|
test "按钮配色 token 表：变体 + 点亮态走预设（样式槽现役通路）" {
  let s0 = button_skin_token(Solid, false)
  assert_eq(s0.0, "#ffffff")
  assert_eq(s0.1, "primary")
  assert_eq(button_skin_token(Solid, true).1, "primary_hover")
  // Soft：常态浅底主色字，点亮翻实底白字
  assert_eq(button_skin_token(Soft, false), ("primary", "primary_light"))
  assert_eq(button_skin_token(Soft, true), ("#ffffff", "primary"))
  // Text：常态无底（空串 = 不画底）
  assert_eq(button_skin_token(Text, false).1, "")
  assert_eq(button_skin_token(Text, true).1, "fill_hover")
  assert_eq(button_skin_token(Danger, false).1, "danger")
  assert_eq(button_skin_token(Danger, true).1, "danger_hover")
}

///|
test "主题化按钮：宽度随文本、抬起落在框内才算点击、焦点与按下同色填充" {
  let mut hits = 0
  let store_hit = fn() -> Unit { hits = hits + 1 }
  let root = mount_root(
    [button("提交", on_click=store_hit, focus_id=7)],
    300.0,
    60.0,
  )
  let w = kid(root, 0)
  // 「宽度随文本」需要文字层给测量值；本平台还没接上时（Windows 的
  // DirectWrite 在 TODO 的 W5）跳过这一条，点击与焦点填充的断言照跑
  match @text.measure("提交", 13.0) {
    Some(m) => assert_eq(w.rect.w, m.width + 24.0)
    None => println("form: skip (宽度随文本——无测量后端)")
  }
  assert_eq(w.rect.h, @theme.control_height)
  let _ = click(w, w.rect.x + w.rect.w / 2.0, w.rect.y + w.rect.h / 2.0)
  assert_eq(hits, 1)
  // 按下后拖出框外抬起：不算一次点击
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: w.rect.x + 4.0,
    y: w.rect.y + 4.0,
    button: 1,
    mods: 0,
  })
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Up,
    x: w.rect.x + 4.0,
    y: w.rect.y + w.rect.h + 20.0,
    button: 1,
    mods: 0,
  })
  assert_eq(hits, 1)

  // 焦点与按下同义：聚焦后整块底色换成 pressed 档，与按下时同色（不另画环）
  let mid_y = (w.rect.h / 2.0).round().to_int()
  let (bm0, ox, oy) = shot(w)
  let normal_c = color_of(bm0, ox, oy + mid_y)
  let _ = root.set_focused_by_focus(7)
  let (bm1, _, _) = shot(w)
  let focus_c = color_of(bm1, ox, oy + mid_y)
  assert_eq(focus_c, colour_of_token("primary_pressed"))
  assert_true(normal_c != focus_c)
  w.focused = false
  w.pressed = true
  let (bm2, _, _) = shot(w)
  assert_eq(color_of(bm2, ox, oy + mid_y), focus_c)
  w.pressed = false
  // 禁用：不消费事件、不回调
  let mut off_hits = 0
  let root2 = mount_root(
    [button("禁用", on_click=fn() { off_hits = off_hits + 1 }, disabled=true)],
    200.0,
    40.0,
  )
  let w2 = kid(root2, 0)
  let consumed = click(w2, w2.rect.x + 6.0, w2.rect.y + 6.0)
  assert_false(consumed)
  assert_eq(off_hits, 0)
}

///|
test "链接：宽度就是文字宽、悬停出下划线、抬起才回调" {
  if !ui_text_guard() {
    return
  }
  let mut n = 0
  let font = @text.Font::new("", 13.0)
  let root = mount_root([link("查看详情", fn() { n = n + 1 })], 300.0, 40.0)
  let w = kid(root, 0)
  assert_eq(w.rect.w, text_width("查看详情", font))
  let _ = click(w, w.rect.x + 4.0, w.rect.y + 4.0)
  assert_eq(n, 1)
  // 下划线只在悬停时画：比较整块墨量（原来只探「底行那一格」——线落在哪一行
  // 随字体的降部变，换个字体就探空了，而「画没画线」与探哪一格无关）
  let ink_in = fn(bm : @render.Bitmap) -> Int32 {
    let wide = w.rect.w.round().to_int()
    let tall = w.rect.h.round().to_int()
    let mut n = 0
    for y = 0; y < tall; y = y + 1 {
      for x = 0; x < wide; x = x + 1 {
        if bm.pixel(x, y).a > 0 {
          n = n + 1
        }
      }
    }
    n
  }
  let (bm0, _, _) = shot(w)
  let before = ink_in(bm0)
  root.set_hover(w.id)
  let (bm1, _, _) = shot(w)
  assert_true(ink_in(bm1) > before)
}

///|
test "表单项：标签定宽右对齐、错误行常驻预留 18 高、文案随 Store 变" {
  if !ui_text_guard() {
    return
  }
  let err = @base.Store::new("")
  let root = mount_root(
    [form_item("名称", text("控件区"), label_width=90.0, error=err)],
    320.0,
    120.0,
  )
  let outer = kid(root, 0)
  assert_eq(outer.children().length(), 2)
  let row = outer.children()[0]
  let err_box = outer.children()[1]
  assert_eq(err_box.rect.h, 18.0)
  // 行 = 定宽标签盒 + 12 间距 + 控件
  let label_box = row.children()[0]
  assert_eq(label_box.rect.w, 90.0)
  assert_eq(row.children()[1].rect.x, 90.0 + 12.0)
  // 预留行不随文案消失：错误为空时整块高度与填了错误时一致
  let h_empty = outer.rect.h
  err.set("必填项")
  let _ = root.relayout(320.0, 120.0)
  assert_eq(outer.rect.h, h_empty)
  // 空文案量出 0 宽，改文案后就地重测（relabel 只动这一条链）
  let err_label = err_box.children()[0]
  assert_true(err_label.rect.w > 0.0)
}

///|
test "评分：星顶点几何、点击写值并回调、悬停只预亮不改值" {
  let pts = star_points(0.0, 0.0, 10.0)
  assert_eq(pts.length(), 10)
  // 起点朝上（-90°），第二点是内半径 0.382R 在 -54°
  assert_true(pts[0].0.abs() < 0.01 && (pts[0].1 + 10.0).abs() < 0.01)
  assert_true(
    (pts[1].0 - 2.2456).abs() < 0.01 && (pts[1].1 + 3.0918).abs() < 0.01,
  )
  // 外内半径交替
  let r0 = (pts[0].0 * pts[0].0 + pts[0].1 * pts[0].1).sqrt()
  let r1 = (pts[1].0 * pts[1].0 + pts[1].1 * pts[1].1).sqrt()
  assert_true(r0 > r1)

  let value = @base.Store::new(0)
  let mut cb = -1
  let root = mount_root(
    [rate(value, max=5, on_change=fn(v) { cb = v })],
    300.0,
    60.0,
  )
  let w = kid(root, 0)
  assert_eq((w.rect.w, w.rect.h), (22.0 * 5.0 + 4.0 * 4.0, 22.0))
  // 第 2 颗星：x=48 → ((48+2)/26 取整)+1 = 2
  let _ = click(w, w.rect.x + 48.0, w.rect.y + 10.0)
  assert_eq((value.get(), cb), (2, 2))
  // 最右一星的右缘仍夹在 1..max
  let _ = click(w, w.rect.x + 120.0, w.rect.y + 10.0)
  assert_eq((value.get(), cb), (5, 5))
  // 悬停预亮：只换绘制，不动值（第 1 颗星心 11,11）
  let (bm0, ox, oy) = shot(w)
  let lit0 = color_of(bm0, ox + 11, oy + 11)
  value.set(0)
  let (bm_empty, _, _) = shot(w)
  let dim = color_of(bm_empty, ox + 11, oy + 11)
  assert_true(dim != lit0)
  // 移到第 3 颗星（x=60 → 预亮 1..3），第 1 颗重新亮起，值仍是 0
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Move,
    x: w.rect.x + 60.0,
    y: w.rect.y + 11.0,
    button: 0,
    mods: 0,
  })
  assert_eq(value.get(), 0)
  let (bm1, _, _) = shot(w)
  assert_true(color_of(bm1, ox + 11, oy + 11) != dim)
  // 离开后预亮清零
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Leave,
    x: 0.0,
    y: 0.0,
    button: 0,
    mods: 0,
  })
  let (bm2, _, _) = shot(w)
  assert_eq(color_of(bm2, ox + 11, oy + 11), dim)
}

///|
/// 取浮层里第 id 层的第 n 块子控件。
fn overlay_kid(id : Int32, n : Int32) -> @widget.Widget {
  match @widget.overlay_root_of(id) {
    Some(w) => w.children()[n]
    None => @widget.Widget::new()
  }
}

///|
/// 下拉弹层的行列表（面板 → 滚动视口 → 内容）。
fn select_rows(id : Int32) -> Array[@widget.Widget] {
  overlay_kid(id, 0).children()[0].children()[0].children()
}

///|
test "下拉选择：点开列表、点选项回填并收起、✕ 清空、选中行浅底出像素" {
  let v = @base.Store::new("")
  let changes : Array[String] = []
  let (root, field) = mounted_with_overlay(
    select(
      ["甲", "乙", "丙"],
      v,
      on_change=fn(s : String) -> Unit { changes.push(s) },
      clearable=true,
      width=160.0,
    ),
    420.0,
    300.0,
  )
  assert_eq(field.rect.w, 160.0)
  assert_eq(@widget.overlay_count(), 0)
  click_at(root, field, 40.0, 16.0)
  assert_eq(@widget.overlay_count(), 1)
  root.relayout(420.0, 300.0)
  let rows = select_rows(@widget.overlay_top_id())
  assert_eq(rows.length(), 3)
  assert_eq(rows[0].rect.h, 28.0)
  // 弹层落在字段下方 2px、与字段同宽
  match @widget.overlay_rect_of(@widget.overlay_top_id()) {
    Some(r) =>
      assert_eq(
        (r.x, r.y, r.w),
        (field.rect.x, field.rect.y + field.rect.h + 2.0, 160.0),
      )
    None => assert_true(false)
  }
  click_at(root, rows[1], 30.0, 14.0)
  assert_eq((v.get(), @widget.overlay_count()), ("乙", 0))
  assert_eq(changes, ["乙"])
  // 再点开：选中行（乙）有浅底，未选中行没有
  click_at(root, field, 40.0, 16.0)
  root.relayout(420.0, 300.0)
  let rows2 = select_rows(@widget.overlay_top_id())
  let (bm_a, ax, ay) = shot(rows2[0])
  let (bm_b, bx, by) = shot(rows2[1])
  let plain = color_of(bm_a, ax + 40, ay + 14)
  let picked = color_of(bm_b, bx + 40, by + 14)
  assert_true(plain != picked)
  // 选中行右侧的勾也是实像素（该行最右 20px 内有非底色）
  let mut ink = 0
  for y = 0; y < 28; y = y + 1 {
    for x = 138; x < 158; x = x + 1 {
      if color_of(bm_b, bx + x, by + y) != picked {
        ink = ink + 1
      }
    }
  }
  assert_true(ink > 0)
  // ✕ 清空：悬停 + 有值时热区在箭头左侧，清空同样回调
  root.set_hover(field.id)
  click_at(root, field, 130.0, 16.0)
  assert_eq(v.get(), "")
  assert_eq(changes, ["乙", ""])
}

///|
test "下拉选择：点浮层外收起后，再点字段立刻能重开（句柄活性）" {
  let v = @base.Store::new("甲")
  let (root, field) = mounted_with_overlay(
    select(["甲", "乙"], v, width=140.0),
    420.0,
    300.0,
  )
  click_at(root, field, 30.0, 16.0)
  assert_eq(@widget.overlay_count(), 1)
  root.relayout(420.0, 300.0)
  // 点浮层外：图层吃掉这一击并收起（组件的句柄就此失效）
  let _ = root.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: 380.0,
    y: 280.0,
    button: 1,
    mods: 0,
  })
  let _ = root.dispatch_pointer({
    kind: @widget.PointerKind::Up,
    x: 380.0,
    y: 280.0,
    button: 1,
    mods: 0,
  })
  assert_eq(@widget.overlay_count(), 0)
  // 第二次点字段应直接重开，而不是「先清旧句柄、要点两下」
  click_at(root, field, 30.0, 16.0)
  assert_eq(@widget.overlay_count(), 1)
}

///|
test "取色器：字段点开色板网格、点色块写值并收起、选中格描边出像素" {
  let cs = ["#111111", "#222222", "#333333", "#444444", "#555555", "#666666"]
  let v = @base.Store::new("#333333")
  let changes : Array[String] = []
  let (root, field) = mounted_with_overlay(
    color_picker(
      v,
      colors=cs,
      on_change=fn(c : String) -> Unit { changes.push(c) },
      width=180.0,
    ),
    460.0,
    320.0,
  )
  click_at(root, field, 40.0, 16.0)
  assert_eq(@widget.overlay_count(), 1)
  root.relayout(460.0, 320.0)
  // 面板 → 色板容器 → 两行（每行 5 格）
  let grid = overlay_kid(@widget.overlay_top_id(), 0).children()[0]
  let lines = grid.children()
  assert_eq(lines.length(), 2)
  assert_eq(lines[0].children().length(), 5)
  assert_eq(lines[1].children().length(), 1)
  // 面板按公式定尺寸 176x80；`set_padding` 改四边可选参数（没给的边按 0）
  // 后，色板容器不再有旧口径「只给左/上」留下的右下空带，网格占满面板
  assert_eq((grid.rect.w, grid.rect.h), (176.0, 80.0))
  match @widget.overlay_rect_of(@widget.overlay_top_id()) {
    Some(r) => assert_eq((r.w, r.h), (176.0, 80.0))
    None => assert_true(false)
  }
  // 选中格（第 3 格）比未选格多描边与白勾
  let c3 = lines[0].children()[2]
  let c4 = lines[0].children()[3]
  let (bm3, x3, y3) = shot(c3)
  let (bm4, x4, y4) = shot(c4)
  let mut diff = 0
  for y = 0; y < 26; y = y + 1 {
    for x = 0; x < 26; x = x + 1 {
      if color_of(bm3, x3 + x, y3 + y) != color_of(bm4, x4 + x, y4 + y) {
        diff = diff + 1
      }
    }
  }
  assert_true(diff > 20)
  // 点第 6 格（第二行那格）写值并收起
  click_at(root, lines[1].children()[0], 12.0, 12.0)
  assert_eq((v.get(), @widget.overlay_count()), ("#666666", 0))
  assert_eq(changes, ["#666666"])
}

///|
test "可编辑下拉：点开全量候选、提交文本即过滤、上下键移高亮、回车回填、Esc 收层" {
  let v = @base.Store::new("")
  let changes : Array[String] = []
  let (root, w) = mounted_with_overlay(
    select(
      ["甲一", "甲二", "乙三"],
      v,
      on_change=fn(s : String) -> Unit { changes.push(s) },
      width=140.0,
      focus_id=1,
      editable=true,
      clearable=false,
    ),
    420.0,
    320.0,
  )
  assert_eq(w.rect.w, 140.0)
  assert_eq(@widget.overlay_count(), 0)
  // 点字段：按下被里面的输入框消费，抬起冒泡到本组件才开层
  click_at(root, w, 30.0, 16.0)
  assert_eq(@widget.overlay_count(), 1)
  root.relayout(420.0, 320.0)
  assert_eq(select_rows(@widget.overlay_top_id()).length(), 3)
  // 输入法提交「甲」→ 过滤成两行并自动开层
  let _ = root.dispatch_commit(1, "甲")
  root.relayout(420.0, 320.0)
  assert_eq(@widget.overlay_count(), 1)
  assert_eq(select_rows(@widget.overlay_top_id()).length(), 2)
  // 下键移高亮：第 2 行亮起（浅底 + 勾），第 1 行不亮
  let (bm_a, ax, ay) = shot(select_rows(@widget.overlay_top_id())[0])
  let (bm_b, bx, by) = shot(select_rows(@widget.overlay_top_id())[1])
  assert_true(
    color_of(bm_a, ax + 40, ay + 14) != color_of(bm_b, bx + 40, by + 14),
  )
  let _ = root.dispatch_key(1, { press: true, keysym: @base.KS_DOWN, mods: 0, })
  let (bm_c, cx, cy) = shot(select_rows(@widget.overlay_top_id())[0])
  assert_true(
    color_of(bm_c, cx + 40, cy + 14) != color_of(bm_a, ax + 40, ay + 14),
  )
  // 回车取高亮那一项
  let _ = root.dispatch_key(1, {
    press: true,
    keysym: @base.KS_RETURN,
    mods: 0,
  })
  assert_eq((v.get(), @widget.overlay_count()), ("甲二", 0))
  assert_eq(changes, ["甲二"])
  // 再点开：过滤结果只剩一行；Esc 收层且不改值
  click_at(root, w, 30.0, 16.0)
  root.relayout(420.0, 320.0)
  assert_eq(select_rows(@widget.overlay_top_id()).length(), 1)
  let _ = root.dispatch_key(1, {
    press: true,
    keysym: @base.KS_ESCAPE,
    mods: 0,
  })
  assert_eq((@widget.overlay_count(), v.get()), (0, "甲二"))
  // 过滤到空集时不开层
  let _ = root.dispatch_commit(1, "丙")
  assert_eq(@widget.overlay_count(), 0)
}

///|
/// P2-e 口径：按钮皮肤折进样式槽——变体底色存 token 名（随主题现取），
/// 点亮态来自 hover/active 桶，`class` 覆盖后「所有状态一致」的旧口径照旧。
test "按钮皮肤走样式槽：hover 桶点亮、class 覆盖、语义色随主题现取" {
  let b = button("确定", variant=Solid, min_width=80.0)
  let root = mount_root([b], 200.0, 60.0)
  let w = kid(root, 0)
  let corner : () -> (Int32, Int32, Int32, Int32) = fn() -> (
    Int32,
    Int32,
    Int32,
    Int32,
  ) {
    // 左下角是内边距区，必是底色而非文字
    let bm = @render.Bitmap::new(200, 60)
    let p = @render.Painter::new(bm)
    root.paint(p)
    p.end()
    color_of(
      bm,
      (w.rect.x + 2.0).round().to_int(),
      (w.rect.y + w.rect.h - 3.0).round().to_int(),
    )
  }
  let base_c = corner()
  assert_true(base_c != (0, 0, 0, 0))
  assert_eq(base_c, colour_of_token("primary"))
  w.hovered = true
  assert_eq(corner(), colour_of_token("primary_hover"))
  w.hovered = false
  w.pressed = true
  // 按下档：比 hover 更接近主题色深端的填充（token primary_pressed）
  assert_eq(corner(), colour_of_token("primary_pressed"))
  w.pressed = false
  // 同一棵树不重建，换主题后现取新主色
  @theme.theme_apply(@theme.dark_theme())
  let dark_c = corner()
  @theme.theme_apply(@theme.default_theme())
  assert_true(dark_c != base_c)

  // 数「红底像素」：class 与散参数两条覆盖路径都用它
  let red_count : (@widget.Node, Bool) -> Int32 = fn(
    node : @widget.Node,
    lit : Bool,
  ) -> Int32 {
    let r = mount_root([node], 200.0, 60.0)
    let wt = kid(r, 0)
    wt.hovered = lit
    let bm = @render.Bitmap::new(200, 60)
    let p = @render.Painter::new(bm)
    r.paint(p)
    p.end()
    let mut n = 0
    for y = 0; y < 60; y = y + 1 {
      for x = 0; x < 200; x = x + 1 {
        let c = color_of(bm, x, y)
        if c.0 > 128 && c.1 < 64 && c.2 < 64 {
          n = n + 1
        }
      }
    }
    n
  }
  let by_param = button(
    "取消",
    variant=Solid,
    min_width=80.0,
    background_color="#ff0000",
  )
  // 散参数显式覆盖底色：常态与点亮态同色（旧口径「覆盖后悬停不变色」）
  assert_true(red_count(by_param, false) > 40)
  assert_true(red_count(by_param, true) > 40)
  // class 覆盖常态底色：常态变红，点亮态仍取内置皮肤的状态桶（与 CSS 同向）
  let by_class = button("取消", variant=Solid, min_width=80.0, class=[
    @style.style(background_color="#ff0000"),
  ])
  assert_true(red_count(by_class, false) > 40)
  assert_true(red_count(by_class, true) < 40)
}

///|
/// 参照色：token 名 → 当前主题的落色像素（用绘制层同一套解析）。
fn colour_of_token(name : String) -> (Int32, Int32, Int32, Int32) {
  let hex = @style.resolve_color(@style.Var(name))
  let bm = @render.Bitmap::new(4, 4)
  let p = @render.Painter::new(bm)
  p.set_fill_color(hex)
  p.fill_rect(0.0, 0.0, 4.0, 4.0)
  p.end()
  let c = bm.pixel(2, 2)
  (c.r, c.g, c.b, c.a)
}

///|
/// P2-e 口径：class 落在宿主上，标记画在内层子控件上——`paint_subset` 把 class 的
/// 绘制期属性（只这几条，布局属性不外溢）叠到标记控件的内置基调之上。
test "表单族只读样式槽：class 的绘制色落到标记控件" {
  let warm = fn(
    bm : @render.Bitmap,
    x0 : Int32,
    y0 : Int32,
    w : Int32,
    h : Int32,
  ) -> Int32 {
    let mut n = 0
    for y = y0; y < y0 + h; y = y + 1 {
      for x = x0; x < x0 + w; x = x + 1 {
        let c = color_of(bm, x, y)
        if c.0 > 128 && c.1 < 64 && c.2 < 64 {
          n = n + 1
        }
      }
    }
    n
  }
  let cool = fn(
    bm : @render.Bitmap,
    x0 : Int32,
    y0 : Int32,
    w : Int32,
    h : Int32,
  ) -> Int32 {
    let mut n = 0
    for y = y0; y < y0 + h; y = y + 1 {
      for x = x0; x < x0 + w; x = x + 1 {
        let c = color_of(bm, x, y)
        if c.2 > 128 && c.0 < 64 && c.1 < 64 {
          n = n + 1
        }
      }
    }
    n
  }
  // 复选框：勾（color）与未选框（border_color）各吃一条 class 属性
  let on = @base.Store::new(true)
  let root = mount_root(
    [
      checkbox("同意", on, class=[
        @style.style(color="#ff0000", border_color="#0000ff"),
      ]),
    ],
    200.0,
    40.0,
  )
  let box = kid(root, 0).children()[0]
  let bm = @render.Bitmap::new(200, 40)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  let bx = box.rect.x.round().to_int()
  let by = box.rect.y.round().to_int()
  // 选中：勾与框都取强调色（class 的 color）
  assert_true(warm(bm, bx, by, 14, 14) > 4)
  let off_box = @base.Store::new(false)
  let root_off = mount_root(
    [
      checkbox("不同意", off_box, class=[
        @style.style(color="#ff0000", border_color="#0000ff"),
      ]),
    ],
    200.0,
    40.0,
  )
  let ob = kid(root_off, 0).children()[0]
  let bm_off = @render.Bitmap::new(200, 40)
  let pp = @render.Painter::new(bm_off)
  root_off.paint(pp)
  pp.end()
  // 未选：框描边取 class 的 border_color
  assert_true(
    cool(bm_off, ob.rect.x.round().to_int(), ob.rect.y.round().to_int(), 14, 14) >
    10,
  )

  // 开关：开态底色吃 class 的 background_color，滑珠仍内置白
  let sw = @base.Store::new(true)
  let root2 = mount_root(
    [switch(sw, class=[@style.style(background_color="#ff0000")])],
    200.0,
    40.0,
  )
  let pill = kid(root2, 0).children()[0]
  let bm2 = @render.Bitmap::new(200, 40)
  let p2 = @render.Painter::new(bm2)
  root2.paint(p2)
  p2.end()
  let px0 = pill.rect.x.round().to_int()
  let py0 = pill.rect.y.round().to_int()
  // 胶囊左半（滑珠在右）整片是底色
  assert_true(warm(bm2, px0 + 1, py0 + 1, 14, 18) > 100)

  // 滑块：强调色吃 class 的 color（轨道底仍内置 border 色）
  let v = @base.Store::new(80.0)
  let root3 = mount_root(
    [
      slider(v, min=0.0, max=100.0, width=120.0, class=[
        @style.style(color="#ff0000"),
      ]),
    ],
    200.0,
    40.0,
  )
  let bar = kid(root3, 0)
  let bm3 = @render.Bitmap::new(200, 40)
  let p3 = @render.Painter::new(bm3)
  root3.paint(p3)
  p3.end()
  assert_true(warm(bm3, bar.rect.x.round().to_int(), 0, 120, 40) > 60)
}

///|
/// 主题色串（`#rrggbb`）→ 位图像素四元组，供逐像素比对绘制颜色。
fn rgb_of_hex(s : String) -> (Int32, Int32, Int32, Int32) {
  let d = fn(i : Int32) -> Int32 {
    let c = s.unsafe_get(i).to_int()
    if c >= 97 {
      c - 87
    } else if c >= 65 {
      c - 55
    } else {
      c - 48
    }
  }
  (d(1) * 16 + d(2), d(3) * 16 + d(4), d(5) * 16 + d(6), 255)
}

///|
test "步进器三格共框：同高、首尾相接、点 +/- 改值且触界禁用" {
  let st = @base.Store::new(1)
  let root = @widget.Widget::new()
  root.set_size(300.0, 80.0)
  root.set_column()
  let group = stepper(st, min=0, max=10).mount_into(root)
  root.relayout(300.0, 80.0)
  let cells = group.children()
  assert_eq(cells.length(), 3)
  let h = @theme.control_height
  // 外框那一圈由行容器画：两个钮与整组同高（自绘悬停底自己内缩 1px），
  // 中间格整格铺底，让出上下各 1px 给框与焦点环
  assert_eq(group.rect.h, h)
  assert_eq(cells[0].rect.h, h)
  assert_eq(cells[2].rect.h, h)
  assert_eq(cells[1].rect.h, h - 2.0)
  assert_eq(cells[1].rect.y - group.rect.y, 1.0)
  let mut x = 0.0
  for c in cells {
    assert_eq(c.rect.x, x)
    x = x + c.rect.w
  }
  assert_eq(group.rect.w, 108.0)
  let tap = fn(i : Int32) -> Unit {
    let c = cells[i]
    let _ = root.dispatch_pointer_to(c.id, {
      kind: @widget.PointerKind::Down,
      x: c.rect.x + 4.0,
      y: c.rect.y + 4.0,
      button: 1,
      mods: 0,
    })
    let _ = root.dispatch_pointer_to(c.id, {
      kind: @widget.PointerKind::Up,
      x: c.rect.x + 4.0,
      y: c.rect.y + 4.0,
      button: 1,
      mods: 0,
    })
  }
  tap(2)
  assert_eq(st.get(), 2)
  tap(0)
  assert_eq(st.get(), 1)
  // 夹到区间端点：min 那一侧的钮不再改值（禁用态跟着值走）
  st.set(0)
  tap(0)
  assert_eq(st.get(), 0)
}

///|
test "步进器悬停底不吃焦点环：环压在盒子最外一圈像素" {
  let st = @base.Store::new(7)
  let root = mount_root([stepper(st, min=0, max=10)], 260.0, 60.0)
  let row = kid(root, 0)
  let cell = row.children()[1]
  let plus = row.children()[2]
  let _ = root.set_focused_by_focus(cell.focus_id)
  plus.hovered = true
  let bm = @render.Bitmap::new(108, 32)
  let p = @render.Painter::new(bm)
  row.paint_at(p, row.rect.x, row.rect.y)
  p.end()
  let ring = rgb_of_hex(@theme.theme_primary())
  let hover = rgb_of_hex(@theme.theme_fill_hover())
  // 四条边的中点都是主题色环，悬停底从环内侧那一列才开始
  assert_eq(color_of(bm, 0, 16), ring)
  assert_eq(color_of(bm, 107, 16), ring)
  assert_eq(color_of(bm, 54, 0), ring)
  assert_eq(color_of(bm, 92, 31), ring)
  assert_eq(color_of(bm, 92, 1), hover)
  assert_eq(color_of(bm, 106, 16), hover)
}

///|
test "步进器契约收敛：初始越界与外部越界赋值都夹回区间并写回 Store" {
  let st = @base.Store::new(11)
  let root = mount_root([stepper(st, min=0, max=10)], 260.0, 60.0)
  // 初始值越界：构造期夹到 max
  assert_eq(st.get(), 10)
  // 第三方推越界值：订阅回调里同样收敛（写回 Store，旁路绑定一致）
  st.set(-3)
  assert_eq(st.get(), 0)
  st.set(99)
  assert_eq(st.get(), 10)
  // 界内值不受影响
  st.set(7)
  assert_eq(st.get(), 7)
  let _ = root
}

///|
test "步进器中间格可打字：只收数字，回车与失焦才回写并夹取" {
  let st = @base.Store::new(7)
  let root = mount_root([stepper(st, min=0, max=10)], 260.0, 60.0)
  let row = kid(root, 0)
  let cell = row.children()[1]
  let text_of = fn() -> String {
    match root.im_context_of(cell.focus_id) {
      Some((s, _)) => s
      None => "<无输入法上下文>"
    }
  }
  let _ = root.set_focused_by_focus(cell.focus_id)
  key(root, cell, 'a'.to_int(), mod_edit())
  key(root, cell, '2'.to_int(), 0)
  key(root, cell, '5'.to_int(), 0)
  assert_eq(text_of(), "25")
  // 没提交前值不动，字母键吃掉进不了串
  assert_eq(st.get(), 7)
  key(root, cell, 'x'.to_int(), 0)
  assert_eq(text_of(), "25")
  // 回车：夹到上界并回写
  key(root, cell, @base.KS_RETURN, 0)
  assert_eq(st.get(), 10)
  assert_eq(text_of(), "10")
  // 失焦即提交
  key(root, cell, 'a'.to_int(), mod_edit())
  key(root, cell, '3'.to_int(), 0)
  let _ = root.set_focused_by_focus(0)
  assert_eq(st.get(), 3)
  assert_eq(text_of(), "3")
  // 空串/负号这类不成数的串不改值，串回到现值
  let _ = root.set_focused_by_focus(cell.focus_id)
  key(root, cell, 'a'.to_int(), mod_edit())
  key(root, cell, @base.KS_BACKSPACE, 0)
  assert_eq(text_of(), "")
  key(root, cell, @base.KS_RETURN, 0)
  assert_eq(st.get(), 3)
  assert_eq(text_of(), "3")
  // 值从别处变（+/- 之外的路径）→ 串跟随
  st.set(4)
  assert_eq(text_of(), "4")
  // 长到越界的串：夹到上界，不在累加里溢出
  key(root, cell, 'a'.to_int(), mod_edit())
  let mut nines = 0
  while nines < 14 {
    key(root, cell, '9'.to_int(), 0)
    nines = nines + 1
  }
  key(root, cell, @base.KS_RETURN, 0)
  assert_eq(st.get(), 10)
  assert_eq(text_of(), "10")
}

///|
/// 控件位图上的最暗不透明像素：字色深浅档（常态/禁用态）用它分辨。
fn darkest_px(w : @widget.Widget) -> (Int32, Int32, Int32, Int32) {
  let bm = @render.Bitmap::new(
    w.rect.w.round().to_int(),
    w.rect.h.round().to_int(),
  )
  let p = @render.Painter::new(bm)
  w.paint_at(p, w.rect.x, w.rect.y)
  p.end()
  let mut dark = (255, 255, 255, 255)
  for y = 0; y < bm.height; y = y + 1 {
    for x = 0; x < bm.width; x = x + 1 {
      let c = color_of(bm, x, y)
      if c.3 > 0 && c.0 + c.1 + c.2 < dark.0 + dark.1 + dark.2 {
        dark = c
      }
    }
  }
  dark
}

///|
test "步进器：打字未成交先落值再步进，外部改值时禁用态跟随" {
  if !ui_text_guard() {
    return
  }
  let st = @base.Store::new(2)
  let root = mount_root([stepper(st, min=1, max=9)], 260.0, 60.0)
  let row = kid(root, 0)
  let cell = row.children()[1]
  let minus = row.children()[0]
  let plus = row.children()[2]
  let text_of = fn() -> String {
    match root.im_context_of(cell.focus_id) {
      Some((s, _)) => s
      None => "<无输入法上下文>"
    }
  }
  let tap = fn(w : @widget.Widget) -> Unit {
    let _ = root.dispatch_pointer_to(w.id, {
      kind: @widget.PointerKind::Down,
      x: w.rect.x + 4.0,
      y: w.rect.y + 4.0,
      button: 1,
      mods: 0,
    })
    let _ = root.dispatch_pointer_to(w.id, {
      kind: @widget.PointerKind::Up,
      x: w.rect.x + 4.0,
      y: w.rect.y + 4.0,
      button: 1,
      mods: 0,
    })
  }
  let _ = root.set_focused_by_focus(cell.focus_id)
  // 点 +/- 不吃焦点，格上那位数必须先成交再走步长（否则显示 5、加出 3）
  key(root, cell, 'a'.to_int(), mod_edit())
  key(root, cell, '5'.to_int(), 0)
  tap(minus)
  assert_eq(st.get(), 4)
  assert_eq(text_of(), "4")
  key(root, cell, 'a'.to_int(), mod_edit())
  key(root, cell, '7'.to_int(), 0)
  key(root, cell, @base.KS_UP, 0)
  assert_eq(st.get(), 8)
  assert_eq(text_of(), "8")
  // 空串不成数：不动值，串先回到现值再步进
  key(root, cell, 'a'.to_int(), mod_edit())
  key(root, cell, @base.KS_BACKSPACE, 0)
  tap(plus)
  assert_eq(st.get(), 9)
  assert_eq(text_of(), "9")
  // 越界的数按区间夹取
  key(root, cell, 'a'.to_int(), mod_edit())
  key(root, cell, '0'.to_int(), 0)
  key(root, cell, @base.KS_RETURN, 0)
  assert_eq(st.get(), 1)
  assert_eq(text_of(), "1")
  // 值从外部变到端点：触界那侧的禁用字色要跟上（禁用态跟着值走）
  let at_min = darkest_px(minus)
  st.set(5)
  assert_true(
    darkest_px(minus) != at_min,
    msg="外部改值后减号仍是禁用字色",
  )
}

///|
/// 从没点过输入框直接连按 +/-：值与格上串必须一路同步，不留「按钮一个数、
/// 框里另一个数」的各自为战。
test "步进器：未聚焦连按 +/-，值与中间格始终同一条" {
  let st = @base.Store::new(2)
  let root = mount_root([stepper(st, min=1, max=9)], 260.0, 60.0)
  let row = kid(root, 0)
  let cell = row.children()[1]
  let plus = row.children()[2]
  let text_of = fn() -> String {
    match root.im_context_of(cell.focus_id) {
      Some((s, _)) => s
      None => "<无输入法上下文>"
    }
  }
  let tap = fn(w : @widget.Widget) -> Unit {
    let _ = root.dispatch_pointer_to(w.id, {
      kind: @widget.PointerKind::Down,
      x: w.rect.x + 4.0,
      y: w.rect.y + 4.0,
      button: 1,
      mods: 0,
    })
    let _ = root.dispatch_pointer_to(w.id, {
      kind: @widget.PointerKind::Up,
      x: w.rect.x + 4.0,
      y: w.rect.y + 4.0,
      button: 1,
      mods: 0,
    })
  }

  tap(plus)
  tap(plus)
  assert_eq(st.get(), 4)
  assert_eq(text_of(), "4")
  // 到界再按：值与串都停在界上，不越界也不留残串
  st.set(8)
  tap(plus)
  tap(plus)
  assert_eq(st.get(), 9)
  assert_eq(text_of(), "9")
}

///|
test "色板描边贴盒边：内侧描边口径下左右上下同列" {
  let sel = fn() -> Bool { false }
  let root = mount_root(
    [color_swatch("#2D68C4", 26.0, 6.0, sel, fn() { () })],
    60.0,
    40.0,
  )
  let w = kid(root, 0)
  let (bm, _, _) = shot(w)
  let mid = 13
  let left = color_of(bm, 0, mid)
  let right = color_of(bm, 25, mid)
  let top = color_of(bm, mid, 0)
  let bottom = color_of(bm, mid, 25)
  let inner = color_of(bm, mid, mid)
  assert_true(
    left == right,
    msg="描边左右不对称（整圈往右下偏）",
  )
  assert_true(
    top == bottom,
    msg="描边上下不对称（整圈往右下偏）",
  )
  assert_true(left != inner, msg="描边没落在盒子边缘")
}

///|
/// 强调色像素计数（逐通道容差 48：AA 边缘的半覆盖不算，只数实心笔触）。
fn accent_count(
  bm : @render.Bitmap,
  x0 : Int32,
  y0 : Int32,
  w : Int32,
  h : Int32,
) -> Int32 {
  let acc = colour_of_token("primary")
  let near = fn(a : Int32, b : Int32) -> Bool { (a - b).abs() < 48 }
  let mut n = 0
  for y = y0; y < y0 + h; y = y + 1 {
    for x = x0; x < x0 + w; x = x + 1 {
      let c = color_of(bm, x, y)
      if near(c.0, acc.0) && near(c.1, acc.1) && near(c.2, acc.2) {
        n = n + 1
      }
    }
  }
  n
}

///|
/// 复选框标记区（14×14，去掉 1px 框线后的内部）。
fn box_inside(bm : @render.Bitmap, box : @widget.Widget) -> Int32 {
  accent_count(
    bm,
    box.rect.x.round().to_int() + 1,
    box.rect.y.round().to_int() + 1,
    12,
    12,
  )
}

///|
/// 勾要看得出是个勾：实心笔触覆盖 20 个像素以上；未选的那只框内不许掺强调色
/// （旧口径下上一只控件的圆弧路径会漏画进来，两只看起来都是实心块）。
test "复选框：勾是粗笔触，未选框内不掺强调色" {
  let on = @base.Store::new(true)
  let off = @base.Store::new(false)
  let root = mount_root(
    [checkbox("甲", on), checkbox("乙", off)],
    200.0,
    60.0,
  )
  let bm = @render.Bitmap::new(200, 60)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  assert_true(box_inside(bm, kid(root, 0).children()[0]) > 20)
  assert_eq(box_inside(bm, kid(root, 1).children()[0]), 0)
}

///|
/// 单选组同理：选中项=强调色环 + 强调色实心圆心，未选中项圆内只有灰环。
test "单选组：选中项是环加心，未选中项圆内干净" {
  let pick = @base.Store::new(0)
  let root = mount_root([radio_group(["甲", "乙", "丙"], pick)], 300.0, 40.0)
  let bm = @render.Bitmap::new(300, 40)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  let g = kid(root, 0)
  let dots = fn(i : Int32) -> @widget.Widget { g.children()[i].children()[0] }
  assert_true(box_inside(bm, dots(0)) > 12)
  assert_eq(box_inside(bm, dots(1)), 0)
  assert_eq(box_inside(bm, dots(2)), 0)
}

///|
/// 一行的格子图（每格 `#`/`.` 由谓词判「这格有没有东西」）。
/// 「有墨」取不透明度过半：环的 1.2px 描边是 AA 笔，阈值过高会整条看不见。
fn row_ink(
  bm : @render.Bitmap,
  y : Int32,
  x0 : Int32,
  n : Int32,
) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < n; i = i + 1 {
    let c = color_of(bm, x0 + i, y)
    out.push(if c.3 > 60 { "#" } else { "." })
  }
  out
}

///|
/// 「滑珠白」= 三通道全满（胶囊底色是浅灰，进不了这个判定）。
fn row_knob(
  bm : @render.Bitmap,
  y : Int32,
  x0 : Int32,
  n : Int32,
) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < n; i = i + 1 {
    let c = color_of(bm, x0 + i, y)
    out.push(
      if c.3 > 200 && c.0 > 250 && c.1 > 250 && c.2 > 250 {
        "#"
      } else {
        "."
      },
    )
  }
  out
}

///|
/// 「实心墨」= 不透明度过 200：AA 的淡格不计，用来量环/心的实体宽度。
fn ring_ink(
  bm : @render.Bitmap,
  y : Int32,
  x0 : Int32,
  n : Int32,
) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < n; i = i + 1 {
    let c = color_of(bm, x0 + i, y)
    out.push(if c.3 > 200 { "#" } else { "." })
  }
  out
}

///|
fn ink_span(row : Array[String], from : Int32, to : Int32) -> String {
  let mut s = ""
  for i = from; i < to; i = i + 1 {
    s = s + row[i]
  }
  s
}

///|
fn ink_text(row : Array[String]) -> String {
  ink_span(row, 0, row.length())
}

///|
/// 单选标记是「环—空白—心—空白—环」，不是糊成一片的实心板：中心行两端各
/// 两格是环，紧挨着各两格必须留白，中间六格是圆心（且是实心的）。
test "单选标记的环与心之间留得出一条空白" {
  let pick = @base.Store::new(0)
  let root = mount_root([radio_group(["甲"], pick)], 120.0, 30.0)
  let bm = @render.Bitmap::new(120, 30)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  let dot = kid(root, 0).children()[0].children()[0]
  let dy = dot.rect.y.round().to_int() + 7
  let dx = dot.rect.x.round().to_int()
  let row = row_ink(bm, dy, dx, 14)
  assert_eq(
    ink_span(row, 0, 2),
    "##",
    msg="环的左缘没落墨：\{ink_text(row)}",
  )
  assert_eq(
    ink_span(row, 2, 4),
    "..",
    msg="环与心之间没留出空白：\{ink_text(row)}",
  )
  assert_eq(
    ink_span(row, 4, 10),
    "######",
    msg="圆心没落在正中：\{ink_text(row)}",
  )
  assert_eq(
    ink_span(row, 10, 12),
    "..",
    msg="心与环之间没留出空白：\{ink_text(row)}",
  )
  assert_eq(
    ink_span(row, 12, 14),
    "##",
    msg="环的右缘没落墨：\{ink_text(row)}",
  )
  // 心是实心板：中段四格（直径内部）不透明度过 200，环沿线也不留空洞。
  // 圆心直径两端的边缘格不进这条判据——cairo 按面积采样给 ~196（0.76 覆盖），
  // 纯光栅器按「像素是一格」的口径算满 255，两后端方法面同形但边缘格读数
  // 不同；两端「有墨」已由上面阈值 60 的形态判据覆盖。
  assert_eq(
    ink_span(ring_ink(bm, dy, dx, 14), 5, 9),
    "####",
    msg="圆心不是实心的",
  )
  for j in [1, 6, 7, 12] {
    let r = row_ink(bm, dot.rect.y.round().to_int() + j, dx, 14)
    assert_true(ink_text(r).contains("#"), msg="环的第 \{j} 行整行没墨")
  }
}

///|
/// 开关是胶囊 + 圆珠：四角落在胶囊弧外（不落墨），滑珠按行收窄成圆
/// （中缝 16 格满宽、上下两行只剩 6 格），不是两块直角矩形。
test "开关是胶囊与圆珠，四角不落墨" {
  let on = @base.Store::new(false)
  let root = mount_root([switch(on)], 120.0, 30.0)
  let bm = @render.Bitmap::new(120, 30)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  let pill = kid(root, 0).children()[0]
  let px = pill.rect.x.round().to_int()
  let py = pill.rect.y.round().to_int()
  let alpha = fn(dx : Int32, dy : Int32) -> Int32 {
    color_of(bm, px + dx, py + dy).3
  }
  assert_true(
    alpha(0, 0) < 60,
    msg="左上角该在胶囊弧外，却落了墨",
  )
  assert_true(
    alpha(39, 19) < 60,
    msg="右下角该在胶囊弧外，却落了墨",
  )
  assert_true(alpha(20, 10) > 200, msg="胶囊正中没落墨")
  // 关态滑珠贴左：圆心在 (10, 10)、半径 8 → 中缝满宽，上下两行只剩中段
  let mid = row_knob(bm, py + 9, px, 40)
  assert_eq(
    ink_span(mid, 3, 17),
    "##############",
    msg="滑珠中缝不满宽：\{ink_text(mid)}",
  )
  for j in [4, 15] {
    let edge = row_knob(bm, py + j, px, 40)
    assert_eq(
      ink_span(edge, 5, 15),
      "##########",
      msg="滑珠第 \{j} 行不是圆的：\{ink_text(edge)}",
    )
  }
}

///|
/// 复选框框线是内描边：四条边与四个角都落满一格。换成居中式描边就不行了—
/// 标记在行里居中，原点常落在半像素上（14 高的标记放进 17 高的行 → y=1.5），
/// 1px 会摊成两行各半墨，框看着发虚变淡。
test "复选框框线：方角模式四边四角满墨，圆角模式角点让位、边中仍满墨" {
  let st = @base.Store::new(false)
  let root = mount_root([checkbox("甲", st)], 120.0, 30.0)
  let box = kid(root, 0).children()[0]
  let bx = box.rect.x.round().to_int()
  let by = box.rect.y.round().to_int()
  let draw = fn() -> @render.Bitmap {
    let bm = @render.Bitmap::new(120, 30)
    let p = @render.Painter::new(bm)
    root.paint(p)
    p.end()
    bm
  }
  let alpha_of = fn(bm : @render.Bitmap, dx : Int32, dy : Int32) -> Int32 {
    color_of(bm, bx + dx, by + dy).3
  }
  let edges : Array[(Int32, Int32)] = [(7, 0), (7, 13), (0, 7), (13, 7)]
  let corners : Array[(Int32, Int32)] = [(0, 0), (13, 0), (0, 13), (13, 13)]
  @theme.corners_round_set(false)
  let sq = draw()
  for (dx, dy) in edges + corners {
    assert_true(
      alpha_of(sq, dx, dy) > 200,
      msg="方角框线在 \{dx},\{dy} 没落满墨",
    )
  }
  @theme.corners_round_set(true)
  let rd = draw()
  for (dx, dy) in edges {
    assert_true(
      alpha_of(rd, dx, dy) > 200,
      msg="圆角框线在 \{dx},\{dy} 没落满墨",
    )
  }
  for (dx, dy) in corners {
    assert_true(
      alpha_of(rd, dx, dy) <= 200,
      msg="圆角模式角点 \{dx},\{dy} 应当让位",
    )
  }
}

///|
/// 键盘可及性：控件默认自动领焦点号进 Tab 链，空格/回车激活、
/// 方向键调值。键只在按下投递（宿主口径），测试直接 `dispatch_key`。
test "键盘可及性：复选/开关自动领号进 Tab 链，空格与回车切换，禁用不吃键" {
  let on = @base.Store::new(false)
  let sw = @base.Store::new(false)
  let dis = @base.Store::new(false)
  let root = mount_root(
    [checkbox("甲", on), switch(sw), checkbox("乙", dis, disabled=true)],
    300.0,
    140.0,
  )
  let cb = kid(root, 0)
  let st = kid(root, 1)
  let dc = kid(root, 2)
  assert_true(cb.focus_id > 0 && st.focus_id > 0 && cb.focus_id != st.focus_id)
  // 两只都在 Tab 链里（树序读数收得到）
  let ids = root.focus_ids()
  let has = fn(id : Int32) -> Bool {
    let mut found = false
    for v in ids {
      if v == id {
        found = true
      }
    }
    found
  }
  assert_true(has(cb.focus_id) && has(st.focus_id))
  // 空格开、回车关
  let _ = root.dispatch_key(cb.focus_id, {
    press: true,
    keysym: @base.KS_SPACE,
    mods: 0,
  })
  assert_true(on.get())
  let _ = root.dispatch_key(cb.focus_id, {
    press: true,
    keysym: @base.KS_RETURN,
    mods: 0,
  })
  assert_eq(on.get(), false)
  // 开关同口径
  let _ = root.dispatch_key(st.focus_id, {
    press: true,
    keysym: @base.KS_SPACE,
    mods: 0,
  })
  assert_true(sw.get())
  // 禁用态不吃键
  let _ = root.dispatch_key(dc.focus_id, {
    press: true,
    keysym: @base.KS_SPACE,
    mods: 0,
  })
  assert_eq(dis.get(), false)
}

///|
test "键盘可及性：单选空格选中本项，左右键在组内环绕换选" {
  let v = @base.Store::new(0)
  let root = mount_root([radio_group(["甲", "乙", "丙"], v)], 300.0, 120.0)
  let group = kid(root, 0)
  assert_eq(group.kids.length(), 3)
  let item0 = group.kids[0]
  let item2 = group.kids[2]
  assert_true(item0.focus_id > 0 && item2.focus_id > 0)
  let key = fn(w : @widget.Widget, ks : Int32) -> Unit {
    let _ = root.dispatch_key(w.focus_id, { press: true, keysym: ks, mods: 0, })
  }
  key(item2, @base.KS_SPACE)
  assert_eq(v.get(), 2)
  // ←/↑/→/↓ 都按「焦点项的下标」换选（不是相对当前值），到头环绕
  key(item2, @base.KS_LEFT)
  assert_eq(v.get(), 1)
  key(item2, @base.KS_RIGHT)
  assert_eq(v.get(), 0)
  // 换选只看焦点项的下标：焦点还在丙（idx 2），→ 恒给 0、↑ 给 1
  key(item2, @base.KS_RIGHT)
  assert_eq(v.get(), 0)
  key(item2, @base.KS_UP)
  assert_eq(v.get(), 1)
  key(item0, @base.KS_RETURN)
  assert_eq(v.get(), 0)
}

///|
test "键盘可及性：滑块方向键增减与 Home/End、步进器上下加减、评分箭头改星" {
  let key = fn(root : @widget.Widget, w : @widget.Widget, ks : Int32) -> Unit {
    let _ = root.dispatch_key(w.focus_id, { press: true, keysym: ks, mods: 0, })
  }
  let sv = @base.Store::new(50.0)
  let root = mount_root([slider(sv, step=10.0)], 300.0, 60.0)
  let sl = kid(root, 0)
  assert_true(sl.focus_id > 0)
  key(root, sl, @base.KS_RIGHT)
  assert_eq(sv.get(), 60.0)
  key(root, sl, @base.KS_LEFT)
  assert_eq(sv.get(), 50.0)
  key(root, sl, @base.KS_END)
  assert_eq(sv.get(), 100.0)
  key(root, sl, @base.KS_HOME)
  assert_eq(sv.get(), 0.0)
  let nv = @base.Store::new(5)
  let root2 = mount_root([stepper(nv, min=0, max=10, step=2)], 300.0, 60.0)
  let sp = kid(root2, 0)
  // Tab 位落在中间格（输入框）：↑/↓ 经祖先链步进，←/→ 归光标不改值
  let cell = sp.children()[1]
  assert_true(cell.focus_id > 0)
  key(root2, cell, @base.KS_UP)
  assert_eq(nv.get(), 7)
  key(root2, cell, @base.KS_DOWN)
  assert_eq(nv.get(), 5)
  // 步进器只吃上下方向键（Home/End 走滑块），触界侧吃掉键但不改值
  key(root2, cell, @base.KS_HOME)
  assert_eq(nv.get(), 5)
  key(root2, cell, @base.KS_UP)
  key(root2, cell, @base.KS_UP)
  assert_eq(nv.get(), 9)
  key(root2, cell, @base.KS_UP)
  assert_eq(nv.get(), 10)
  key(root2, cell, @base.KS_UP)
  assert_eq(nv.get(), 10)
  let rv = @base.Store::new(3)
  let changes : Array[Int32] = []
  let root3 = mount_root(
    [rate(rv, on_change=fn(x : Int32) -> Unit { changes.push(x) })],
    200.0,
    40.0,
  )
  let rt = kid(root3, 0)
  assert_true(rt.focus_id > 0)
  key(root3, rt, @base.KS_RIGHT)
  assert_eq((rv.get(), changes.length()), (4, 1))
  key(root3, rt, @base.KS_END)
  assert_eq(rv.get(), 5)
  key(root3, rt, @base.KS_LEFT)
  assert_eq(rv.get(), 4)
  key(root3, rt, @base.KS_HOME)
  assert_eq(rv.get(), 1)
}

///|
test "键盘可及性：按钮空格/回车激活，禁用不吃键" {
  let n = Ref(0)
  let root = mount_root(
    [
      button("确定", on_click=fn() -> Unit { n.val = n.val + 1 }),
      button("禁用", disabled=true, on_click=fn() -> Unit {
        n.val = n.val + 10
      }),
    ],
    300.0,
    60.0,
  )
  let b0 = kid(root, 0)
  let b1 = kid(root, 1)
  assert_true(b0.focus_id > 0 && b1.focus_id > 0)
  let _ = root.dispatch_key(b0.focus_id, {
    press: true,
    keysym: @base.KS_RETURN,
    mods: 0,
  })
  assert_eq(n.val, 1)
  let _ = root.dispatch_key(b0.focus_id, {
    press: true,
    keysym: @base.KS_SPACE,
    mods: 0,
  })
  assert_eq(n.val, 2)
  let _ = root.dispatch_key(b1.focus_id, {
    press: true,
    keysym: @base.KS_SPACE,
    mods: 0,
  })
  assert_eq(n.val, 2)
}

///|
test "键盘可及性：下拉选择空格开层、上下移高亮、回车回填、Esc 收层" {
  let v = @base.Store::new("")
  let (root, w) = mounted_with_overlay(
    select(["甲", "乙", "丙"], v, width=140.0),
    420.0,
    320.0,
  )
  assert_true(w.focus_id > 0)
  let key = fn(ks : Int32) -> Unit {
    let _ = root.dispatch_key(w.focus_id, { press: true, keysym: ks, mods: 0, })
  }
  // 关着时下键也能开层
  key(@base.KS_DOWN)
  root.relayout(420.0, 320.0)
  assert_eq(@widget.overlay_count(), 1)
  // ↓ 移到第 2 行，回车取高亮
  key(@base.KS_DOWN)
  key(@base.KS_RETURN)
  assert_eq((v.get(), @widget.overlay_count()), ("乙", 0))
  // 空格再开（高亮先对到当前值所在行），Esc 收层不改值
  key(@base.KS_SPACE)
  root.relayout(420.0, 320.0)
  assert_eq(@widget.overlay_count(), 1)
  key(@base.KS_ESCAPE)
  assert_eq((v.get(), @widget.overlay_count()), ("乙", 0))
  @widget.overlay_clear()
}

///|
test "键盘可及性：取色器回车开层、方向键移格、回车取色" {
  let v = @base.Store::new("")
  let (root, w) = mounted_with_overlay(
    color_picker(v, colors=["#111111", "#222222", "#333333"], width=160.0),
    420.0,
    320.0,
  )
  assert_true(w.focus_id > 0)
  let key = fn(ks : Int32) -> Unit {
    let _ = root.dispatch_key(w.focus_id, { press: true, keysym: ks, mods: 0, })
  }
  key(@base.KS_RETURN)
  root.relayout(420.0, 320.0)
  assert_eq(@widget.overlay_count(), 1)
  key(@base.KS_RIGHT)
  key(@base.KS_RETURN)
  assert_eq((v.get(), @widget.overlay_count()), ("#222222", 0))
  @widget.overlay_clear()
}

///|
/// 图标位口径：`icon` 给了测量就多算「图标+间距」槽（同文本恰宽 20）、
/// 左槽只有图标落墨（素版同区域是纯底色）；`min_width` 主导时两版同宽。
test "按钮图标位：测量让位、左槽落墨、文字盒右移" {
  if !ui_text_guard() {
    return
  }
  let w_of : (@widget.Node) -> Double = fn(node : @widget.Node) -> Double {
    kid(mount_root([node], 300.0, 60.0), 0).rect.w
  }
  assert_eq(
    w_of(button("确定", icon=Some(@icons.IconKind::Plus))) -
    w_of(button("确定")),
    20.0,
  )
  let strip_glyphs : (@widget.Node) -> Int32 = fn(
    node : @widget.Node,
  ) -> Int32 {
    let r = mount_root([node], 260.0, 60.0)
    let wt = kid(r, 0)
    let bm = @render.Bitmap::new(260, 60)
    let p = @render.Painter::new(bm)
    r.paint(p)
    p.end()
    let bg = color_of(
      bm,
      (wt.rect.x + 2.0).to_int(),
      (wt.rect.y + 2.0).to_int(),
    )
    let mut n = 0
    // 左槽 = 内容区起点起 14 宽（12..26），上下留边避开圆角
    let y_top = wt.rect.h.to_int() - 6
    for y = 6; y < y_top; y = y + 1 {
      for x = 12; x < 27; x = x + 1 {
        let c = color_of(
          bm,
          (wt.rect.x + x.to_double()).to_int(),
          (wt.rect.y + y.to_double()).to_int(),
        )
        if (c.0 - bg.0).abs() > 24 ||
          (c.1 - bg.1).abs() > 24 ||
          (c.2 - bg.2).abs() > 24 {
          n = n + 1
        }
      }
    }
    n
  }
  assert_eq(strip_glyphs(button("确定", min_width=220.0)), 0)
  assert_true(
    strip_glyphs(
      button("确定", min_width=220.0, icon=Some(@icons.IconKind::Plus)),
    ) >
    0,
  )
}

///|
/// 开关的回调只在用户拨动时触发；外部直接写 Store 不回调（与步进器同口径）。
test "开关 on_change：用户拨动才回调，外部写值不回调" {
  let on = @base.Store::new(false)
  let hits : Ref[Int32] = Ref(0)
  let seen : Ref[Bool] = Ref(false)
  let root = mount_root(
    [
      switch(on, on_change=fn(v) {
        hits.val = hits.val + 1
        seen.val = v
      }),
    ],
    240.0,
    60.0,
  )
  let row = kid(root, 0)
  let _ = click(row, row.rect.x + 10.0, row.rect.y + 10.0)
  assert_eq((on.get(), hits.val, seen.val), (true, 1, true))
  on.set(false)
  assert_eq(hits.val, 1)
}

///|
test "步进器：+/- 格声明点它不让位（宿主 blur 语义跳过），中间格独占焦点号" {
  let st = @base.Store::new(5)
  let root = mount_root([stepper(st)], 260.0, 60.0)
  let row = kid(root, 0)
  let cell = row.children()[1]
  let minus = row.children()[0]
  let plus = row.children()[2]
  assert_eq(minus.focus_id, 0)
  assert_eq(minus.keep_focus_on_click, true)
  assert_eq(plus.keep_focus_on_click, true)
  let _ = root.set_focused_by_focus(cell.focus_id)
  let _ = root.dispatch_pointer_to(minus.id, {
    kind: @widget.PointerKind::Down,
    x: 4.0,
    y: 4.0,
    button: 1,
    mods: 0,
  })
  let _ = root.dispatch_pointer_to(minus.id, {
    kind: @widget.PointerKind::Up,
    x: 4.0,
    y: 4.0,
    button: 1,
    mods: 0,
  })
  assert_eq(st.get(), 4)
  assert_eq(cell.focused, true)
}

///|
test "链接：自动领号进 Tab 链，空格/回车激活" {
  let hits = Ref(0)
  let root = mount_root([link("点我", fn() { hits.val += 1 })], 120.0, 30.0)
  let a = kid(root, 0)
  assert_true(a.focus_id != 0)
  let _ = root.set_focused_by_focus(a.focus_id)
  assert_eq(a.focused, true)
  key(root, a, @base.KS_RETURN, 0)
  assert_eq(hits.val, 1)
  key(root, a, @base.KS_SPACE, 0)
  assert_eq(hits.val, 2)
}

///|
/// 模拟一次打字：按焦点 id 走控件层的按键路由（与宿主同一条链）。
fn type_key(root : @widget.Widget, focus_id : Int32, keysym : Int32) -> Unit {
  let _ = root.dispatch_key(focus_id, { press: true, keysym, mods: 0, })
}

///|
test "步进器:聚焦中间格即全选,打字整体替换;↑↓ 步进后同样全选" {
  let s = @base.Store::new(12)
  let a = @widget.test_app(
    @shell.fake_session(910, @shell.host_new_wid(), false, 300, 200),
  )
  a.root.set_column()
  @widget.mount_children(a.root, [stepper(s, min=0, max=999)])
  a.root.relayout(300.0, 200.0)
  // root[0] 是浮层图层（test_app 建宿主时挂上），步进器是 root[1]
  let cell = a.root.children()[1].children()[1]
  // 聚焦（与点 +/- 后的 take_focus 同一条 focus_by_id 路）：on_focus_change 全选
  let _ = a.focus_by_id(cell.focus_id)
  // 全选后打 7：整体替换（不是在 12 中间插成 172 / 17）
  type_key(a.root, cell.focus_id, '7'.to_int())
  type_key(a.root, cell.focus_id, @base.KS_RETURN)
  assert_eq(s.get(), 7)
  // ↑ 步进一格（7→8），焦点未动也重新全选，再打 3 仍是整体替换
  type_key(a.root, cell.focus_id, @base.KS_UP)
  assert_eq(s.get(), 8)
  type_key(a.root, cell.focus_id, '3'.to_int())
  type_key(a.root, cell.focus_id, @base.KS_RETURN)
  assert_eq(s.get(), 3)
}

///|
test "步进器:到界那侧按钮呈禁用档(灰底,光标出禁止形)" {
  match @text.measure("Ag", 13.0) {
    Some(_) => ()
    None => {
      println("ui: skip (无文本测量后端)")
      return
    }
  }
  let s = @base.Store::new(0)
  let a = @widget.test_app(
    @shell.fake_session(911, @shell.host_new_wid(), false, 300, 200),
  )
  a.root.set_column()
  @widget.mount_children(a.root, [stepper(s, min=0, max=2)])
  a.root.relayout(300.0, 200.0)
  let row = a.root.children()[1]
  let minus = row.children()[0]
  let plus = row.children()[2]
  let my = minus.rect.y + minus.rect.h / 2.0
  // 到界（0 已是下界）：减号侧禁止光标，加号侧仍是手型
  assert_eq(
    a.root.cursor_at(minus.rect.x + 16.0, my),
    @widget.CURSOR_NOT_ALLOWED,
  )
  assert_eq(a.root.cursor_at(plus.rect.x + 16.0, my), @widget.CURSOR_HAND)
  // 禁用底：像素上减号侧是 fill_hover 灰底（≠外框面板底），加号侧无底
  let bm = @render.Bitmap::new(300, 200)
  let p = @render.Painter::new(bm)
  a.root.paint(p)
  p.end()
  fn px(x : Int32, y : Int32) -> (Int32, Int32, Int32, Int32) {
    let c = bm.pixel(x, y)
    (c.r, c.g, c.b, c.a)
  }
  let dis = px((minus.rect.x + 8.0).round().to_int(), my.round().to_int())
  let en = px((plus.rect.x + 8.0).round().to_int(), my.round().to_int())
  assert_true(dis != en)
}

///|
/// 门面示范（headless-tester P1 迁移口径）：新增用例一律走 `@uitest`——
/// 按 name 定位、Tester::click 中心点击、动态文本经 label 面断言。
/// 既有用例与私有 click 不动（自定义坐标语义 17/19 处，见方案落地注）。
test "门面示范：复选框点选与文本断言（@uitest 写法）" {
  let on = @base.Store::new(false)
  let t = @uitest.mount_all(
    [
      checkbox("同意条款", on).named("agree"),
      bind_label(on, fn(v) { if v { "已勾选" } else { "未勾选" } }).named(
        "state",
      ),
    ],
    260.0,
    80.0,
  )
  assert_eq(t.text(t.by_name("state")), Some("未勾选"))
  assert_eq(on.get(), false)
  t.click(t.by_name("agree"))
  assert_eq(on.get(), true)
  t.frame()
  assert_eq(t.text(t.by_name("state")), Some("已勾选"))
  // 再点回来；role 面未写时给空串
  t.click(t.by_name("agree"))
  assert_eq(on.get(), false)
  t.frame()
  assert_eq(t.text(t.by_name("state")), Some("未勾选"))
}
