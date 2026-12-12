// rich_text 可选富文本控件的无头用例：混排文本命中落字符边界、拖选区间
// 就是原文子串、复制串与所见一致。

///|
fn rich_mount(
  node : @widget.Node,
  w : Double,
  h : Double,
) -> (@widget.Widget, @widget.Widget) {
  let root = @widget.Widget::new()
  root.set_size(w, h)
  root.set_column()
  root.node.set_align_items(@yoga.AlignItems::FlexStart)
  let kid = node.mount_into(root)
  root.relayout(w, h)
  (root, kid)
}

///|
test "rich_text：混排命中落字符边界、拖选区间即原文子串" {
  if !ui_text_guard() {
    return
  }
  let src = "富文本ABC混排 selectable"
  let at = @text.AttributedText::new(src, wrap=false)
  at.set_font(@text.Font::new("", 14.0))
  let node = rich_text(at, selectable=true)
  let (root, _w) = rich_mount(node, 400.0, 60.0)
  // 找到挂载后的控件（node.mount_into 返回根，控件在其子树里）
  let target : Ref[@widget.Widget?] = Ref(None)
  fn find(t : @widget.Widget) -> Unit {
    if target.val is None && sel_states.val.get(t.id) is Some(_) {
      target.val = Some(t)
    }
    for k in t.kids {
      find(k)
    }
  }

  find(root)
  let ctl = target.val.unwrap()
  let state = match sel_states.val.get(ctl.id) {
    Some(s) => s
    None => abort("选中态没装起来")
  }
  assert_eq(state.ed.get_text(), src)
  let y = ctl.rect.y + ctl.rect.h / 2.0
  // 字符边界往返：每个字符前缘 x 命中回该边界（字节位只在字符边界有意义）
  let mut cb = 0
  for ch in src {
    let x = at.caret_x(cb, ctl.rect.w, ctl.rect.h)
    assert_true(x is Some(_), msg="caret_x 缺值（b=\{cb}）")
    let back = at.hit(x.unwrap() + 0.5, y, ctl.rect.w, ctl.rect.h)
    assert_eq(
      back,
      Some(cb),
      msg="字符边界 \{cb} 命中没回该边界（回 \{match back { Some(v) => v; None => -1 }}）",
    )
    cb += @utf8.encode(ch.to_string()).length()
  }
  // 拖选：从「富」拖到「ABC」之后——按字符边界坐标驱动指针链
  let b0 = 0
  let b1 = @utf8.encode("富文本ABC").length()
  let x0 = at.caret_x(b0, ctl.rect.w, ctl.rect.h).unwrap()
  let x1 = at.caret_x(b1, ctl.rect.w, ctl.rect.h).unwrap()
  let _ = root.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x: ctl.rect.x + x0 + 0.5,
    y,
    button: 1,
    mods: 0,
  })
  let _ = root.dispatch_pointer({
    kind: @widget.PointerKind::Move,
    x: ctl.rect.x + x1 + 0.5,
    y,
    button: 0,
    mods: 0,
  })
  let _ = root.dispatch_pointer({
    kind: @widget.PointerKind::Up,
    x: ctl.rect.x + x1 + 0.5,
    y,
    button: 1,
    mods: 0,
  })
  match state.ed.selection() {
    Some((a, b)) => {
      assert_eq(a, b0, msg="拖选起点不在「富」字前缘")
      assert_eq(b, b1, msg="拖选终点不在 C 之后")
      assert_eq(state.ed.get_text_in_range(a, b), "富文本ABC")
    }
    None => abort("拖选没成选区")
  }
  // 非可选档：不装指针、不进登记
  let at2 = @text.AttributedText::new("纯展示", wrap=false)
  at2.set_font(@text.Font::new("", 14.0))
  let (root2, _w2) = rich_mount(rich_text(at2), 400.0, 60.0)
  let none_found = Ref(true)
  fn find2(t : @widget.Widget) -> Unit {
    if sel_states.val.get(t.id) is Some(_) {
      none_found.val = false
    }
    for k in t.kids {
      find2(k)
    }
  }

  find2(root2)
  assert_true(none_found.val, msg="非可选档不该进选中登记")
}

