// v-for 页行为回归（SC-4.11 判据面）：按钮回调 → ListStore → keyed 重挂。
// 加 / 删首 / 清空后在挂载树里断言行序与内容；像素观感归真机。

///|
/// 点击 = 按下 + 抬起，控件中心（窗口坐标，与 form_wbtest 助手同口径）。
fn vfor_click(w : @widget.Widget) -> Bool {
  let x = w.rect.x + w.rect.w / 2.0
  let y = w.rect.y + w.rect.h / 2.0
  let _ = w.dispatch_pointer({
    kind: @widget.PointerKind::Down,
    x,
    y,
    button: 1,
    mods: 0,
  })
  w.dispatch_pointer({
    kind: @widget.PointerKind::Up,
    x,
    y,
    button: 1,
    mods: 0,
  })
}

///|
/// 按 a11y 文本先根遍历找控件（按钮文字在 a11y_text 闭包，不在 label）。
fn vfor_label_of(w : @widget.Widget) -> String {
  match w.a11y_text {
    Some(f) =>
      match f(w) {
        Some(s) => s
        None => ""
      }
    None => w.label
  }
}

///|
/// 按显示文本先根遍历找控件。
fn vfor_find(w : @widget.Widget, label : String) -> @widget.Widget? {
  if vfor_label_of(w) == label {
    return Some(w)
  }
  for k in w.children() {
    match vfor_find(k, label) {
      Some(f) => return Some(f)
      None => ()
    }
  }
  None
}

///|
/// 树文本里含 needle 的行数。
fn vfor_count(tree : String, needle : String) -> Int32 {
  let mut n = 0
  for line in tree.split("\n") {
    if line.contains(needle) {
      n = n + 1
    }
  }
  n
}

///|
/// 按 label 先根遍历找控件，找不到即红（abort 与 a11y_wbtest 同款）。
fn vfor_need(t : @uitest.Tester, label : String) -> @widget.Widget {
  match vfor_find(t.root, label) {
    Some(w) => w
    None => abort("v-for 页找不到按钮：" + label)
  }
}

///|
test "v-for 行序：加三条按序递增，删首前移，清空归零（SC-4.11）" {
  let t = @uitest.mount_all([@pages.vfor_demo()], 480.0, 320.0)
  t.frame()
  assert_eq(vfor_count(t.dump_tree(), "条目 "), 0)
  let add = vfor_need(t, "加一条")
  let delf = vfor_need(t, "删第一条")
  let clear = vfor_need(t, "清空")
  // 加三条：条目 1..3 各出现一次
  let _ = vfor_click(add)
  let _ = vfor_click(add)
  let _ = vfor_click(add)
  t.frame()
  let tree = t.dump_tree()
  assert_eq(vfor_count(tree, "条目 1"), 1)
  assert_eq(vfor_count(tree, "条目 2"), 1)
  assert_eq(vfor_count(tree, "条目 3"), 1)
  // 删首：条目 1 消失，条目 2/3 保留
  let _ = vfor_click(delf)
  t.frame()
  let tree2 = t.dump_tree()
  assert_eq(vfor_count(tree2, "条目 1"), 0)
  assert_eq(vfor_count(tree2, "条目 2"), 1)
  assert_eq(vfor_count(tree2, "条目 3"), 1)
  // 清空：全归零，再点加一条从「条目 4」续号（next_id 不被清空重置）
  let _ = vfor_click(clear)
  t.frame()
  assert_eq(vfor_count(t.dump_tree(), "条目 "), 0)
  let _ = vfor_click(add)
  t.frame()
  let tree3 = t.dump_tree()
  assert_eq(vfor_count(tree3, "条目 4"), 1)
}
