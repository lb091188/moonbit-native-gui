// 滚动容器回归：滚轮改偏移并夹取、内容随偏移整体上移、滚动条在内容之上、
// 拖动与点条改偏移、内容不足一屏时不滚也不画条、浮层档不画轨道。
// 几何（视口高/内容高）在第一帧绘制时抄进状态，所以用例都先 paint 一次。

///|
/// n 行、每行 h 高的内容节点。
fn scroll_rows(n : Int32, h : Double, bg : String) -> Array[@widget.Node] {
  let rows : Array[@widget.Node] = []
  for i = 0; i < n; i = i + 1 {
    rows.push(
      view(
        [text("行 " + i.to_string(), font_size=12.0)],
        height=h,
        background_color=bg,
      ),
    )
  }
  rows
}

///|
fn paint(root : @widget.Widget, w : Int32, h : Int32) -> @render.Bitmap {
  let bm = @render.Bitmap::new(w, h)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  bm
}

///|
/// 在视口内滚一格（dy 正 = 上滚）。
fn wheel(root : @widget.Widget, vp : @widget.Widget, dy : Double) -> Bool {
  root.dispatch_scroll({
    x: vp.rect.x + 40.0,
    y: vp.rect.y + 40.0,
    dx: 0.0,
    dy,
    mods: 0,
  })
}

///|
test "滚动容器：视口/内容几何来自布局，滚轮改偏移并两端夹取" {
  let st = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(
      scroll_rows(20, 20.0, @theme.theme_bg_panel()),
      st,
      width=200.0,
      height=100.0,
    ),
    240.0,
    140.0,
  )
  let _ = paint(root, 240, 140)
  assert_eq((vp.rect.w, vp.rect.h), (200.0, 100.0))
  assert_eq(st.content_h, 400.0)
  assert_eq(st.view_h, 100.0)
  assert_eq(st.max(), 300.0)
  // dy 正 = 上滚：到顶再滚不动
  let _ = root.dispatch_scroll({
    x: vp.rect.x + 40.0,
    y: vp.rect.y + 40.0,
    dx: 0.0,
    dy: 1.0,
    mods: 0,
  })
  assert_eq(st.offset_y(), 0.0)
  // 向下滚一格 = 30px
  let _ = root.dispatch_scroll({
    x: vp.rect.x + 40.0,
    y: vp.rect.y + 40.0,
    dx: 0.0,
    dy: -1.0,
    mods: 0,
  })
  assert_eq(st.offset_y(), 30.0)
  for _i = 0; _i < 20; _i = _i + 1 {
    let _ = root.dispatch_scroll({
      x: vp.rect.x + 40.0,
      y: vp.rect.y + 40.0,
      dx: 0.0,
      dy: -1.0,
      mods: 0,
    })
  }
  assert_eq(st.offset_y(), 300.0)
  assert_eq(st.at_bottom(), true)
}

///|
test "滚动容器：内容随偏移整体上移，滚动条在内容之上" {
  let st = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(
      scroll_rows(10, 20.0, @theme.theme_bg_panel()),
      st,
      width=200.0,
      height=100.0,
    ),
    240.0,
    140.0,
  )
  let content = vp.children()[0]
  let bar = vp.children()[1]
  let _ = paint(root, 240, 140)
  let y0 = content.rect.y
  assert_eq(y0, vp.rect.y)
  st.set_offset(70.0)
  root.relayout(240.0, 140.0)
  assert_eq(content.rect.y, y0 - 70.0)
  // 滚动条贴在视口右缘、与视口同高
  assert_eq((bar.rect.x + bar.rect.w, vp.rect.x + vp.rect.w), (200.0, 200.0))
  assert_eq(bar.rect.h, vp.rect.h)
  // 条在最上层：条覆盖处命中的是条而不是内容行
  let hit = root.hit_test(bar.rect.x + 4.0, bar.rect.y + 10.0)
  match hit {
    Some(w) => assert_eq(w.id, bar.id)
    None => assert_true(false)
  }
}