///|
/// 多行全选的高亮覆盖：每行都应铺满该行的选中区间。单行用例盖不到折行
/// 与换行两类断行，真机「多行标记不对」正是从这里漏出去的。
test "rich_text 多行全选：高亮的行盒覆盖与文字行对齐" {
  if !ui_text_guard() {
    return
  }
  let src = "第一行文字足够长会在窄盒里折成两行\n第二段文字"
  let at = @text.AttributedText::new(src, wrap=true)
  at.set_font(@text.Font::new("", 14.0))
  let node = rich_text(at, selectable=true)
  let (root, _w) = rich_mount(node, 180.0, 240.0)
  let target : Ref[@widget.Widget?] = Ref(None)
  fn find(t : @widget.Widget) -> Unit {
    if target.val is None && sel_states.val.get(t.id) is Some(_) {
      target.val = Some(t)
    }
    for k in t.kids {
      find(k)
    }
  }

  find(root)
  let ctl = target.val.unwrap()
  let state = match sel_states.val.get(ctl.id) {
    Some(s) => s
    None => abort("选中态没装起来")
  }
  let boxes = at.line_boxes(ctl.rect.w, ctl.rect.h)
  assert_true(boxes.length() >= 2, msg="窄盒没折出多行（行盒 \{boxes.length()} 行）")
  state.ed.select_all()
  let bm = @render.Bitmap::new(180, 240)
  let p = @render.Painter::new(bm)
  root.paint(p)
  p.end()
  // 对称性：每行行首字节的 caret_x 必须落在该行左缘（不能因为行尾归行
  // 而把下一行行首也算到上一行右缘）
  for i, lb in boxes {
    let x = match at.caret_x(lb.byte_start, ctl.rect.w, ctl.rect.h) {
      Some(v) => v
      None => abort("caret_x 缺值（行 \{i} 首）")
    }
    assert_true(
      (x - lb.x).abs() < 2.0,
      msg="第 \{i} 行行首 caret_x=\{x} 不在行左缘 lb.x=\{lb.x}",
    )
  }
  let hl = match @render.Color::parse(@theme.theme_primary_light()) {
    Some(c) => c
    None => abort("高亮色解析失败")
  }
  // 每行扫描行盒中线：区间内至少要有高亮色像素（字形只在离散点遮挡）
  for i, lb in boxes {
    let lo = lb.byte_start
    let hi = lb.byte_end
    let x0 = match at.caret_x(lo, ctl.rect.w, ctl.rect.h) {
      Some(v) => v
      None => abort("caret_x 缺值（行 \{i}）")
    }
    let x1 = match at.caret_x(hi, ctl.rect.w, ctl.rect.h) {
      Some(v) => v
      None => abort("caret_x 缺值（行 \{i} 尾）")
    }
    let py = (ctl.rect.y + lb.y + lb.h / 2.0).to_int()
    let mut hits = 0
    let mut px = (ctl.rect.x + x0 + 1.0).to_int()
    let px_end = (ctl.rect.x + x1 - 1.0).to_int()
    while px < px_end {
      let (r, g, b, a) = color_of(bm, px, py)
      if a > 200 && (r - hl.r).abs() < 12 && (g - hl.g).abs() < 12 &&
        (b - hl.b).abs() < 12 {
        hits = hits + 1
      }
      px = px + 2
    }
    assert_true(
      hits > 0,
      msg="第 \{i} 行没有高亮像素（x0=\{x0} x1=\{x1} y=\{lb.y} h=\{lb.h} 采样 \{(px_end - (ctl.rect.x + x0 + 1.0).to_int()) / 2} 点）",
    )
  }
}
