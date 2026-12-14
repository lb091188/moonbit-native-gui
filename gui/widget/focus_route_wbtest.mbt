// 「声明即可聚焦」的无头回归：焦点栈由控件树喂（`Widget::focus_ids` →
// `FocusStack::sync`），调用方不必把焦点号逐个 `register`。
// 这条缺口在真机上的症状是「点进框里、光标也画出来了，打字却毫无反应」——
// 点击走指针链路（与焦点无关），键却只投给焦点栈里的那只控件。
// 假窗照 `host_wbtest.mbt`：句柄取越界值，桩里所有 wm_* 对越界句柄早退。

///|
fn fake_win_app() -> WindowHost {
  let root = Widget::new()
  {
    session: @shell.fake_session(900, @shell.host_new_wid(), false, 10, 10),
    root,
    focus: FocusStack::new(),
    host: make_overlay_host(root),
    closed: false,
    canvas: None,
    key_fallthrough: [],
    dirty_rect: None,
    dirty_full: false,
    scroll_pending: None,
    scroll_touch: false,
    system_keys: true,
    hidden_cbs: [],
    shown_cbs: [],
    close_cbs: [],
    page_fill: true,
    remember_id: "",
    painted_once: false,
    first_retry_left: 0,
    frame_untracked: false,
  }
}

///|
/// root 里竖排两只输入框（焦点号 7、9），各 200x30。
fn two_fields(a : WindowHost) -> (Widget, Widget) {
  let one = Widget::new()
  let two = Widget::new()
  one.focus_id = 7
  two.focus_id = 9
  one.set_size(200.0, 30.0)
  two.set_size(200.0, 30.0)
  a.root.set_column()
  a.root.append_child(one)
  a.root.append_child(two)
  a.root.relayout(200.0, 200.0)
  (one, two)
}

///|
fn down_at(a : WindowHost, x : Int32, y : Int32) -> Unit {
  a.route({
    code: 2,
    keysym: 0,
    mods: 0,
    x,
    y,
    button: 1,
    axis: 0,
    dx_f: 0.0,
    dy_f: 0.0,
  })
}

///|
fn key_down(a : WindowHost, keysym : Int32) -> Unit {
  a.route({
    code: 0,
    keysym,
    mods: 0,
    x: 0,
    y: 0,
    button: 0,
    axis: 0,
    dx_f: 0.0,
    dy_f: 0.0,
  })
}

///|
test "focus_ids 按树序收集，跳过隐藏子树并去重" {
  let root = Widget::new()
  let a = Widget::new()
  let b = Widget::new()
  let inner = Widget::new()
  a.focus_id = 3
  b.focus_id = 1
  inner.focus_id = 3 // 与 a 同号：只留第一次出现
  let hidden = Widget::new()
  hidden.focus_id = 8
  hidden.set_visible(false)
  let zero = Widget::new() // 没声明焦点号
  root.append_child(a)
  root.append_child(b)
  root.append_child(hidden)
  root.append_child(zero)
  a.append_child(inner)
  assert_eq(root.focus_ids(), [3, 1])
  // 藏起来的整块不算可 Tab（隐藏页里的输入框不该挡在 Tab 次序里）
  hidden.set_visible(true)
  assert_eq(root.focus_ids(), [3, 1, 8])
}

///|
/// sync 只做「对齐」两件事：列表换成树给的、当前焦点按号保住。
/// 尤其不许在本来没焦点时抢一个（`drop_current` 把键让给网页子件之后，
/// 下一次对齐又抢回来就是把焦点还给自绘控件——那是用户没要的行为）。
test "sync 对齐列表、保住当前焦点，绝不无中生有" {
  let f = FocusStack::new()
  f.sync([7, 9])
  assert_eq(f.count(), 2)
  assert_eq(f.current(), None) // 本来没焦点：不许抢一个
  assert_eq(f.focus(42), false) // 掉出树的号依旧不可聚焦
  assert_eq(f.focus(9), true)
  assert_eq(f.current(), Some(9))
  f.sync([9, 7]) // 次序换了但号还在：焦点跟着号走
  assert_eq(f.current(), Some(9))
  f.sync([7]) // 9 掉出树：焦点随之清空
  assert_eq(f.current(), None)
  f.drop_current()
  f.sync([7, 11]) // 让位给网页子件期间不抢回来
  assert_eq(f.current(), None)
  assert_eq(f.count(), 2)
  // register 的「首项默认聚焦」口径不受 sync 影响
  let g = FocusStack::new()
  assert_eq(g.register(3), true)
  assert_eq(g.current(), Some(3))
  g.sync([3, 4])
  assert_eq(g.current(), Some(3))
}