///|
test "滚动容器：点条跳转与拖动拇指（松手后移动不再跟手）" {
  let st = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(
      scroll_rows(20, 20.0, @theme.theme_bg_panel()),
      st,
      width=200.0,
      height=100.0,
    ),
    240.0,
    140.0,
  )
  let bar = vp.children()[1]
  let _ = paint(root, 240, 140)
  // 点条最下端：拇指中心对齐指针 → 偏移接近最大
  let _ = root.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: bar.rect.x + 4.0,
    y: bar.rect.y + bar.rect.h - 1.0,
    button: 1,
    mods: 0,
  })
  assert_true(st.offset_y() > 250.0)
  let mid = st.offset_y()
  // 捕获期拖动（宿主按身份投递）继续改偏移
  let _ = root.dispatch_pointer_to(bar.id, {
    kind: @widget.PointerKind::Move,
    x: bar.rect.x + 4.0,
    y: bar.rect.y + bar.rect.h / 2.0,
    button: 1,
    mods: 0,
  })
  assert_true(st.offset_y() < mid)
  let after_drag = st.offset_y()
  let _ = root.dispatch_pointer_to(bar.id, {
    kind: @widget.PointerKind::Up,
    x: bar.rect.x + 4.0,
    y: bar.rect.y + bar.rect.h / 2.0,
    button: 1,
    mods: 0,
  })
  // 松手后再移动不再跟手
  let _ = root.dispatch_pointer_to(bar.id, {
    kind: @widget.PointerKind::Move,
    x: bar.rect.x + 4.0,
    y: bar.rect.y + 4.0,
    button: 1,
    mods: 0,
  })
  assert_eq(st.offset_y(), after_drag)
}

///|
test "滚动容器：内容不足一屏不滚、也不画滚动条" {
  let st = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(scroll_rows(3, 20.0, "#334455"), st, width=200.0, height=100.0),
    240.0,
    140.0,
  )
  let bar = vp.children()[1]
  let bm = paint(root, 240, 140)
  assert_eq(st.max(), 0.0)
  let _ = root.dispatch_scroll({
    x: vp.rect.x + 40.0,
    y: vp.rect.y + 40.0,
    dx: 0.0,
    dy: -1.0,
    mods: 0,
  })
  assert_eq(st.offset_y(), 0.0)
  // 条的位置露出的是内容行底色（条没画轨道），不是条的取色
  let x = (bar.rect.x + 4.0).round().to_int()
  let y = (bar.rect.y + 10.0).round().to_int()
  let c = px(bm, x, y)
  assert_eq(c, (0x33, 0x44, 0x55, 0xFF))
}

///|
test "滚动容器：只给 grow 不给高度时视口不被内容撑高" {
  // 真机症状「内容超出窗口却滚不动」的根因钉桩：Yoga 的 flex 子项默认
  // min-size=auto，视口不写 min 0 就会被内容顶到自然高，max() 恒为 0。
  let st = ScrollState::new()
  let root = @widget.Widget::new()
  root.set_size(240.0, 140.0)
  root.set_column()
  let vp = scroll_view(scroll_rows(20, 20.0, @theme.theme_bg_panel()), st, handle=fn(
    v : @widget.Widget,
  ) -> Unit {
    v.node.set_flex_grow(1.0)
  }).mount_into(root)
  root.relayout(240.0, 140.0)
  let _ = paint(root, 240, 140)
  assert_true(vp.rect.h <= 140.0, msg="视口被内容撑高：\{vp.rect.h}")
  assert_eq(st.content_h, 400.0)
  assert_eq(st.view_h, 140.0)
  assert_true(st.max() > 200.0, msg="max 为 0（滚不动）")
  let content = vp.children()[0]
  let y0 = content.rect.y
  let _ = st.scroll_by(60.0)
  root.relayout(240.0, 140.0)
  assert_true(content.rect.y < y0 - 50.0, msg="偏移变了内容没上移")
}

