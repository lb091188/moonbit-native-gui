// 中央动画登记表摘表回归:局部重绘轮的裁剪是脏区不是全窗,视口内但不在
// 脏区的动画控件这一帧没被画到,摘表判定只看「本帧画到了吗」会把在播的项
// 误摘,摘后不再置脏、永不重画、永不喂表——死锁停止(真机:GIF 页悬停侧栏
// GIF 停且不自恢复、图表页滚动后涟漪停)。修法是摘表前几何复核
// (`Widget::still_on_screen`):自最近帧根往下找本控件,复核通过说明只是
// 脏区没罩到,留在表里照常推进;真离屏/被祖先藏/离树复核不过,照摘,
// 表空即停的空闲零唤醒收益保留。

///|
/// 绝对定位的纯色块:给定窗口坐标与尺寸,自绘纯色。
fn clock_box(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  color : String,
) -> @widget.Widget {
  let b = @widget.Widget::new()
  b.node.set_position(@yoga.Absolute)
  b.node.set_left(@yoga.fixed(x))
  b.node.set_top(@yoga.fixed(y))
  b.node.set_width(@yoga.fixed(w))
  b.node.set_height(@yoga.fixed(h))
  b.on_draw = Some(fn(
    _self : @widget.Widget,
    p : @render.Painter,
    r : @base.Rect,
  ) -> Unit {
    p.set_fill_color(color)
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  b
}

///|
test "动画登记表摘表:局部重绘轮不误摘视口内动画,真隐藏/离树复核不过才摘" {
  let host = @widget.WindowHost::test_headless(240, 180)
  @shell.session_vtime_reset()
  let root = host.root
  root.set_column()
  // 左侧栏(悬停高亮重绘的涉事块) + 右侧动画块,两块都在视口内
  let sidebar = clock_box(0.0, 0.0, 40.0, 180.0, "#336699")
  let anim = clock_box(60.0, 50.0, 80.0, 80.0, "#CC4488")
  root.append_child(sidebar)
  root.append_child(anim)
  // 动画块仿 GIF/轮播的现行口径:on_draw 喂表即登记,tick 推进并按控件
  // id 局部置脏(下一帧的脏区就含自己)
  let ticks : Ref[Int32] = Ref(0)
  anim.on_draw = Some(fn(
    self : @widget.Widget,
    p : @render.Painter,
    r : @base.Rect,
  ) -> Unit {
    anim_clock_feed(
      self,
      fn() -> Unit {
        ticks.val = ticks.val + 1
        @widget.invalidate_id(self.id)
      },
      interval_ms=50,
    )
    p.set_fill_color("#CC4488")
    p.fill_rect(0.0, 0.0, r.w, r.h)
  })
  // ① 首帧整窗:画到即登记(feed 的顺手清账会把前序用例残留的登记项一并
  // 摘净,本用例的计数断言从单表起步);推一拍推进一次
  host.schedule_paint()
  let _ = host.step()
  assert_eq(anim_clock_count(), 1)
  @shell.session_vtime_advance(60)
  let _ = host.step()
  assert_eq(ticks.val, 1)

  // ② 悬停案:本帧脏区只罩侧栏,动画控件整块被视口剔除、没被画到——
  // 控件明明显示在视口内,is_painted 却是旧值,凭旧值摘表就是误摘死锁
  host.dirty_full = false
  host.dirty_rect = Some({ x: 0.0, y: 0.0, w: 40.0, h: 180.0, })
  host.session.dirty = true
  let _ = host.step()
  assert_true(
    !anim.is_painted(),
    msg="脏区不含动画块,本帧应没画到",
  )
  // 推一拍:几何复核通过(仍在视口内且祖先可见)→ 不摘、照常推进
  @shell.session_vtime_advance(60)
  let _ = host.step()
  assert_eq(ticks.val, 2, msg="局部重绘轮后动画被误摘,推进断了")
  assert_eq(anim_clock_count(), 1)
  // 再推一拍:持续运转,不是一次性续命
  @shell.session_vtime_advance(60)
  let _ = host.step()
  assert_eq(ticks.val, 3)
  assert_eq(anim_clock_count(), 1)

  // ③ 真隐藏:复核不过(整块 visible=false)→ 摘表;表空即停,推拍不再推进
  anim.set_visible(false)
  host.schedule_paint()
  let _ = host.step()
  @shell.session_vtime_advance(60)
  let _ = host.step()
  assert_eq(anim_clock_count(), 0, msg="真隐藏后应摘表")
  assert_eq(ticks.val, 3, msg="摘表后推进应停")
  @shell.session_vtime_advance(60)
  let _ = host.step()
  assert_eq(ticks.val, 3)

  // ④ 复活再离树:复活帧重新喂表后整块摘下,几何复核找不到 → 摘表停拍
  anim.set_visible(true)
  host.schedule_paint()
  let _ = host.step()
  assert_eq(anim_clock_count(), 1, msg="复活帧应重新喂表")
  let _ = root.remove_child(anim)
  host.schedule_paint()
  let _ = host.step()
  @shell.session_vtime_advance(60)
  let _ = host.step()
  assert_eq(anim_clock_count(), 0, msg="离树后应摘表")
  assert_eq(ticks.val, 3)
  @shell.session_vtime_advance(60)
  let _ = host.step()
  assert_eq(ticks.val, 3)

  // 时基与钩子还原(进程级状态不外带)
  anim_clock_drop(anim.id)
  @shell.session_vtime_reset()
  @shell.session_set_headless(false)
  @shell.set_timer_hooks(fn(_ms, _f) { 0 }, fn(_id) { () })
}