///|
/// 端到端：点进输入框即拿到键盘焦点，键投给它，Tab 走到下一只。
/// 全程没有任何 `focus.register`——这正是缺口所在。
test "按下未注册的焦点号也能接管键盘，Tab 按树序环绕" {
  host_reset()
  let a = fake_win_app()
  let log : Array[String] = []
  let (one, two) = two_fields(a)
  one.on_key = Some(fn(ev : KeyEvent) -> Bool {
    log.push("one:\{ev.keysym}")
    true
  })
  two.on_key = Some(fn(ev : KeyEvent) -> Bool {
    log.push("two:\{ev.keysym}")
    true
  })
  assert_eq(a.focus.count(), 0)
  down_at(a, 100, 15)
  assert_eq(a.focus.current(), Some(7))
  assert_eq(one.focused, false) // 焦点标志由 paint_frame 同步，这里手动对一次
  a.root.set_focused_by_focus(7)
  assert_eq((one.focused, two.focused), (true, false))
  key_down(a, 97)
  assert_eq(log, ["one:97"])
  // Tab 到第二只
  a.move_focus(false)
  assert_eq(a.focus.current(), Some(9))
  key_down(a, 98)
  assert_eq(log, ["one:97", "two:98"])
  // 第二只被藏起来后，Tab 只在剩下那只上绕
  two.set_visible(false)
  a.move_focus(false)
  assert_eq(a.focus.current(), Some(7))
  host_reset()
}

///|
/// 点击不带焦点号的空白处不许改动当前焦点（与 Web 同：点空白不丢表单焦点）。
test "点空白与点到非焦点区不抢焦点、不改栈" {
  host_reset()
  let a = fake_win_app()
  let (_, two) = two_fields(a)
  down_at(a, 100, 150) // 两行之下的空白
  assert_eq(a.focus.current(), None)
  assert_eq(a.focus.count(), 2)
  down_at(a, 100, 45)
  assert_eq(a.focus.current(), Some(9))
  assert_eq(two.focused, false)
  host_reset()
}

///|
test "keep_focus_at：命中链上任一档声明不让位即真，都不声明即假" {
  let a = fake_win_app()
  let outer = Widget::new()
  let inner = Widget::new()
  outer.set_size(100.0, 40.0)
  inner.set_size(40.0, 40.0)
  a.root.append_child(outer)
  outer.append_child(inner)
  a.root.relayout(200.0, 200.0)
  assert_eq(a.root.keep_focus_at(20.0, 5.0), false)
  inner.keep_focus_on_click = true
  assert_eq(a.root.keep_focus_at(20.0, 20.0), true)
  assert_eq(a.root.keep_focus_at(60.0, 20.0), false)
}

///|
/// 控件自己请焦点（步进器点 +/- 要把焦点落到中间格那类）：走宿主的
/// `focus_by_id`——在册号接管焦点并同步标志，不在册静默不做；本测试环境没有
/// 挂上的宿主会话，控件侧 `request_host_focus` 该静默给 false。
test "focus_by_id / request_host_focus：在册号接管，不在册与无宿主静默" {
  host_reset()
  let a = fake_win_app()
  let (one, two) = two_fields(a)
  a.mount([])
  down_at(a, 100, 15) // 先进第一只
  assert_eq(a.focus.current(), Some(7))
  assert_true(a.focus_by_id(7)) // 已是焦点：幂等给 true
  assert_true(a.focus_by_id(9)) // 交给第二只
  assert_eq(a.focus.current(), Some(9))
  a.root.set_focused_by_focus(9)
  assert_eq((one.focused, two.focused), (false, true))
  // 不在册的号：不改焦点、给 false
  assert_false(a.focus_by_id(555))
  assert_eq(a.focus.current(), Some(9))
  assert_false(two.request_host_focus())
  assert_eq(a.focus.current(), Some(9))
  host_reset()
}

///|
test "wants_tab：焦点控件声明后宿主放行无修饰 Tab，其余照吃" {
  let root = Widget::new()
  let editor = Widget::new()
  editor.focus_id = 7
  editor.wants_tab = true
  root.append_child(editor)
  let plain = Widget::new()
  plain.focus_id = 8
  root.append_child(plain)
  // 焦点在编辑器：无修饰 Tab 放行（返回 false = 宿主不消费）
  assert_false(tab_consumed_by_host(root, Some(7)))
  // 焦点在普通输入框：Tab 归宿主焦点栈
  assert_true(tab_consumed_by_host(root, Some(8)))
  // 无焦点 / 焦点号不在树上：照吃
  assert_true(tab_consumed_by_host(root, None))
  assert_true(tab_consumed_by_host(root, Some(99)))
}