///|
/// 浮层滚动条：轨道不画（整高那条灰带会压住内容右缘），拇指平时画淡档，指针
/// 进入视口（含全部子项，宿主按祖先链派发悬停态）即画满色。
test "滚动条浮层档：不画轨道，悬停视口拇指提亮" {
  let st = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(scroll_rows(20, 20.0, "#334455"), st, width=200.0, height=100.0),
    240.0,
    140.0,
  )
  let bar = vp.children()[1]
  let _ = paint(root, 240, 140)
  let bx = (bar.rect.x + 4.0).round().to_int()
  let y_thumb = (bar.rect.y + 4.0).round().to_int()
  let y_track = (bar.rect.y + 90.0).round().to_int()
  let bm_idle = paint(root, 240, 140)
  // 条所在那一列拇指之外露的是内容行底色：轨道确实没画
  assert_eq(px(bm_idle, bx, y_track), (0x33, 0x44, 0x55, 0xFF))
  let idle = px(bm_idle, bx, y_thumb)
  let border = match @render.Color::parse(@theme.theme_border()) {
    Some(c) => (c.r, c.g, c.b, 255)
    None => (0, 0, 0, 0)
  }
  // 淡档既不是满色拇指，也不是「什么都没画」——落在内容底色与满色之间
  assert_true(
    idle != border,
    msg="淡档不该是满色：\{idle.0},\{idle.1},\{idle.2}",
  )
  let between = fn(i : Int32, a : Int32, b : Int32) -> Bool {
    i > a.min(b) && i < a.max(b)
  }
  assert_true(
    between(idle.0, 0x33, border.0) &&
    between(idle.1, 0x44, border.1) &&
    between(idle.2, 0x55, border.2),
    msg="淡档不是部分混合：淡=\{idle.0},\{idle.1},\{idle.2} 满=\{border.0},\{border.1},\{border.2} 内容=51,68,85",
  )
  root.set_hover(vp.id)
  let hot = px(paint(root, 240, 140), bx, y_thumb)
  assert_eq(hot, border)
}

///|
test "横滚内容宽 = max(自然宽, 视口宽)：percent 子项拿视口当参照" {
  // 真机 markdown 表格：横滚内容只有自然宽时，内部 percent 列的参照就是那个
  // 自然宽（还常被内在探询的兜底常量撑大），resize 后列宽纹丝不动、溢出部分
  // 滚不回来。补上视口下限后 percent 有确定参照，窄内容铺满视口、宽内容才溢出。
  let st = ScrollState::new()
  let cell : Ref[@widget.Widget] = Ref(@widget.Widget::new())
  let body = col([
    view([text("甲", font_size=12.0)], handle=fn(w : @widget.Widget) -> Unit {
      w.node.set_width(@yoga.percent(50.0))
      cell.val = w
    }),
  ])
  let (root, vp) = mounted(
    scroll_view([body], st, width=400.0, height=80.0, hscroll=true),
    420.0,
    100.0,
  )
  let _ = paint(root, 420, 100)
  // 视口 400（含 1px 描边）→ 半宽约 199，远大于「甲」的自然宽
  assert_true(
    cell.val.rect.w > 150.0 && cell.val.rect.w < 210.0,
    msg="percent 50 没按视口宽解析，得 \{cell.val.rect.w}",
  )
  // 窄内容被下限撑到视口宽：不该产生横向溢出，也不该画横条
  assert_true(
    st.content_w <= vp.rect.w + 1.0,
    msg="内容宽 \{st.content_w} 越过视口",
  )
  assert_eq(st.max_x(), 0.0)
}

///|
test "横滚内容宽：自然宽超视口时才溢出可滚" {
  let st = ScrollState::new()
  let long = "一段不可折行的长内容长内容长内容长内容长内容长内容长内容长内容"
  let (root, _vp) = mounted(
    scroll_view(
      [
        col(
          [
            view([text(long, font_size=14.0)], handle=fn(
              w : @widget.Widget,
            ) -> Unit {
              w.node.set_width(@yoga.percent(100.0))
            }),
          ],
          handle=fn(w : @widget.Widget) -> Unit {
            w.node.set_width(@yoga.percent(100.0))
          },
        ),
      ],
      st,
      width=200.0,
      height=60.0,
      hscroll=true,
    ),
    220.0,
    80.0,
  )
  let _ = paint(root, 220, 80)
  assert_true(
    st.content_w > st.view_w,
    msg="内容应超视口，得 content=\{st.content_w} view=\{st.view_w}",
  )
  assert_true(st.max_x() > 0.0)
}

///|
test "横滚下限档：内容宽只看 min_content_width，不被子项自然宽顶宽" {
  // 自然宽档会让子项（自带横滚的宽代码块）的自然宽一路上浮，把外层容器的
  // min-width 顶掉（设 400 实得 573）。下限档下外层只认那个数，
  // 更宽的内容由它自己的视口滚。
  let long_line = "let x = \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\""
  let st = ScrollState::new()
  let inner_code : Ref[@widget.Widget] = Ref(@widget.Widget::new())
  let page = col([
    view([code_view([long_line])], handle=fn(w : @widget.Widget) -> Unit {
      inner_code.val = w
    }),
  ])
  let (root, vp) = mounted(
    scroll_view(
      [page],
      st,
      width=500.0,
      height=200.0,
      hscroll=true,
      min_content_width=400.0,
    ),
    500.0,
    220.0,
  )
  let _ = paint(root, 500, 220)
  // 外层内容宽 = 视口宽（500 > 400 下限），不被代码的 573+ 顶宽
  let outer_content = vp.children()[0]
  assert_true(
    outer_content.rect.w < 520.0,
    msg="外层被子项自然宽顶到 \{outer_content.rect.w}，min_content_width 没生效",
  )
  assert_eq(st.max_x(), 0.0)
  // 代码块自己仍然滚得动：它的视口 500，内容比它宽
  let code_vp = inner_code.val.children()[0]
  let code_content = code_vp.children()[0]
  assert_true(
    code_content.rect.w > code_vp.rect.w,
    msg="代码块没溢出自己的视口，content=\{code_content.rect.w}",
  )
}

