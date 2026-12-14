// web 缺省布局行为回归：窗根竖排 + 交叉轴缺省拉满、行/列容器子项缺省撑满
// 交叉向、要居中显式传 Center——对应 roadmap「web 缺省布局行为」，用例
// TP-1.2 / SC-6.5 的几何面（观感面归真机）。全用定尺寸 view，零文本测量
// 依赖，无头档稳定。

///|
/// 仿窗根：竖排、不设交叉轴对齐——与真窗根同口径（app.mbt 只设方向，
/// 交叉轴吃 yoga 缺省 Stretch）。
fn mount_window_like(
  children : Array[@widget.Node],
  w : Double,
  h : Double,
) -> @widget.Widget {
  let root = @widget.Widget::new()
  root.set_size(w, h)
  root.node.set_flex_direction(@yoga.Column)
  @widget.mount_children(root, children)
  root.relayout(w, h)
  root
}

///|
test "窗根竖排：顶层子件缺省撑满窗宽、高度按内容，grow=1 占满剩余高" {
  let root = mount_window_like(
    [
      view([], height=40.0, background_color="#333333"),
      view([], height=50.0, grow=1.0, background_color="#444444"),
    ],
    400.0,
    300.0,
  )
  let fixed = root.children()[0]
  let grown = root.children()[1]
  // 交叉轴（宽）缺省拉满窗宽；主轴（高）按内容
  assert_eq(fixed.rect.w, 400.0)
  assert_eq(fixed.rect.h, 40.0)
  // grow=1.0 占满剩余高度
  assert_eq(grown.rect.w, 400.0)
  assert_eq(grown.rect.h, 260.0)
}

///|
test "定宽顶层子件不被窗根拉伸：width 定死优先于交叉轴 Stretch" {
  let root = mount_window_like(
    [view([], width=150.0, height=30.0, background_color="#333333")],
    400.0,
    300.0,
  )
  let kid = root.children()[0]
  assert_eq(kid.rect.w, 150.0)
  assert_eq(kid.rect.h, 30.0)
}

///|
test "行容器：交叉向 auto 的子项缺省撑满行高，要居中显式传 Center" {
  // 行定高 80，子项只声明宽（高 auto）：缺省 Stretch 拉到整行
  let host = mount_window_like(
    [row([view([], width=60.0, background_color="#333333")], height=80.0)],
    200.0,
    100.0,
  )
  let kid = host.children()[0].children()[0]
  assert_eq(kid.rect.w, 60.0)
  assert_eq(kid.rect.h, 80.0)
  // 交叉向定死的子项不被拉伸：height 定死优先于 Stretch
  let host_fix = mount_window_like(
    [
      row(
        [view([], width=60.0, height=20.0, background_color="#333333")],
        height=80.0,
      ),
    ],
    200.0,
    100.0,
  )
  let kid_fix = host_fix.children()[0].children()[0]
  assert_eq(kid_fix.rect.h, 20.0)
  // 显式 Center：auto 高的子项保持按内容
  let host2 = mount_window_like(
    [
      row(
        [view([], width=60.0, background_color="#333333")],
        height=80.0,
        align_items=@yoga.AlignItems::Center,
      ),
    ],
    200.0,
    100.0,
  )
  let kid2 = host2.children()[0].children()[0]
  assert_eq(kid2.rect.w, 60.0)
  assert_true(kid2.rect.h < 80.0)
}

///|
test "列容器：交叉向 auto 的子项缺省撑满列宽" {
  // 列定宽 150，子项只声明高（宽 auto）：缺省 Stretch 拉到整列
  let host = mount_window_like(
    [col([view([], height=20.0, background_color="#333333")], width=150.0)],
    200.0,
    100.0,
  )
  let kid = host.children()[0].children()[0]
  assert_eq(kid.rect.w, 150.0)
  assert_eq(kid.rect.h, 20.0)
  // 交叉向定死的子项不被拉伸：width 定死优先于 Stretch
  let host_fix = mount_window_like(
    [
      col(
        [view([], width=60.0, height=20.0, background_color="#333333")],
        width=150.0,
      ),
    ],
    200.0,
    100.0,
  )
  let kid_fix = host_fix.children()[0].children()[0]
  assert_eq(kid_fix.rect.w, 60.0)
}