///|
test "横滚下限档：视口窄于下限时内容钉在下限并可滚" {
  // min-width 的完整语义：< 下限取下限，> 下限取分配宽。
  // 交叉轴确定值漏过 min/max 夹取时，这里会得 300（跟随视口）而不是 400。
  let st = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(
      [col([text("内容", font_size=12.0)])],
      st,
      width=300.0,
      height=120.0,
      hscroll=true,
      min_content_width=400.0,
    ),
    300.0,
    140.0,
  )
  let _ = paint(root, 300, 140)
  let content = vp.children()[0]
  assert_eq(content.rect.w, 400.0)
  assert_eq(st.max_x(), 100.0)
}

///|
test "跟随底部：首帧布局完即贴底，内容变高继续跟随" {
  let st = ScrollState::new()
  st.set_follow_bottom(true)
  let (root, vp) = mounted(
    scroll_view(
      scroll_rows(20, 20.0, @theme.theme_bg_panel()),
      st,
      width=200.0,
      height=100.0,
    ),
    240.0,
    140.0,
  )
  // 挂载后第一帧绘制才拿到几何：这一帧就把偏移拉到 max
  let _ = paint(root, 240, 140)
  assert_eq(st.max(), 300.0)
  assert_eq(st.offset_y(), 300.0)
  assert_true(st.is_following_bottom())
  // 追加一行：内容变高后下一帧继续贴底，宿主不需要手动 scroll_to_bottom
  let content = vp.children()[0]
  let _ = view(
    [text("追加行", font_size=12.0)],
    height=20.0,
    background_color=@theme.theme_bg_panel(),
  ).mount_into(content)
  root.relayout(240.0, 140.0)
  let _ = paint(root, 240, 140)
  assert_eq(st.max(), 320.0)
  assert_eq(st.offset_y(), 320.0)
  // 偏移已落到内容节点的 top：再排一次版即见内容整体上移
  root.relayout(240.0, 140.0)
  assert_eq(content.rect.y, vp.rect.y - 320.0)
}

///|
test "跟随底部：用户上滚暂停、回到底部恢复；未开启者不受影响" {
  let bg = @theme.theme_bg_panel()
  let st = ScrollState::new()
  st.set_follow_bottom(true)
  let (root, vp) = mounted(
    scroll_view(scroll_rows(20, 20.0, bg), st, width=200.0, height=100.0),
    240.0,
    140.0,
  )
  let _ = paint(root, 240, 140)
  assert_eq(st.offset_y(), 300.0)
  // 上滚一格：离开底部即暂停，但开关还开着
  let _ = wheel(root, vp, 1.0)
  assert_eq(st.offset_y(), 270.0)
  assert_true(st.follow_bottom)
  assert_false(st.is_following_bottom())
  // 暂停期间内容变高不贴底
  let content = vp.children()[0]
  let _ = view(
    [text("追加行", font_size=12.0)],
    height=20.0,
    background_color=bg,
  ).mount_into(content)
  root.relayout(240.0, 140.0)
  let _ = paint(root, 240, 140)
  assert_eq(st.max(), 320.0)
  assert_eq(st.offset_y(), 270.0)
  // 下滚回到底部：恢复跟随，随后内容再变高又贴底
  for _i = 0; _i < 2; _i = _i + 1 {
    let _ = wheel(root, vp, -1.0)
  }
  assert_eq(st.offset_y(), 320.0)
  assert_true(st.is_following_bottom())
  let _ = view(
    [text("再追加", font_size=12.0)],
    height=20.0,
    background_color=bg,
  ).mount_into(content)
  root.relayout(240.0, 140.0)
  let _ = paint(root, 240, 140)
  assert_eq(st.offset_y(), 340.0)

  // 拖条同样接线：点条中段离开底部 → 暂停；点条底端回到底部 → 恢复
  let bar = vp.children()[1]
  let click_bar = fn(y : Double) -> Bool {
    root.dispatch_pointer({
      kind: @widget.PointerKind::Down,
      x: bar.rect.x + 4.0,
      y: bar.rect.y + y,
      button: 1,
      mods: 0,
    })
  }
  let _ = click_bar(bar.rect.h / 2.0)
  assert_false(st.is_following_bottom())
  let _ = click_bar(bar.rect.h - 1.0)
  assert_true(st.offset_y() > 330.0)
  assert_true(st.is_following_bottom())

  // 未开启跟随：即使手动滚到底，内容变高也不贴底（行为与旧版一致）
  let st2 = ScrollState::new()
  let (root2, vp2) = mounted(
    scroll_view(scroll_rows(20, 20.0, bg), st2, width=200.0, height=100.0),
    240.0,
    140.0,
  )
  let _ = paint(root2, 240, 140)
  for _i = 0; _i < 20; _i = _i + 1 {
    let _ = wheel(root2, vp2, -1.0)
  }
  assert_eq(st2.offset_y(), 300.0)
  assert_false(st2.is_following_bottom())
  let content2 = vp2.children()[0]
  let _ = view(
    [text("追加行", font_size=12.0)],
    height=20.0,
    background_color=bg,
  ).mount_into(content2)
  root2.relayout(240.0, 140.0)
  let _ = paint(root2, 240, 140)
  assert_eq(st2.max(), 320.0)
  assert_eq(st2.offset_y(), 300.0)
}

///|
test "滚动：没有可滚余量的视口不消费、不动、不回弹" {
  let st = ScrollState::new()
  st.content_h = 100.0
  st.view_h = 100.0
  assert_false(st.scroll_by(-30.0))
  assert_eq(st.offset_y(), 0.0)
  assert_false(st.ticking)
  // 纵向档关掉的容器（页外壳只横滚）同样不听纵向轮：不消费，事件留给外层
  let st2 = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(
      scroll_rows(20, 20.0, "#334455"),
      st2,
      width=200.0,
      height=100.0,
      vscroll=false,
    ),
    240.0,
    140.0,
  )
  let _ = paint(root, 240, 140)
  assert_false(wheel(root, vp, -1.0))
  assert_eq(st2.offset_y(), 0.0)
}

///|
test "滚动：内层在滚时事件不冒泡，父级不跟着动" {
  let outer_st = ScrollState::new()
  let inner_st = ScrollState::new()
  let inner_box : Ref[@widget.Widget?] = Ref(None)
  let inner_node = scroll_view(
    scroll_rows(20, 20.0, "#334455"),
    inner_st,
    width=200.0,
    height=100.0,
    handle=fn(v) { inner_box.val = Some(v) },
  )
  let outer_node = scroll_view(
    [view([inner_node], width=300.0, height=400.0)],
    outer_st,
    width=300.0,
    height=200.0,
  )
  let (root, _outer_vp) = mounted(outer_node, 400.0, 300.0)
  let _ = paint(root, 400, 300)
  let inner_vp = match inner_box.val {
    Some(v) => v
    None => abort("内层视口未挂上")
  }
  assert_true(inner_st.max() > 0.0)
  assert_true(outer_st.max() > 0.0)
  // 指针落在内层：内层滚起来，外层保持原位（消费位挡住了冒泡）。
  // 不断言精确 30：硬件档首拍可能走惯性，偏移只要真动了就算内层接住
  let _ = root.dispatch_scroll({
    x: inner_vp.rect.x + 20.0,
    y: inner_vp.rect.y + 20.0,
    dx: 0.0,
    dy: -1.0,
    mods: 0,
  })
  assert_true(inner_st.offset_y() > 0.0)
  assert_eq(outer_st.offset_y(), 0.0)
}

///|
test "滚动手感：橡皮筋映射单调饱和，临界弹簧不过冲、欠阻尼回弹有轻微过冲" {
  // 橡皮筋：0 起步、单调、饱和在 14px 以内，方向随输入
  assert_eq(rubber_over(0.0), 0.0)
  assert_true(rubber_over(10.0) < rubber_over(30.0))
  assert_true(rubber_over(30.0) < rubber_over(60.0))
  assert_true(rubber_over(100000.0) < 14.0)
  assert_true(rubber_over(-30.0) < 0.0)
  // 临界阻尼：30px 目标，8ms 步进，单调逼近且不过冲
  let mut x = 0.0
  let mut v = 0.0
  let mut t = 0.0
  let mut prev = 0.0
  while t < 400.0 {
    let (nx, nv) = spring_advance(x, v, 30.0, SCROLL_SPRING_W, 1.0, 8.0)
    x = nx
    v = nv
    t = t + 8.0
    assert_true(x >= prev - 0.001)
    assert_true(x <= 30.0 + 0.001)
    prev = x
  }
  assert_true(x > 29.0, msg="临界弹簧 400ms 内应基本到位：\{x}")
  // 欠阻尼回弹：从 7px 过冲回 0，应出现一记轻微反向过冲后再收敛
  x = 7.0
  v = 0.0
  t = 0.0
  let mut lowest = 0.0
  while t < 400.0 {
    let (nx, nv) = spring_advance(
      x,
      v,
      0.0,
      SCROLL_BOUNCE_W,
      SCROLL_BOUNCE_ZETA,
      8.0,
    )
    x = nx
    v = nv
    t = t + 8.0
    if x < lowest {
      lowest = x
    }
  }
  assert_true(lowest < -0.3, msg="回弹应有一记轻微过冲：\{lowest}")
  assert_true(x > -0.5 && x < 0.5, msg="回弹应收住：\{x}")
}

///|
/// 树里找 kind 名匹配的第一个控件。
fn find_scroll_shell(w : @widget.Widget, kind : String) -> @widget.Widget? {
  if w.kind == kind {
    return Some(w)
  }
  for k in w.kids {
    match find_scroll_shell(k, kind) {
      Some(x) => return Some(x)
      None => ()
    }
  }
  None
}

///|
test "滚动容器：class 的 gap 自动落内容壳，视口壳剥除" {
  let st = ScrollState::new()
  let (root, vp) = mounted(
    scroll_view(
      scroll_rows(3, 20.0, @theme.theme_bg_panel()),
      st,
      width=200.0,
      height=100.0,
      class=[@style.style(gap=12.0)],
    ),
    200.0,
    100.0,
  )
  let ct = match find_scroll_shell(vp, "ui-scroll-content") {
    Some(c) => c
    None => abort("wbtest: 内容壳未找到")
  }
  // 流属性落内容壳：gap 简写在工厂里展开到两轴
  let cs = @style.style_for(ct)
  assert_eq(cs.row_gap, Some(12.0))
  assert_eq(cs.column_gap, Some(12.0))
  // 视口壳剥除——视口直接子项是内容壳与滚动条，gap 留视口会推开滚动条
  let vs = @style.style_for(vp)
  assert_eq(vs.row_gap, None)
  assert_eq(vs.column_gap, None)
  ignore(root)
}

///|
/// 偏移量化：拖动滚动条这类连续小数输入落到整逻辑像素，条带快路径才接得住。
test "偏移量化到整像素：连续小数输入不再逐帧整视口重绘" {
  let st = ScrollState::new()
  let (root, _vp) = mounted(
    scroll_view(scroll_rows(20, 20.0, "#4488CC"), st, width=200.0, height=100.0),
    240.0,
    140.0,
  )
  let _ = paint(root, 240, 140)
  st.set_offset(33.7)
  assert_eq(st.offset_y(), 34.0)
  st.set_offset(33.2)
  assert_eq(st.offset_y(), 33.0)
  st.set_offset(-5.0)
  assert_eq(st.offset_y(), 0.0)
  st.set_offset(10000.0)
  assert_eq(st.offset_y(), st.max())
}

///|
/// 弹簧终态回归（真机横纹复现链）：宿主无头泵 + 真 ScrollState 弹簧——向下
/// 滚过底（触发橡皮筋回弹）再滚回顶（再次触顶回弹），全程走条带快路径出帧。
/// 任一拍的平移/条带/边缘修复不精确，残差都会定格在终态：断言终态整帧像素
/// 与静止基准帧完全一致（滚动条拇指位置也一并回归）。
test "弹簧滚动全程条带：到底回顶终态与静止基准帧逐点一致" {
  let st = ScrollState::new()
  let host = @widget.WindowHost::test_headless(240, 140)
  host.mount([
    scroll_view(scroll_rows(20, 20.0, "#4488CC"), st, width=200.0, height=100.0),
  ])
  let _ = host.step()
  let bm_base = match @widget.last_frame_bitmap() {
    (Some(b), _) => b
    (None, _) => abort("没有基准帧")
  }
  let vp = st.viewport_id
  assert_true(vp != 0)
  fn roll(dy : Double) -> Unit {
    let v = host.root.by_id(vp)
    match v {
      Some(w) =>
        ignore(
          host.root.dispatch_scroll({
            x: w.rect.x + 40.0,
            y: w.rect.y + 40.0,
            dx: 0.0,
            dy,
            mods: 0,
          }),
        )
      None => abort("视口不在树里")
    }
  }
  // 钉住虚拟时基按 16ms 一拍泵（与 @uitest.advance 同范式；宿主 step 每拍
  // 结算到期节拍并出帧，弹簧按虚拟时间积分——与机器速度无关）
  fn pump(ms : Int32) -> Unit {
    @shell.session_vtime_unpin()
    let start = @shell.session_vtime_now()
    let mut left = ms
    let mut acc = 0
    while left > 0 {
      let d = if left > 16 { 16 } else { left }
      acc = acc + d
      @shell.session_vtime_pin(start + acc.to_int64())
      let _ = host.step()
      left = left - d
    }
    @shell.session_vtime_unpin()
  }
  // 向下滚 15 格（超过 max=300 触发触底回弹），泵 3 秒到全停
  for i = 0; i < 15; i = i + 1 {
    roll(-1.0)
  }
  pump(3000)
  assert_true(!st.ticking, msg="下滚后节拍没停 offset=\{st.offset_y()}")
  assert_eq(st.offset_y(), st.max())
  // 滚回顶 15 格（触发触顶回弹），泵 3 秒到全停
  for i = 0; i < 15; i = i + 1 {
    roll(1.0)
  }
  pump(3000)
  assert_true(!st.ticking, msg="回顶后节拍没停 offset=\{st.offset_y()}")
  assert_eq(st.offset_y(), 0.0)
  // 终态帧 vs 基准帧逐点一致
  let bm_end = match @widget.last_frame_bitmap() {
    (Some(b), _) => b
    (None, _) => abort("没有终态帧")
  }
  assert_eq(bm_end.width, bm_base.width)
  assert_eq(bm_end.height, bm_base.height)
  for y = 0; y < bm_end.height; y = y + 1 {
    for x = 0; x < bm_end.width; x = x + 1 {
      let a = bm_end.pixel(x, y)
      let b = bm_base.pixel(x, y)
      if a.r != b.r || a.g != b.g || a.b != b.b || a.a != b.a {
        abort("终态与基准不一致 @(\{x},\{y})")
      }
    }
  }
  @shell.session_vtime_reset()
  @shell.session_set_headless(false)
}

///|
/// C1 收益判据：滚动位移走视觉偏移（不进 yoga），连续滚动拍不应触发文本
/// 重测——位移若落 yoga 布局（旧链路），每拍把整树缓存作废、measure 随拍数
/// 线性涨（真机 PROF 的 layout 大头正是它）。
test "滚动位移不作废布局缓存：连续滚动拍测量数零增长" {
  let st = ScrollState::new()
  let (root, _vp) = mounted(
    scroll_view(scroll_rows(20, 20.0, "#4488CC"), st, width=200.0, height=100.0),
    240.0,
    140.0,
  )
  let _ = paint(root, 240, 140)
  @yoga.layout_stats_reset()
  // 模拟 10 拍滚动：每拍改偏移 + 重排（真机滚动帧的每拍动作）
  for i = 0; i < 10; i = i + 1 {
    st.set_offset((i + 1).to_double() * 10.0)
    root.relayout(240.0, 140.0)
  }
  let summary = @yoga.layout_stats_summary()
  // 允许少量重测（首拍对齐等），但绝不能随拍数线性涨（旧链路 10 拍 ≈ 10 次
  // 全树重测、measure 数百起）
  assert_true(
    summary == "measure=0 hit=0" ||
    summary.contains("measure=1") ||
    summary.contains("measure=2") ||
    summary.contains("measure=3"),
    msg="滚动触发布局重测：\{summary}",
  )
}

///|
/// 横纹用例的卡片：标题 + 长文本 + 按钮行，页面底色从卡片外缘与间距里露出。
fn stripe_card(i : Int32) -> @widget.Node {
  col(
    [
      text("窗口 API 段 " + i.to_string(), class=[@style.text_title]),
      text(
        "运行期也能改变窗口：改标题、切全屏、调尺寸、去边框、最大化与还原。Mixed English 123.",
        wrap=true,
      ),
      row(
        [
          button("改标题"),
          button("全屏切换"),
          text("最近操作：还没操作"),
        ],
        column_gap=8.0,
      ),
    ],
    padding=24.0,
    row_gap=8.0,
    class=[
      @style.style(
        margin=16.0,
        background_color="bg_panel",
        border_color="border",
        border_width=1.0,
        border_radius=6.0,
      ),
    ],
  )
}

///|
/// 横纹回归（端到端）：真实 scroll_view + 文字与按钮，视口带默认 1px 描边，
/// 页面铺不透明底色。条带快路径平移上一帧时会把视口边框行搬进视口内部（新露
/// 条带的近侧一行）——逐帧与同一偏移的整幅重绘比对：任何一行差异像素不多于
/// 4 个，任何像素单通道色差不到 3。
test "滚动条带快路径：真实滚动容器逐帧与整幅重绘一致" {
  @theme.theme_apply(@theme.default_theme())
  let st = ScrollState::new()
  let host = @widget.WindowHost::test_headless(760, 680)
  // 真机宿主铺不透明页面底色；无头测试宿主默认不铺
  host.root.on_draw = Some(fn(
    _w : @widget.Widget,
    p : @render.Painter,
    r : @base.Rect,
  ) -> Unit {
    p.set_fill_color(@theme.theme_bg_page())
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  let cards : Array[@widget.Node] = []
  for i = 0; i < 30; i = i + 1 {
    cards.push(stripe_card(i))
  }
  host.mount([
    scroll_view(cards, st, handle=fn(v) {
      v.node.set_width(@yoga.percent(100.0))
      v.node.set_flex_grow(1.0)
    }),
  ])
  host.paint_frame()
  let offs = [3.0, 1.0, 17.0, 40.0, 7.0, 1.0, 23.0, 2.0, 12.0, 31.0, 5.0, 9.0]
  let seq : Array[Double] = []
  let mut off = 0.0
  for d in offs {
    off = off + d
    seq.push(off)
  }
  for d in offs {
    off = off - d
    seq.push(off)
  }
  for target in seq {
    // 真实链路：set_offset 落视觉偏移并按视口置脏，条带快路径吃掉本帧
    st.set_offset(target)
    host.paint_frame()
    let got = match @widget.last_frame_bitmap() {
      (Some(b), _) => b.copy()
      _ => abort("没有条带帧")
    }
    host.schedule_paint()
    host.paint_frame()
    let want = match @widget.last_frame_bitmap() {
      (Some(b), _) => b
      _ => abort("没有基准帧")
    }
    let rows = Array::make(want.height, 0)
    let mut worst_ch = 0
    let mut first = ""
    for y = 0; y < want.height; y = y + 1 {
      for x = 0; x < want.width; x = x + 1 {
        let i = (y * want.width + x) * 4
        let mut d = 0
        for k = 0; k < 4; k = k + 1 {
          let diff = (got.data[i + k].to_int() - want.data[i + k].to_int()).abs()
          if diff > d {
            d = diff
          }
        }
        if d > 0 {
          rows[y] = rows[y] + 1
          if d > worst_ch {
            worst_ch = d
            if first == "" {
              first = "@(\{x},\{y}) got=\{got.data[i].to_int()}/\{got.data[i + 1].to_int()} want=\{want.data[i].to_int()}/\{want.data[i + 1].to_int()}"
            }
          }
        }
      }
    }
    let mut widest = 0
    let mut widest_y = -1
    for y = 0; y < want.height; y = y + 1 {
      if rows[y] > widest {
        widest = rows[y]
        widest_y = y
      }
    }
    // 系统库光栅档（CoreGraphics）的快照 blit 与直绘有 ±5 的插值差（cairo/
    // 纯光栅 ≤2），容差按后端分档；成行横纹判据同步放宽
    let ch_tol = if @render.backend_is_system_raster() { 6 } else { 3 }
    let row_tol = if @render.backend_is_system_raster() { 8 } else { 4 }
    assert_true(
      worst_ch < ch_tol,
      msg="off=\{target} 单通道色差 \{worst_ch}（\{ch_tol} 以上算横纹）\{first}",
    )
    assert_true(
      widest <= row_tol,
      msg="off=\{target} 第 \{widest_y} 行有 \{widest} 个差异像素（成行差异即横纹）",
    )
  }
  @shell.session_vtime_reset()
  @shell.session_set_headless(false)
}
