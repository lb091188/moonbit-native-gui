// 表单控件首批：复选 / 单选组 / 开关 / 滑块 / 进度 / 步进器。
//
// 值一律走 `@base.Store[T]`：组件不持有状态，状态归调用方。
// 组件订阅 Store 只为**请求重绘**——颜色与位置都在 `on_draw` 里现取，订阅退订
// 随本代回收袋，重挂不留死订阅。
//
// 交互统一口径：`Down` 消费（真实事件流里即进入捕获期），`Up` 且松开仍落在
// 自己范围内才算一次操作；需要拖动的（滑块）自己记拖动状态，靠按身份投递的
// 捕获通道拿到出界的移动量。禁用态是 `Enabled` 单元而非布尔（见 state.mbt）。

///|
/// 订阅一个 Store，只为请求重绘；值变按控件矩形局部置脏。挂在组件根上——
/// `node_of_new` 的 finish 首行或组装层 `handle` 链里调——整组子树矩形一次
/// 标齐（「改一个点只画图表矩形」的粒度）。退订随本代回收袋；无宿主
/// （无头测试）时 `invalidate_id` 是空操作。
pub fn[T] follow_store_at(w : @widget.Widget, s : @base.Store[T]) -> Unit {
  let sig = s.signal()
  let sid = sig.subscribe(fn(_v : T) -> Unit { @widget.invalidate_id(w.id) })
  @base.sub_bag_register(fn() { sig.remove(sid) })
}

///|
/// 一行开关型控件的点击：按下消费，抬起且落在自己范围内才写回值。
fn attach_toggle(
  w : @widget.Widget,
  toggle : () -> Unit,
  off : Enabled,
) -> Unit {
  w.on_pointer = Some(fn(
    self : @widget.Widget,
    ev : @widget.PointerEvent,
  ) -> Bool {
    match ev.kind {
      @widget.PointerKind::Down => !off.off
      @widget.PointerKind::Up => {
        let inside_x = ev.x >= 0.0 && ev.x <= self.rect.w
        let inside_y = ev.y >= 0.0 && ev.y <= self.rect.h
        if !off.off && inside_x && inside_y {
          toggle()
        }
        false
      }
      @widget.PointerKind::Move => !off.off
      @widget.PointerKind::Leave => false
    }
  })
}

///|
/// 复选框 + 文本标签（点标签同样生效，整行是点击区）。
/// 键盘口径：空格/回车切换；未给 `focus_id` 时自动领号进 Tab 链，聚焦时框线转主题色。
pub fn checkbox(
  /// 在勾选框右侧显示这段文本。
  content : String,
  /// 双向绑定勾选状态（布尔 Store）。
  state : @base.Store[Bool],
  /// 置灰且不响应交互。
  disabled~ : Bool = false,
  /// 按谓词/能力细粒度控制启用，与 `disabled` 二选一。
  enabled~ : Enabled? = None,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 设字号（逻辑像素）。
  font_size~ : Double = 13.0,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  @widget.node_of_new(fn(row : @widget.Widget) -> @widget.Widget {
    follow_store_at(row, state)
    let off = enabled_cell(enabled, disabled)
    // 表单槽（web 端）：勾选态走原生 checkbox，checked 语义经 FormSpec
    // 读写（"true"/"false" 串），change 事件回 Store——与 native 的
    // attach_toggle 同一条 Store 通道
    row.form = Some({
      kind: "checkbox",
      placeholder: "",
      read_only: off.off,
      options: [],
      min: "",
      max: "",
      step: "",
      width: "",
      height: "",
      value_get: fn() -> String { if state.get() { "true" } else { "false" } },
      value_set: fn(v : String) -> Unit {
        let on = v == "true"
        if state.get() != on && !off.off {
          state.set(on)
        }
      },
    })
    row.focus_id = auto_focus_id(focus_id)
    row.kind = "ui-checkbox"
    // 语义面：读屏要的是「角色 + 勾选态 + 这段文字」，状态回调现读 Store
    row.role = "checkbox"
    row.enabled = !off.off
    row.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
      Some((if state.get() { "checked" } else { "unchecked" }, ""))
    })
    row.a11y_text = Some(fn(_self : @widget.Widget) -> String? { Some(content) })
    let box = @widget.Widget::new()
    box.node.set_width(@yoga.fixed(14.0))
    box.node.set_height(@yoga.fixed(14.0))
    // 标记的内置基调存 token 名（随主题现取）：强调色=primary，未选框色=border
    @style.apply(
      box,
      @style.merge_all([
        @style.style(color="primary", border_color="border"),
        paint_subset(class),
      ]),
    )
    box.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      _r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let accent = @style.color_of(s.color, "")
      let edge = @style.color_of(s.border_color, "")
      let checked = state.get()
      p.set_stroke_color(
        if checked && !off.off {
          accent
        } else if row.focused && !off.off {
          // 聚焦指示与输入框同口径：描边转主题色
          @theme.theme_primary()
        } else {
          edge
        },
      )
      p.set_line_width(1.0)
      // 框线走内描边：按设备格取整，14×14 的框在任意原点都是锐利的 1px；
      // 圆角随控件令牌（关圆角回直角），与 radio/switch 的自带几何形态无关
      let rad = @theme.radius_ctrl()
      if rad > 0.0 {
        p.stroke_round_rect(0.5, 0.5, 13.0, 13.0, rad)
      } else {
        p.stroke_rect(0.0, 0.0, 14.0, 14.0)
      }
      if checked {
        p.set_stroke_color(
          if off.off {
            @theme.theme_text_secondary()
          } else {
            accent
          },
        )
        // 勾比框粗：14px 的框里 1px 折线只剩几个像素，看不出是个勾；
        // 两端离框边各留 2px 以上，否则与框线糊在一起。
        p.set_line_width(2.4)
        p.begin_path()
        p.move_to(3.4, 7.4)
        p.line_to(5.9, 9.9)
        p.line_to(10.5, 4.3)
        p.stroke()
      }
    })
    row.node.set_flex_direction(@yoga.Row)
    row.node.set_align_items(@yoga.AlignItems::Center)
    row.node.set_column_gap(6.0)
    // 行高不随字体度量塌陷：文本行盒比 14px 标记矮的字体上标记会撑破行
    //（真机 XFCE 默认字体实测），与 radio 行同一条 min_height 口径
    row.node.set_min_height(@yoga.fixed(20.0))
    row.append_child(box)
    let _ = text(content, font_size~, wrap=false).mount_into(row)
    row.cursor_fn = Some(enabled_cursor(off, @widget.CURSOR_HAND))
    attach_toggle(row, fn() { state.set(!state.get()) }, off)
    row.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press || off.off {
        return false
      }
      if ev.keysym == @base.KS_SPACE || ev.keysym == @base.KS_RETURN {
        state.set(!state.get())
        true
      } else {
        false
      }
    })
    fold_style(row, @style.empty_style(), @style.empty_style(), class)
    handle(row)
    row
  })
}

///|
/// 单选组：`options` 依次对应值 0..n-1，写回 `state`；点已选中项不改值。
/// 键盘口径：空格/回车选中本项，←/↑ 上一项、→/↓ 下一项（到头环绕）；
/// 每项各自进 Tab 链（自动领号），聚焦时环转主题色。
pub fn radio_group(
  options : Array[String],
  state : @base.Store[Int32],
  /// 置灰且不响应交互。
  disabled~ : Bool = false,
  /// 按此方向排选项。
  direction~ : @yoga.FlexDirection = @yoga.Row,
  /// 拉开选项之间的间距。
  gap~ : Double = 12.0,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let is_row = match direction {
    @yoga.Row | @yoga.RowReverse => true
    _ => false
  }
  let items : Array[@widget.Node] = []
  for i = 0; i < options.length(); i = i + 1 {
    let idx = i
    let dot = @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
      follow_store_at(w, state)
      w.node.set_width(@yoga.fixed(14.0))
      w.node.set_height(@yoga.fixed(14.0))
      // 内置基调存 token 名：选中=primary，未选环=border
      @style.apply(
        w,
        @style.merge_all([
          @style.style(color="primary", border_color="border"),
          paint_subset(class),
        ]),
      )
      w.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        _r : @base.Rect,
      ) -> Unit {
        let s = @style.style_for(self)
        let accent = @style.color_of(s.color, "")
        let picked = state.get() == idx
        p.set_stroke_color(
          if picked && !disabled {
            accent
          } else {
            @style.color_of(s.border_color, "")
          },
        )
        p.set_line_width(1.3)
        // 环与心都走解析圆（半径=边长一半）：像素按到圆心的距离求覆盖，
        // 展平成折线再描边会在小半径上留下接头缺口
        p.stroke_round_rect(1.0, 1.0, 12.0, 12.0, 6.0)
        if picked {
          p.set_fill_color(
            if disabled {
              @theme.theme_text_secondary()
            } else {
              accent
            },
          )
          // 心半径 3.0：环的内沿在 5.4，两者之间留得出一条空白，
          // 否则 14px 的标记上环与心糊成一整块实心板
          p.fill_round_rect(4.0, 4.0, 6.0, 6.0, 3.0)
        }
      })
      w
    })
    items.push(
      view(
        [dot, text(options[i], wrap=false)],
        direction=@yoga.Row,
        column_gap=6.0,
        align_items=@yoga.AlignItems::Center,
        class~,
        handle=fn(w : @widget.Widget) -> Unit {
          // 行高不随字体度量塌陷：文本行盒比 14px 标记还矮的字体上（真机
          // XFCE 的默认字体实测如此），标记会把行撑破、圆圈顶被上一行盖住
          w.node.set_min_height(@yoga.fixed(20.0))
          w.focus_id = auto_focus_id(0)
          let off = Enabled::new(disabled)
          w.kind = "ui-radio"
          w.role = "radio"
          w.a11y_text = Some(fn(_self : @widget.Widget) -> String? {
            Some(options[idx])
          })
          w.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
            Some((if state.get() == idx { "checked" } else { "unchecked" }, ""))
          })
          // 表单槽（web 端）：每行落原生 radio（label 包装承担可点文案），
          // checked 由受控同步按 state == idx 统一校正
          w.form = Some({
            kind: "radio",
            placeholder: "",
            read_only: disabled,
            options: [],
            min: "",
            max: "",
            step: "",
            width: "",
            height: "",
            value_get: fn() -> String {
              if state.get() == idx { "true" } else { "false" }
            },
            value_set: fn(v : String) -> Unit {
              if v == "true" && state.get() != idx && !disabled {
                state.set(idx)
              }
            },
          })
          attach_toggle(w, fn() { state.set(idx) }, off)
          // 整行是点击区：可用时手型、禁用回默认（与 checkbox/switch 行同口径）
          w.cursor_fn = Some(enabled_cursor(off, @widget.CURSOR_HAND))
          // 聚焦环画在 dot 上（行本身不铺底）：包一层原绘制，末尾补一圈主题色
          if w.kids.length() > 0 {
            let dot_w = w.kids[0]
            let prev = dot_w.on_draw
            dot_w.on_draw = Some(fn(
              self : @widget.Widget,
              p : @render.Painter,
              r : @base.Rect,
            ) -> Unit {
              match prev {
                Some(f) => f(self, p, r)
                None => ()
              }
              if w.focus_visible && !disabled {
                p.set_stroke_color(@theme.theme_primary())
                p.set_line_width(1.0)
                p.stroke_round_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0, r.h / 2.0)
              }
            })
          }
          let n = options.length()
          w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
            if !ev.press || disabled {
              return false
            }
            let ks = ev.keysym
            if ks == @base.KS_SPACE || ks == @base.KS_RETURN {
              state.set(idx)
              true
            } else if ks == @base.KS_LEFT || ks == @base.KS_UP {
              state.set((idx + n - 1) % n)
              true
            } else if ks == @base.KS_RIGHT || ks == @base.KS_DOWN {
              state.set((idx + 1) % n)
              true
            } else {
              false
            }
          })
        },
      ),
    )
  }
  view(
    items,
    direction~,
    row_gap=if is_row { 0.0 } else { gap },
    column_gap=if is_row { gap } else { 0.0 },
  ).with_kind("ui-radio-group")
}

///|
/// 开关：40×20 胶囊（圆角半径=半高）+ 16 圆滑珠，可带开/关文案。
/// 键盘口径：空格/回车切换，自动进 Tab 链，聚焦时胶囊描边转主题色。
pub fn switch(
  /// 双向绑定开关状态。
  state : @base.Store[Bool],
  /// 显示开启态文案。
  on_text~ : String = "",
  /// 显示关闭态文案。
  off_text~ : String = "",
  /// 置灰且不响应交互。
  disabled~ : Bool = false,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 值变化时回调。
  on_change~ : (Bool) -> Unit = fn(_v : Bool) -> Unit { () },
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  @widget.node_of_new(fn(row : @widget.Widget) -> @widget.Widget {
    follow_store_at(row, state)
    let off = enabled_cell(None, disabled)
    row.kind = "ui-switch"
    row.role = "switch"
    row.enabled = !off.off
    row.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
      Some((if state.get() { "checked" } else { "unchecked" }, ""))
    })
    let toggle = fn() {
      let v = !state.get()
      state.set(v)
      on_change(v)
    }
    // 表单槽（web 端）：开关走 checkbox 语义（checked 读写 + change 事件），
    // 形态由 .ui-switch 基础样式单承担（开关轨道）
    row.form = Some({
      kind: "checkbox",
      placeholder: "",
      read_only: off.off,
      options: [],
      min: "",
      max: "",
      step: "",
      width: "",
      height: "",
      value_get: fn() -> String { if state.get() { "true" } else { "false" } },
      value_set: fn(v : String) -> Unit {
        let on = v == "true"
        if state.get() != on && !off.off {
          toggle()
        }
      },
    })
    row.focus_id = auto_focus_id(focus_id)
    let pill = @widget.Widget::new()
    pill.node.set_width(@yoga.fixed(40.0))
    pill.node.set_height(@yoga.fixed(20.0))
    // 标记控件的基调存 token 名：开态底色=primary，关态=border，滑珠=白
    @style.apply(
      pill,
      @style.merge_all([
        @style.style(
          color="#ffffff",
          background_color="primary",
          border_color="border",
        ),
        paint_subset(class),
      ]),
    )
    pill.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let on = state.get()
      // 禁用态底色是组件语义（不随 class），仍走主题浅灰
      let body = if off.off {
        @theme.theme_fill_hover()
      } else if on {
        @style.color_of(s.background_color, "")
      } else {
        @style.color_of(s.border_color, "")
      }
      p.set_fill_color(body)
      // 方圆随圆角令牌：开=胶囊轨道 + 圆珠，关=直角轨道 + 方珠
      let rad = @theme.radius_ctrl()
      if rad > 0.0 {
        p.fill_round_rect(0.0, 0.0, r.w, r.h, r.h / 2.0)
      } else {
        p.fill_rect(0.0, 0.0, r.w, r.h)
      }
      p.set_fill_color(@style.color_of(s.color, "#ffffff"))
      // 滑珠是圆：圆心离两端各一个半高，半径 8 → 珠沿与胶囊壁齐平
      let cx = if on { r.w - 10.0 } else { 10.0 }
      if rad > 0.0 {
        p.fill_round_rect(cx - 8.0, r.h / 2.0 - 8.0, 16.0, 16.0, 8.0)
      } else {
        p.fill_rect(cx - 8.0, r.h / 2.0 - 8.0, 16.0, 16.0)
      }
      if row.focus_visible {
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.0)
        if rad > 0.0 {
          p.stroke_round_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0, r.h / 2.0 - 0.5)
        } else {
          p.stroke_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0)
        }
      }
    })
    row.node.set_flex_direction(@yoga.Row)
    row.node.set_align_items(@yoga.AlignItems::Center)
    row.node.set_column_gap(6.0)
    row.append_child(pill)
    let txt = if state.get() { on_text } else { off_text }
    if txt.length() > 0 {
      let _ = text(txt, wrap=false).mount_into(row)
    }
    row.cursor_fn = Some(enabled_cursor(off, @widget.CURSOR_HAND))
    attach_toggle(row, toggle, off)
    row.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press || off.off {
        return false
      }
      if ev.keysym == @base.KS_SPACE || ev.keysym == @base.KS_RETURN {
        toggle()
        true
      } else {
        false
      }
    })
    fold_style(row, @style.empty_style(), @style.empty_style(), class)
    row
  })
}

///|
/// 滑块：按下即取值，拖动跟手（含拖出轨道），`step>0` 按刻度吸附。
/// 键盘口径：←/↓ 减、→/↑ 加（无 step 时按百分之一量程）、Home/End 到两端；
/// 自动进 Tab 链，聚焦时拇指外围一圈主题色。
pub fn slider(
  /// 双向绑定这个数值。
  state : @base.Store[Double],
  /// 限制数值下限。
  min~ : Double = 0.0,
  /// 限制数值上限。
  max~ : Double = 100.0,
  step~ : Double = 0.0,
  /// 定死宽度，0 = 按内容测量。
  width~ : Double = 160.0,
  /// 置灰且不响应交互。
  disabled~ : Bool = false,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let lo = min
  let hi = if max > min { max } else { min + 1.0 }
  let st = if step > 0.0 { step } else { 0.0 }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    follow_store_at(w, state)
    watch_theme()
    let off = enabled_cell(None, disabled)
    // 拖动状态自己持有：宿主维护的 `pressed` 只在真实事件流里置位，组件要在
    w.role = "slider"
    w.enabled = !off.off
    w.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
      let pct = (state.get() / hi * 100.0).round().to_int()
      Some(("", pct.to_string() + "%"))
    })
    // 任何投递路径下都能把拖动做完（也才测得到）
    let dragging = Ref(false)
    w.focus_id = auto_focus_id(focus_id)
    w.kind = "ui-slider"
    // 表单槽（web 端）：滑块走原生 input[type=range]，值读写走 Store；
    // min/max/step 属性串原样落（step 0 表示不设刻度）
    w.form = Some({
      kind: "range",
      placeholder: "",
      read_only: false,
      options: [],
      min: lo.to_string(),
      max: hi.to_string(),
      step: if st > 0.0 { st.to_string() } else { "" },
      width: width.to_int().to_string() + "px",
      height: "",
      value_get: fn() -> String { state.get().to_string() },
      value_set: fn(v : String) -> Unit {
        let d = @string.parse_double(v) catch { _ => state.get() }
        state.set(d.clamp(min=lo, max=hi))
      },
    })
    w.node.set_width(@yoga.fixed(width))
    w.node.set_height(@yoga.fixed(@theme.control_height))
    w.cursor_fn = Some(enabled_cursor(off, @widget.CURSOR_HAND))
    let set_from_x = fn(self : @widget.Widget, x : Double) -> Unit {
      let track = (self.rect.w - 12.0).max(1.0)
      let ratio = ((x - 6.0) / track).clamp(min=0.0, max=1.0)
      let raw = lo + ratio * (hi - lo)
      let v = if st > 0.0 { (raw / st).round() * st } else { raw }
      state.set(v.clamp(min=lo, max=hi))
    }
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      // 强调色（已填充段与拇指）=样式 color，轨道底=border_color
      let s = @style.style_for(self)
      let track = (r.w - 12.0).max(1.0)
      let ratio = ((state.get() - lo) / (hi - lo)).clamp(min=0.0, max=1.0)
      let cy = r.h / 2.0
      // 方圆随令牌：开=轨道全圆端头 + 圆形拇指，关=直角轨道 + 方形拇指
      let rad = @theme.radius_ctrl()
      p.set_fill_color(
        if off.off {
          @theme.theme_fill_hover()
        } else {
          @theme.theme_fill_zebra()
        },
      )
      if rad > 0.0 {
        p.fill_round_rect(0.0, cy - 2.0, r.w, 4.0, 2.0)
      } else {
        p.fill_rect(0.0, cy - 2.0, r.w, 4.0)
      }
      p.set_fill_color(
        if off.off {
          @theme.theme_text_secondary()
        } else {
          @style.color_of(s.color, @theme.theme_primary())
        },
      )
      if rad > 0.0 {
        p.fill_round_rect(
          0.0,
          cy - 2.0,
          (6.0 + track * ratio).max(4.0),
          4.0,
          2.0,
        )
      } else {
        p.fill_rect(0.0, cy - 2.0, (6.0 + track * ratio).max(4.0), 4.0)
      }
      let tx = 2.0 + track * ratio
      // 拇指：面板底实心圆 + 强调色 1px 描边（旧口径整块涂强调色，与轨道段糊成一团）
      let accent = if off.off {
        @theme.theme_text_secondary()
      } else {
        @style.color_of(s.color, @theme.theme_primary())
      }
      p.set_fill_color(@theme.theme_bg_panel())
      if rad > 0.0 {
        p.fill_round_rect(tx, cy - 6.0, 12.0, 12.0, 6.0)
      } else {
        p.fill_rect(tx, cy - 6.0, 12.0, 12.0)
      }
      p.set_stroke_color(accent)
      p.set_line_width(1.5)
      if rad > 0.0 {
        p.stroke_round_rect(tx, cy - 6.0, 12.0, 12.0, 6.0)
      } else {
        p.stroke_rect(tx, cy - 6.0, 12.0, 12.0)
      }
      if self.focus_visible {
        // 拇指聚焦环：整圈画进控件矩形内（绘制按控件矩形裁剪），贴边时夹住
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.0)
        let x0 = (tx - 2.0).max(0.0)
        let x1 = (tx + 14.0).min(r.w)
        if rad > 0.0 {
          p.stroke_round_rect(x0, cy - 8.0, (x1 - x0).max(1.0), 16.0, 8.0)
        } else {
          p.stroke_rect(x0, cy - 8.0, (x1 - x0).max(1.0), 16.0)
        }
      }
    })
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      if off.off {
        return false
      }
      match ev.kind {
        @widget.PointerKind::Down => {
          dragging.val = true
          set_from_x(self, ev.x)
          true
        }
        @widget.PointerKind::Move => {
          if dragging.val {
            set_from_x(self, ev.x)
          }
          true
        }
        @widget.PointerKind::Up => {
          dragging.val = false
          false
        }
        @widget.PointerKind::Leave => false
      }
    })
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press || off.off {
        return false
      }
      let dv = if st > 0.0 { st } else { (hi - lo) / 100.0 }
      let ks = ev.keysym
      if ks == @base.KS_LEFT || ks == @base.KS_DOWN {
        state.set((state.get() - dv).clamp(min=lo, max=hi))
        true
      } else if ks == @base.KS_RIGHT || ks == @base.KS_UP {
        state.set((state.get() + dv).clamp(min=lo, max=hi))
        true
      } else if ks == @base.KS_HOME {
        state.set(lo)
        true
      } else if ks == @base.KS_END {
        state.set(hi)
        true
      } else {
        false
      }
    })
    fold_style(
      w,
      @style.empty_style(),
      @style.style(color="primary", border_color="border"),
      class,
    )
    handle(w)
    w
  })
}

///|
/// 进度条：`state` 取 0..max 的实数值（纯展示，不响应点击）。
pub fn progress(
  state : @base.Store[Double],
  max~ : Double = 1.0,
  width~ : Double = 200.0,
  height~ : Double = 6.0,
  color~ : String = "",
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let hi = if max > 0.0 { max } else { 1.0 }
  let blocks : Array[@style.Style] = [
    @style.style(background_color="fill_zebra"),
    match fg_block(if color.length() > 0 { color } else { "primary" }) {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  let anon = @style.merge_all(blocks)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    follow_store_at(w, state)
    watch_theme()
    w.kind = "ui-progress"
    w.node.set_width(@yoga.fixed(width))
    w.node.set_height(@yoga.fixed(height))
    fold_style(w, @style.empty_style(), anon, class)
    w.role = "progress"
    w.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
      let pct = (state.get() / hi * 100.0).round().to_int()
      Some(("", pct.to_string() + "%"))
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      // 槽底=background_color，进度段=color（散参数 color 折块，class 覆盖同一条路）
      let s = @style.style_for(self)
      let ratio = (state.get() / hi).clamp(min=0.0, max=1.0)
      // 细条端头随圆角令牌：开=全圆端头，关=直角
      let pill = (r.h / 2.0).min(
        @style.number_of(s.border_radius, @theme.radius_ctrl()),
      )
      p.set_fill_color(
        @style.color_of(s.background_color, @theme.theme_fill_zebra()),
      )
      p.fill_round_rect(0.0, 0.0, r.w, r.h, pill)
      p.set_fill_color(@style.color_of(s.color, ""))
      p.fill_round_rect(0.0, 0.0, (r.w * ratio).max(pill * 2.0), r.h, pill)
    })
    handle(w)
    w
  })
}

///|
/// 步进器的一格 `+` / `-`：**与本体共用同一外框**（外框由行容器按样式槽画），
/// 自己只画悬停/按下底、内容字与靠内侧的那条分隔线。
fn step_cell(
  glyph : String,
  off : Enabled,
  sep_right : Bool,
  on_click : () -> Unit,
  subset : @style.Style,
) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.node.set_width(@yoga.fixed(32.0))
    w.node.set_height(@yoga.fixed(@theme.control_height))
    // 点这格只是操作，焦点留在中间输入格（宿主让位语义跳过本区域）
    w.keep_focus_on_click = true
    w.cursor_fn = Some(enabled_cursor(off, @widget.CURSOR_HAND))
    fold_style(
      w,
      @style.empty_style(),
      @style.empty_style()
      .hover(background_color="fill_hover")
      .active(background_color="border"),
      [subset],
    )
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let bg = @style.color_of(st.background_color, "")
      if bg.length() > 0 && !off.off {
        // 内缩并走圆角：外框（含聚焦高亮环）由行容器画在子件之下，
        // 方形填充会啃掉边框与圆角；半径 = 外框令牌 - 内缩 1。
        p.set_fill_color(bg)
        p.fill_round_rect(
          1.0,
          1.0,
          r.w - 2.0,
          r.h - 2.0,
          @theme.radius_ctrl() - 1.0,
        )
      } else if off.off {
        // 禁用档与按钮族同口径：fill_hover 底（字色换次级由下方分支给）
        p.set_fill_color(@theme.theme_fill_hover())
        p.fill_round_rect(
          1.0,
          1.0,
          r.w - 2.0,
          r.h - 2.0,
          @theme.radius_ctrl() - 1.0,
        )
      }
      p.set_stroke_color(@theme.theme_border())
      p.set_line_width(1.0)
      let sx = if sep_right { r.w - 1.0 } else { 0.0 }
      p.begin_path()
      p.move_to(sx, 1.0)
      p.line_to(sx, r.h - 1.0)
      p.stroke()
      let _ = @text.draw_box_at(
        p,
        0.0,
        0.0,
        r.w,
        r.h,
        glyph,
        @text.Font::new("", 13.0),
        if off.off {
          @theme.theme_text_secondary()
        } else {
          @theme.theme_text_regular()
        },
        align=@text.Center,
        valign=@text.Center,
        wrap=false,
      )
    })
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => !off.off
        @widget.PointerKind::Up => {
          let inside = ev.x >= 0.0 &&
            ev.x <= self.rect.w &&
            ev.y >= 0.0 &&
            ev.y <= self.rect.h
          if !off.off && inside {
            on_click()
          }
          false
        }
        @widget.PointerKind::Move => !off.off
        @widget.PointerKind::Leave => false
      }
    })
    w
  })
}

///|
/// 输入串 → 整数：整串是「可选负号 + 十进制数字」才给 Some，空串、只一个负号、
/// 含非数字字符都给 None。累加到 9 位就封顶（再长的数必然越界，夹取时落在端点上）。
fn int_of_digits(s : String) -> Int32? {
  let n = s.length()
  let neg = n > 0 && s.unsafe_get(0).to_int() == 45
  let mut i = if neg { 1 } else { 0 }
  if i >= n {
    return None
  }
  let mut v = 0
  while i < n {
    let c = s.unsafe_get(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    if v < 100000000 {
      v = v * 10 + (c - 48)
    }
    i += 1
  }
  Some(if neg { -v } else { v })
}

///|
/// 步进器：`[-] 值 [+]` 共框三段（外框由行容器画、格与格之间只有一条分隔线，
/// 三格同高同边——各自画一圈边框会看着像三个没粘在一起的盒子），按 step 增减
/// 并夹在区间内；触边界那一侧自动禁用（禁用态必须跟着值走，见 state.mbt 那条实测）。
/// 中间格是输入框：只收数字（区间含负数时连负号一起收），回车、失焦、点 +/- 或按
/// ↑/↓ 都先把它回写并夹取（点钮不会让出焦点，不先成交就会按旧值走），
/// 中途的半成品（空串、越界、`-`）不动值。
/// 契约收敛：初始值与外部赋值的越界值同样夹回区间并写回 Store（旁路绑定一致）。
/// 键盘口径：↑ 加、↓ 减（←/→ 归输入框移光标），整支控件占一个 Tab 位、落在中间格；
/// 聚焦时外框描边转主题色。
pub fn stepper(
  /// 双向绑定这个数值。
  state : @base.Store[Int32],
  /// 限制数值下限。
  min~ : Int32 = 0,
  /// 限制数值上限。
  max~ : Int32 = 999,
  /// 每次增减的步长。
  step~ : Int32 = 1,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let lo = min
  let hi = if max > min { max } else { min }
  let inc = if step > 0 { step } else { 1 }
  // 契约收敛：任何来源的越界值（script 初始值、第三方 set）都夹回区间并写回
  // Store——stepper 是这一字段 min/max 的契约所有者，只夹点钮与打字两处，
  // `计数: {{ count }}` 这类旁路绑定就会读到越界值。
  let enforce = fn() -> Unit {
    let v = state.get()
    if v < lo {
      state.set(lo)
    } else if v > hi {
      state.set(hi)
    }
  }
  enforce()
  let minus_off = Enabled::new(state.get() <= lo)
  let plus_off = Enabled::new(state.get() >= hi)
  let text = @base.Store::new(state.get().to_string())
  let lit = Ref(false)
  // 中间格的内核控件与编辑内核（handle 里回填）：点 +/- 要把焦点落到这一格；
  // 拿到编辑内核是为了「聚焦即全选」——步进器的打字主流是换一个数而不是改一位
  let cell_ref : Ref[@widget.Widget?] = Ref(None)
  let cell_ed : Ref[@input.Editor?] = Ref(None)
  let select_all = fn() -> Unit {
    match cell_ed.val {
      Some(e) => e.select_all()
      None => ()
    }
  }
  let take_focus = fn() -> Unit {
    match cell_ref.val {
      Some(w) => if !w.focused { let _ = w.request_host_focus() }
      None => ()
    }
  }
  let sync = fn() -> Unit {
    let v = state.get()
    minus_off.off = v <= lo
    plus_off.off = v >= hi
  }
  let write = fn(v : Int32) -> Unit { text.set(v.to_string()) }
  let commit = fn() -> Unit {
    match int_of_digits(text.get()) {
      Some(v) => {
        state.set(v.clamp(min=lo, max=hi))
        sync()
      }
      None => ()
    }
    write(state.get())
  }
  // 钮与方向键都先把「打字未提交」的串折进值再走步长：点 +/- 不会把焦点让出去，
  // 少了这一步就是格上显示 5、按值加出 3。走完步长再把焦点要给中间格，
  // 否则点两下 +/- 后接着打字会打到别处去。
  let bump = fn(delta : Int32) -> Unit {
    commit()
    state.set((state.get() + delta).clamp(min=lo, max=hi))
    sync()
    take_focus()
    // 焦点已在中格时 take_focus 不动焦点标志，↑/↓ 连步后接着打字也要整体替换
    match cell_ref.val {
      Some(w) => if w.focused { select_all() }
      None => ()
    }
  }
  // 值变 → 中间格跟随；串已经表示同一个数就不动（`007` 这类在打的串不被顶回）。
  // 越界值先夹回（set 同步再进本订阅，c 已在界内走常规分支）再照常跟随。
  let sid = state.subscribe_id(fn(v : Int32) -> Unit {
    if v < lo || v > hi {
      state.set(v.clamp(min=lo, max=hi))
      return
    }
    if int_of_digits(text.get()) != Some(v) {
      write(v)
    }
    sync()
    @widget.invalidate()
  })
  @base.sub_bag_register(fn() { state.remove(sid) })
  let num_text = fn(s : String) -> Bool {
    let cs = s.to_array()
    let mut ok = cs.length() > 0
    for c in cs {
      let n = c.to_int()
      if !(n >= 48 && n <= 57) && !(c == '-' && lo < 0) {
        ok = false
      }
    }
    ok
  }
  let subset = paint_subset(class)
  let value = input(
    text,
    width=44.0,
    focus_id=auto_focus_id(focus_id),
    on_enter=fn() { commit() },
    editor=fn(e : @input.Editor) -> Unit { cell_ed.val = Some(e) },
    class=[
      subset,
      @style.style(
        border_width=0.0,
        height=@theme.control_height - 2.0,
        text_align=@text.TextAlign::Center,
      ),
    ],
    handle=fn(w : @widget.Widget) -> Unit {
      cell_ref.val = Some(w)
      w.on_focus_change = Some(fn(_self : @widget.Widget, on : Bool) -> Unit {
        lit.val = on
        if on {
          // 点击先落光标、焦点标志画前才翻转，所以这里晚于点击定位——
          // 点击 / Tab / 点钮聚焦统一收成「全选」，打字即整体替换
          select_all()
        } else {
          commit()
        }
        @widget.invalidate()
      })
      let prev_key = w.on_key
      w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
        let bare = (ev.mods & (@base.MOD_CTRL | @base.MOD_ALT | @base.MOD_META)) ==
          0
        if ev.press && bare {
          match @input.keysym_to_text(ev.keysym) {
            Some(s) => if !num_text(s) { return true }
            None => ()
          }
        }
        match prev_key {
          Some(f) => f(ev)
          None => false
        }
      })
      let prev_commit = w.on_commit
      w.on_commit = Some(fn(t : String) -> Bool {
        if num_text(t) {
          match prev_commit {
            Some(f) => f(t)
            None => false
          }
        } else {
          true
        }
      })
    },
  )
  view(
    [
      step_cell("-", minus_off, true, fn() { bump(-inc) }, subset),
      value,
      step_cell("+", plus_off, false, fn() { bump(inc) }, subset),
    ],
    direction=@yoga.Row,
    width=108.0,
    height=@theme.control_height,
    align_items=@yoga.AlignItems::Center,
    corner_radius=@theme.radius_ctrl(),
    class=[
        @style.style(
          background_color="bg_panel",
          border_color="border",
          border_width=1.0,
        ),
      ] +
      class,
    handle=fn(w : @widget.Widget) -> Unit {
      // 表单槽（web 端）：步进器在 web 端落原生 input[type=number]（浏览器
      // 自带步进钮），值读写走 state Store + 夹取契约，与 native 同源
      w.form = Some({
        kind: "number",
        placeholder: "",
        read_only: false,
        options: [],
        min: lo.to_string(),
        max: hi.to_string(),
        step: inc.to_string(),
        width: "108px",
        height: @theme.control_height.to_int().to_string() + "px",
        value_get: fn() -> String { state.get().to_string() },
        value_set: fn(v : String) -> Unit {
          match int_of_digits(v) {
            Some(n) => {
              state.set(n.clamp(min=lo, max=hi))
              sync()
            }
            None => ()
          }
        },
      })
      // 外框底/描边是 view 的内置绘制：包一层，聚焦时末尾补一圈主题色。
      // 描边走 `round_rect_path` + `stroke`（居中描边，压在盒子最外一圈像素上）：
      // 三格的悬停底内缩 1px，环内缩就会啃进环里（子件在父件之后画）。
      let prev = w.on_draw
      w.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        r : @base.Rect,
      ) -> Unit {
        match prev {
          Some(f) => f(self, p, r)
          None => ()
        }
        if lit.val {
          let st = @style.style_for(self)
          p.set_stroke_color(@theme.theme_primary())
          p.set_line_width(1.0)
          p.round_rect_path(
            0.5,
            0.5,
            r.w - 1.0,
            r.h - 1.0,
            @style.number_of(st.border_radius, @theme.radius_ctrl()),
          )
          p.stroke()
        }
      })
      w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
        if !ev.press {
          return false
        }
        let ks = ev.keysym
        if ks == @base.KS_DOWN {
          if !minus_off.off {
            bump(-inc)
          }
          true
        } else if ks == @base.KS_UP {
          if !plus_off.off {
            bump(inc)
          }
          true
        } else {
          false
        }
      })
    },
  ).with_kind("ui-stepper")
}

///|
/// 按钮变体：Solid 主题色实底白字 / Soft 浅底主题色字 / Text 透明底主题色字 /
/// Danger 红底白字。
pub(all) enum ButtonVariant {
  Solid
  Soft
  Border
  Text
  Danger
}

///|
/// 按钮内置皮肤的 **token 名**表（§1.4：token 名单就是 theme 的颜色字段）：
/// `button` 折进样式槽用的是这份，所以换主题后绘制期现取；`lit` = 点亮态
/// （悬停或按下）。`#ffffff` 是实底上的白字，不是主题字段，原样给。
fn button_skin_token(variant : ButtonVariant, lit : Bool) -> (String, String) {
  let fg = match variant {
    Solid | Danger => "#ffffff"
    Soft => if lit { "#ffffff" } else { "primary" }
    Border | Text => "primary"
  }
  let bg = match variant {
    Solid => if lit { "primary_hover" } else { "primary" }
    Soft => if lit { "primary" } else { "primary_light" }
    Border => "bg_panel"
    Text => if lit { "fill_hover" } else { "" }
    Danger => if lit { "danger_hover" } else { "danger" }
  }
  (fg, bg)
}

///|
/// 按下档配色：比 hover 更深、更接近主题色——实底档走 pressed token（浅色
/// 主题比 hover 深、深色主题比 hover 亮），Soft/Border/Text 用 primary_light
/// 浅底主题字。
fn button_skin_pressed(variant : ButtonVariant) -> (String, String) {
  let fg = match variant {
    Solid | Danger | Soft => "#ffffff"
    Border | Text => "primary"
  }
  let bg = match variant {
    Solid => "primary_pressed"
    Soft => "primary_pressed"
    Border => "primary_light"
    Text => "primary_light"
    Danger => "danger_pressed"
  }
  (fg, bg)
}

///|
/// 按钮（§2 唯一入口，原 `button` + `button` 合并）：`variant = solid / soft /
/// border / text / danger`，变体配色（悬停/按下都收敛在主题内）+ 焦点环。
/// `focus_id` 传正数才可 Tab 到；焦点环在实底变体上用白色（主题色环在其上不可见）。
/// 边框档（Border）另描 1px `border` 色边，其余档无描边。
/// `icon` 给了就在文字左侧画图标：图标槽计入测量宽、文字盒右移，
/// `icon_size` 是字形盒边长，图标色随文字色（含禁用态）。
pub fn button(
  /// 显示按钮上的文字。
  text : String,
  /// 点击时回调（空格/回车同样触发）。
  on_click~ : () -> Unit = fn() -> Unit { () },
  variant~ : ButtonVariant = Soft,
  /// 覆盖文字色，空串随变体配色。
  color~ : String = "",
  /// 覆盖底色，空串随变体配色。
  background_color~ : String = "",
  icon~ : @icons.IconKind? = None,
  icon_size~ : Double = 14.0,
  /// 设字号（逻辑像素）。
  font_size? : Double,
  /// 限制最小宽度。
  min_width~ : Double = 0.0,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 置灰且不响应交互。
  disabled~ : Bool = false,
  /// 按谓词/能力细粒度控制启用，与 `disabled` 二选一。
  enabled~ : Enabled? = None,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let src = text_source(
    text,
    font_size=match font_size {
      Some(v) => v
      None => 13.0
    },
    align=@text.Center,
  )
  // 图标槽：内容区起点起 `icon_size` 宽 + 6 间距，测量与绘制两边同口径
  let icon_slot = match icon {
    Some(_) => icon_size + 6.0
    None => 0.0
  }
  // 变体皮肤折进样式槽：基块=常态，`hover`/`active` 桶=点亮态（旧口径
  // `lit = hovered || pressed`，两桶同值）；散参数显式覆盖会让两态取到同一色，
  // 「覆盖后悬停不再变色」这条现状由 [button_skin_token] 的取值顺序天然保持。
  // 键盘口径：空格/回车激活；未给 `focus_id` 时自动领号进 Tab 链（焦点环已画）。
  let (fg0, bg0) = button_skin_token(variant, false)
  let (fg1, bg1) = button_skin_token(variant, true)
  let base_fg = if color.length() > 0 { color } else { fg0 }
  let base_bg = if background_color.length() > 0 {
    background_color
  } else {
    bg0
  }
  let lit_fg = if color.length() > 0 { color } else { fg1 }
  let lit_bg = if background_color.length() > 0 {
    background_color
  } else {
    bg1
  }
  let blocks : Array[@style.Style] = [
    match fg_block(base_fg) {
      Some(b) => b
      None => @style.empty_style()
    },
    match bg_block(base_bg) {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  let lit_blocks : Array[@style.Style] = [
    match fg_block(lit_fg) {
      Some(b) => b
      None => @style.empty_style()
    },
    match bg_block(lit_bg) {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  let skin = if variant is Border {
    @style.merge_all(
      blocks + [@style.style(border_color="border", border_width=1.0)],
    )
  } else {
    @style.merge_all(blocks)
  }
  let lit = @style.merge_all(lit_blocks)
  // 按下档：比 hover 更接近主题色的填充（token `primary_pressed` 派生）；
  // 焦点环已改键盘模态，鼠标按下不再有外框，深浅填充即按下反馈
  let (pfg, pbg) = button_skin_pressed(variant)
  let pressed = @style.merge_all(
    [
      match fg_block(pfg) {
        Some(b) => b
        None => @style.empty_style()
      },
      match bg_block(pbg) {
        Some(b) => b
        None => @style.empty_style()
      },
    ],
  )
  skin.hover = Some(lit)
  skin.active = Some(pressed)
  // 显式字号进属性层；未给则吃默认块（button_base 的 13）
  match font_size {
    Some(v) => skin.font_size = Some(v)
    None => ()
  }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    let off = enabled_cell(enabled, disabled)
    w.focus_id = auto_focus_id(focus_id)
    w.kind = "ui-button"
    w.node.set_height(@yoga.fixed(@theme.control_height))
    w.role = "button"
    w.enabled = !off.off
    w.a11y_text = Some(fn(_self : @widget.Widget) -> String? { Some(text) })
    if min_width > 0.0 {
      w.node.set_min_width(@yoga.fixed(min_width))
    }
    w.node.set_padding_left(@yoga.fixed(12.0))
    w.node.set_padding_right(@yoga.fixed(12.0))
    w.node.set_flex_shrink(0.0)
    w.cursor_fn = Some(enabled_cursor(off, @widget.CURSOR_HAND))
    attach_text_measure(w, src, lead_w=icon_slot)
    fold_style(w, @style.button_base, skin, class)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      // 圆角与颜色同通道：样式槽没给就现取控件令牌（关圆角时令牌给 0）
      let rad = @style.number_of(s.border_radius, @theme.radius_ctrl())
      // 禁用态是组件语义，不走样式：文字转次要色、底色统一浅灰
      let fg = if off.off {
        @theme.theme_text_secondary()
      } else {
        @style.color_of(s.color, "")
      }
      let bg = if off.off {
        @theme.theme_fill_hover()
      } else {
        @style.color_of(s.background_color, "")
      }
      if bg.length() > 0 {
        p.set_fill_color(bg)
        if rad > 0.0 {
          fill_round_rect(p, 0.0, 0.0, r.w, r.h, rad)
        } else {
          p.fill_rect(0.0, 0.0, r.w, r.h)
        }
      }
      match icon {
        Some(kind) =>
          // 图标落左槽（内容区起点），字形盒居中在槽内，色随文字（含禁用态）
          @icons.draw_icon(
            p,
            kind,
            12.0 + icon_size / 2.0,
            r.h / 2.0,
            icon_size / 2.0,
            fg,
          )
        None => ()
      }
      let tx = 12.0 + icon_slot
      // 字号/字重/字族走 resolved（class/属性/默认同一条链），与测量同源
      let (font1, align1, _wrap1, _lh1, _u1) = text_eff(s, src)
      let _ = @text.draw_box_at(
        p,
        tx,
        0.0,
        (r.w - tx - 12.0).max(1.0),
        r.h,
        src.text,
        font1,
        fg,
        align=align1,
        valign=@text.Center,
        wrap=false,
      )
      // 描边只看样式给没给（Border 档折了一条 1px `border`，其余档没有）
      let bd = @style.color_of(s.border_color, "")
      if bd.length() > 0 {
        p.set_stroke_color(bd)
        p.set_line_width(@style.number_of(s.border_width, 1.0))
        if rad > 0.0 {
          p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
          p.stroke()
        } else {
          p.stroke_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0)
        }
      }
      if self.focus_visible {
        match variant {
          // 主题色环只在非实底上可见
          Solid | Danger => {
            p.set_stroke_color("#ffffff")
            p.set_line_width(1.0)
            if rad > 0.0 {
              p.round_rect_path(
                1.5,
                1.5,
                r.w - 3.0,
                r.h - 3.0,
                (rad - 1.0).max(0.0),
              )
            } else {
              p.stroke_rect(1.0, 1.0, r.w - 2.0, r.h - 2.0)
            }
          }
          _ => {
            p.set_stroke_color(@theme.theme_primary())
            p.set_line_width(1.0)
            if rad > 0.0 {
              p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
            } else {
              p.stroke_rect(0.0, 0.0, r.w, r.h)
            }
          }
        }
        p.stroke()
      }
    })
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => !off.off
        @widget.PointerKind::Up => {
          let inside = ev.x >= 0.0 &&
            ev.x <= self.rect.w &&
            ev.y >= 0.0 &&
            ev.y <= self.rect.h
          if !off.off && inside {
            on_click()
          }
          false
        }
        @widget.PointerKind::Move => !off.off
        @widget.PointerKind::Leave => false
      }
    })
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press || off.off {
        return false
      }
      if ev.keysym == @base.KS_SPACE || ev.keysym == @base.KS_RETURN {
        on_click()
        true
      } else {
        false
      }
    })
    handle(w)
    w
  })
}

///|
/// 链接文字：主题色，悬停出下划线，点击回调（按下在抬起时才触发，与按钮同口径）。
/// 键盘口径与按钮同一条：自动领号进 Tab 链（`focus_id=` 可指定），聚焦画焦点环，
/// 空格/回车触发 `on_click`。
pub fn link(
  text : String,
  on_click : () -> Unit,
  font_size~ : Double = 13.0,
  focus_id~ : Int32 = 0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let font = @text.Font::new("", font_size)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.kind = "ui-link"
    let tw = text_width(text, font)
    w.focus_id = auto_focus_id(focus_id)
    w.node.set_width(@yoga.fixed(tw))
    w.node.set_height(
      @yoga.fixed(@text.line_height_font(font).unwrap_or(18).to_double()),
    )
    w.node.set_flex_shrink(0.0)
    w.cursor = @widget.CURSOR_HAND
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let hue = @style.color_of(s.color, @theme.theme_primary())
      let _ = @text.draw_at(p, 0.0, 0.0, text, font, hue)
      if self.hovered {
        p.set_fill_color(hue)
        p.fill_rect(0.0, r.h - 1.0, r.w, 1.0)
      }
      // 焦点环：能聚焦就得看得见焦点在哪（与 button/icon_button 同口径）
      if self.focus_visible {
        let rad = @theme.radius_ctrl()
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.0)
        if rad > 0.0 {
          p.round_rect_path(
            0.5,
            0.5,
            (r.w - 1.0).max(1.0),
            (r.h - 1.0).max(1.0),
            rad,
          )
          p.stroke()
        } else {
          p.stroke_rect(0.5, 0.5, (r.w - 1.0).max(1.0), (r.h - 1.0).max(1.0))
        }
      }
    })
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => true
        @widget.PointerKind::Up => {
          let inside = ev.x >= 0.0 &&
            ev.x <= self.rect.w &&
            ev.y >= 0.0 &&
            ev.y <= self.rect.h
          if inside {
            on_click()
          }
          false
        }
        _ => false
      }
    })
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press {
        return false
      }
      if ev.keysym == @base.KS_SPACE || ev.keysym == @base.KS_RETURN {
        on_click()
        true
      } else {
        false
      }
    })
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}

///|
/// 表单项：左侧定宽右对齐标签 + 右侧控件；控件下方是错误文案行（`error` 非空
/// 时显示 danger 红字）。行高固定预留，错误出现/消失不引起布局跳动。
pub fn form_item(
  /// 在左侧显示标签文字。
  label_text : String,
  /// 在右侧放这个控件。
  control : @widget.Node,
  /// 限制左侧标签列的宽度。
  label_width~ : Double = 90.0,
  error~ : @base.Store[String] = @base.Store::new(""),
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let err_store = error
  view(
    [
      view(
        [
          view(
            [
              text(
                label_text,
                font_size=13.0,
                color="text_secondary",
                align=@text.End,
                wrap=false,
              ),
            ],
            direction=@yoga.Row,
            width=label_width,
            align_items=@yoga.AlignItems::Center,
            justify_content=@yoga.JustifyContent::FlexEnd,
          ),
          control,
        ],
        direction=@yoga.Row,
        column_gap=12.0,
        align_items=@yoga.AlignItems::Center,
      ),
      view(
        [
          text_dyn(
            err_store.signal(),
            font_size=12.0,
            color="danger",
            wrap=false,
          ),
        ],
        direction=@yoga.Row,
        height=18.0,
        handle=fn(w : @widget.Widget) -> Unit {
          w.set_margin(left=label_width + 12.0)
        },
      ),
    ],
    direction=@yoga.Column,
    row_gap=2.0,
    handle~,
  ).with_kind("ui-form-item")
}

///|
/// 表单：分组标题 + 一组表单项（纵向排布）。
pub fn form(
  /// 显示表单标题。
  title : String,
  /// 按顺序装进表单的表单项。
  items : Array[@widget.Node],
  /// 拉开纵向相邻子节点的间隙。
  row_gap~ : Double = 8.0,
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let nodes : Array[@widget.Node] = [
    text(title, class=[@style.text_title], wrap=false),
  ]
  for it in items {
    nodes.push(it)
  }
  view(nodes, direction=@yoga.Column, row_gap~, handle~).with_kind("ui-form")
}

///|
/// 五角星顶点（纯几何，供绘制与测试共用）：`cx`/`cy` 星心，`r_out` 外半径，
/// 内半径取 0.382R（正五角星比例），起点朝上，共 10 点（外内交替）。
pub fn star_points(
  cx : Double,
  cy : Double,
  r_out : Double,
) -> Array[(Double, Double)] {
  let r_in = r_out * 0.382
  let pts : Array[(Double, Double)] = []
  for k = 0; k < 10; k = k + 1 {
    let rad = if k % 2 == 0 { r_out } else { r_in }
    let ang = (-90.0 + k.to_double() * 36.0) * 3.141592653589793 / 180.0
    pts.push((cx + rad * @math.cos(ang), cy + rad * @math.sin(ang)))
  }
  pts
}

///|
/// 画一颗星（路径 + 上色由调用方决定：亮星填充、暗星描边）。
fn star_path(
  p : @render.Painter,
  cx : Double,
  cy : Double,
  r_out : Double,
) -> Unit {
  p.begin_path()
  let pts = star_points(cx, cy, r_out)
  for i = 0; i < pts.length(); i = i + 1 {
    if i == 0 {
      p.move_to(pts[i].0, pts[i].1)
    } else {
      p.line_to(pts[i].0, pts[i].1)
    }
  }
  p.close_path()
}

///|
/// 评分：`max` 颗五角星，选中实心主题色、未选中描边灰；悬停预亮到第 N 颗，
/// 点击写入 `value`（1..max）并回调 `on_change`（外部写值不回调，与本栈其它
/// 组件同口径）。键盘口径：→/↑ 加一星、←/↓ 减一星、Home/End 到两端，
/// 写值同点击（回调 on_change）；自动进 Tab 链，聚焦时整圈主题色描边。
pub fn rate(
  value : @base.Store[Int32],
  max~ : Int32 = 5,
  /// 值变化时回调。
  on_change~ : (Int32) -> Unit = fn(_v : Int32) -> Unit { () },
  /// 设单颗星的字形盒边长。
  size~ : Double = 22.0,
  /// 拉开星与星的间距。
  gap~ : Double = 4.0,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let n = if max > 0 { max } else { 1 }
  let hover_n : Ref[Int32] = Ref(0)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    follow_store_at(w, value)
    watch_theme()
    w.kind = "ui-rate"
    w.focus_id = auto_focus_id(focus_id)
    let rate_w = size * n.to_double() + gap * (n - 1).to_double()
    // 表单槽（web 端）：评分落原生 range（1..max 步长 1，值读写走 Store +
    // on_change 回调，键盘方向键与 A11y 语义两端同口径）
    w.form = Some({
      kind: "range",
      placeholder: "",
      read_only: false,
      options: [],
      min: "1",
      max: n.to_string(),
      step: "1",
      width: rate_w.to_int().to_string() + "px",
      height: size.to_int().to_string() + "px",
      value_get: fn() -> String { value.get().to_string() },
      value_set: fn(v : String) -> Unit {
        let nv = @string.parse_int(v) catch { _ => 1 }
        let fixed = if nv < 1 { 1 } else if nv > n { n } else { nv }
        value.set(fixed)
        on_change(fixed)
      },
    })
    w.node.set_width(@yoga.fixed(rate_w))
    w.node.set_height(@yoga.fixed(size))
    w.node.set_flex_shrink(0.0)
    w.cursor = @widget.CURSOR_HAND
    // 语义面：评分=离散值输入，按滑杆语义报值——此前裸 widget 读屏不念
    // （真机抓到）；方向键增减一格
    w.role = "slider"
    w.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
      Some(("", value.get().to_string() + "/" + n.to_string() + " 星"))
    })
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press {
        return false
      }
      let nv = if ev.keysym == @base.KS_RIGHT || ev.keysym == @base.KS_UP {
        value.get() + 1
      } else if ev.keysym == @base.KS_LEFT || ev.keysym == @base.KS_DOWN {
        value.get() - 1
      } else {
        return false
      }
      let fixed = nv.clamp(min=1, max=n)
      value.set(fixed)
      on_change(fixed)
      true
    })
    // 第几颗星（1 起，越界夹住）：星星间距的一半算在星内，边缘不空
    w.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      let star_at = fn(x : Double) -> Int32 {
        let idx = ((x + gap / 2.0) / (size + gap)).to_int() + 1
        idx.clamp(min=1, max=n)
      }
      match ev.kind {
        @widget.PointerKind::Down => {
          let v = star_at(ev.x)
          value.set(v)
          on_change(v)
          true
        }
        @widget.PointerKind::Move => {
          let h = star_at(ev.x)
          if h != hover_n.val {
            hover_n.val = h
            @widget.invalidate()
          }
          true
        }
        @widget.PointerKind::Leave => {
          hover_n.val = 0
          @widget.invalidate()
          false
        }
        @widget.PointerKind::Up => false
      }
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let lit_c = @style.color_of(st.color, @theme.theme_primary())
      let dim_c = @style.color_of(st.border_color, @theme.theme_border())
      let cur = value.get()
      for i = 1; i <= n; i = i + 1 {
        let cx = (i - 1).to_double() * (size + gap) + size / 2.0
        let cy = size / 2.0
        // 悬停预亮优先于当前值（离开时 hover_n 归 0）
        let lit = if hover_n.val > 0 { i <= hover_n.val } else { i <= cur }
        if lit {
          p.set_fill_color(lit_c)
          star_path(p, cx, cy, size / 2.0 - 1.0)
          p.fill()
        } else {
          p.set_stroke_color(dim_c)
          p.set_line_width(1.0)
          star_path(p, cx, cy, size / 2.0 - 1.0)
          p.stroke()
        }
      }
      if self.focus_visible {
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.0)
        let fr = @theme.radius_ctrl()
        if fr > 0.0 {
          p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, fr)
          p.stroke()
        } else {
          p.stroke_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0)
        }
      }
    })
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press {
        return false
      }
      let cur = value.get()
      let setv = fn(v : Int32) -> Bool {
        value.set(v)
        on_change(v)
        true
      }
      let ks = ev.keysym
      if ks == @base.KS_RIGHT || ks == @base.KS_UP {
        setv((cur + 1).clamp(min=1, max=n))
      } else if ks == @base.KS_LEFT || ks == @base.KS_DOWN {
        setv((cur - 1).clamp(min=1, max=n))
      } else if ks == @base.KS_HOME {
        setv(1)
      } else if ks == @base.KS_END {
        setv(n)
      } else {
        false
      }
    })
    fold_style(
      w,
      @style.empty_style(),
      @style.style(color="primary", border_color="border"),
      class,
    )
    handle(w)
    w
  })
}

///|
/// 下拉候选行（EP 样式）：当前选中浅蓝底 + 主色字 + 右侧 ✓，悬停灰底。
/// 选中在**抬起**时触发（与浮层其它项同：按下被图层消费，抬起才派发）。
fn select_row(
  opt : String,
  selected : () -> Bool,
  on_pick : () -> Unit,
) -> @widget.Node {
  let font = @text.Font::new("", 13.0)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.node.set_width(@yoga.percent(100.0))
    w.node.set_height(@yoga.fixed(28.0))
    w.node.set_flex_shrink(0.0)
    w.cursor = @widget.CURSOR_HAND
    // 内置基调：常态文字 text_regular，悬停底 fill_hover（选中态见下方注释）
    @style.apply(
      w,
      @style.style(color="text_regular").hover(background_color="fill_hover"),
    )
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let act = selected()
      // 行高亮内缩 2px 走圆角（贴边会被浮层自身的圆角裁出直角缺口）
      let rad = @theme.radius_ctrl()
      if act {
        p.set_fill_color(@theme.theme_primary_light())
        p.fill_round_rect(2.0, 0.0, (r.w - 4.0).max(1.0), r.h, rad)
      } else if st.background_color is Some(_) {
        // 悬停底色来自 hover 桶（样式没给就不画底）
        p.set_fill_color(@style.color_of(st.background_color, ""))
        p.fill_round_rect(2.0, 0.0, (r.w - 4.0).max(1.0), r.h, rad)
      }
      let _ = @text.draw_box_at(
        p,
        8.0,
        0.0,
        (r.w - 26.0).max(1.0),
        r.h,
        opt,
        font,
        if act {
          @theme.theme_primary()
        } else {
          @style.color_of(st.color, @theme.theme_text_regular())
        },
        align=@text.Start,
        valign=@text.Center,
      )
      if act {
        // 矢量小勾（不依赖字体字形）
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.3)
        p.begin_path()
        p.move_to(r.w - 18.0, r.h / 2.0)
        p.line_to(r.w - 14.0, r.h / 2.0 + 4.0)
        p.line_to(r.w - 8.0, r.h / 2.0 - 4.0)
        p.stroke()
      }
    })
    w.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => true
        @widget.PointerKind::Up => {
          on_pick()
          false
        }
        _ => false
      }
    })
    w
  })
}

///|
/// 候选浮层：`n` 行 × 28 高 + 4×2 内边距，超过 300 高就套一层垂直滚动
/// （选项再多也不会顶出窗口）。`select_t` 与 `combo` 共用。
fn list_popup(
  rows : Array[@widget.Node],
  n : Int32,
  width : Double,
) -> @widget.Node {
  let want = n.to_double() * 28.0 + 8.0
  let list_h = if want > 300.0 { 300.0 } else { want }
  let st = ScrollState::new()
  overlay_pane([scroll_view(rows, st, width~, height=list_h)], width, list_h)
}

///|
/// 下拉选择（EP Select，全自绘）：字段点开候选列表（开在浮层图层上），悬停高亮、
/// 当前选中主色 + ✓，点选回填并收起；`clearable` 时字段悬停且有值显示 ✕，
/// 点它清空（`value` 置空串并回调 `on_change("")`）。
/// 列表超过 300 高时内部套一层垂直滚动（选项再多也不会顶出窗口）。
///
/// 两条口径：① 弹层是浮层图层上的自绘面板，「点外面收起」由图层负责，组件不
/// 自己跟踪；② 收起走「点外面 / 再点字段 / Esc」三条路。键盘口径：空格/回车/↓ 开层，
/// ↑/↓ 移高亮、回车/空格取高亮、Esc 收层（字段自动进 Tab 链，聚焦时描边转
/// 主题色，见 `setup_picker_field`）。
pub fn select(
  /// 给出候选项列表。
  options : Array[String],
  value : @base.Store[String],
  /// 值变化时回调。
  on_change~ : (String) -> Unit = fn(_s : String) -> Unit { () },
  clearable~ : Bool = false,
  /// 没输入时显示占位文字。
  placeholder~ : String = "",
  /// 定死宽度，0 = 按内容测量。
  width~ : Double = 200.0,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 允许直接输入（下拉同时当输入框）。
  editable~ : Bool = false,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  if editable {
    // §2 合并:`combo`(可输入)就是 select 的 editable 档,原实现整体复用
    // (labelled 参数没有透传通道,combo_impl 收显式 Option 形参)
    return combo_impl(
      options,
      value,
      on_change=Some(on_change),
      placeholder=Some(placeholder),
      width=Some(width),
      focus_id=Some(focus_id),
      handle=Some(handle),
    )
  }
  let opts = options
  let ph = placeholder
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    follow_store_at(w, value)
    watch_theme()
    w.kind = "ui-select"
    w.role = "select"
    w.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
      Some(("", value.get()))
    })
    // 表单槽（web 端）：下拉落原生 select（浏览器键盘 / 触屏 / 读屏白给），
    // 候选项经 options 带过去，值读写走同一个 Store + on_change 回调
    w.form = Some({
      kind: "select",
      placeholder: ph,
      read_only: false,
      options: opts,
      min: "",
      max: "",
      step: "",
      width: width.to_int().to_string() + "px",
      height: "",
      value_get: fn() -> String { value.get() },
      value_set: fn(v : String) -> Unit {
        value.set(v)
        on_change(v)
      },
    })
    let open_id : Ref[Int32] = Ref(0)
    let hi : Ref[Int32] = Ref(0)
    let shown : Ref[Array[String]] = Ref([])
    w.focus_id = auto_focus_id(focus_id)
    let close_pop = fn() -> Unit {
      if open_id.val != 0 {
        @widget.overlay_hide(open_id.val)
        open_id.val = 0
      }
    }
    let open_pop = fn() -> Unit {
      // 高亮先对到当前值所在行
      let cur = value.get()
      hi.val = 0
      for i = 0; i < opts.length(); i = i + 1 {
        if opts[i] == cur {
          hi.val = i
        }
      }
      shown.val = opts
      let rows : Array[@widget.Node] = []
      for i = 0; i < opts.length(); i = i + 1 {
        let opt = opts[i]
        rows.push(
          select_row(
            opt,
            // 选中✓跟当前值走；高亮行（浅底）跟 hi 走，两者共用同一视觉
            fn() -> Bool {
              value.get() == opt ||
              (hi.val < shown.val.length() && shown.val[hi.val] == opt)
            },
            fn() -> Unit {
              value.set(opt)
              on_change(opt)
              close_pop()
            },
          ),
        )
      }
      open_id.val = @widget.overlay_show_at(
        list_popup(rows, opts.length(), width),
        w.rect.x,
        w.rect.y + w.rect.h + 2.0,
        anchor=Some(w.rect),
      )
    }
    let pick_hi = fn() -> Unit {
      let n = shown.val.length()
      if n > 0 {
        let opt = shown.val[hi.val.clamp(min=0, max=n - 1)]
        value.set(opt)
        on_change(opt)
        close_pop()
      }
    }

    setup_picker_field(
      w,
      width,
      fn() -> String {
        let v = value.get()
        if v.length() > 0 {
          v
        } else {
          ph
        }
      },
      fn() -> Bool { value.get().length() > 0 },
      clearable,
      fn(local_x : Double) -> Unit {
        if clear_hit(local_x, width, clearable, value.get().length() > 0) {
          value.set("")
          on_change("")
          close_pop()
        } else if overlay_alive(open_id.val) {
          close_pop()
        } else {
          open_pop()
        }
      },
    )
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press {
        return false
      }
      let ks = ev.keysym
      if overlay_alive(open_id.val) {
        let n = shown.val.length()
        if ks == @base.KS_RETURN || ks == @base.KS_SPACE {
          pick_hi()
          true
        } else if ks == @base.KS_ESCAPE {
          close_pop()
          true
        } else if n > 0 && ks == @base.KS_DOWN {
          hi.val = (hi.val + 1) % n
          @widget.invalidate()
          true
        } else if n > 0 && ks == @base.KS_UP {
          hi.val = (hi.val + n - 1) % n
          @widget.invalidate()
          true
        } else {
          false
        }
      } else if ks == @base.KS_RETURN ||
        ks == @base.KS_SPACE ||
        ks == @base.KS_DOWN {
        open_pop()
        true
      } else {
        false
      }
    })
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}

///|
/// 取色器（EP ColorPicker 下拉形态）：触发字段（当前色块 + hex + 箭头）点开
/// 预设色板（每行 5 格，选中格主色描边 + 白勾），点色块写入 `value`（`#RRGGBB`）
/// 并收起。字段与弹层同 `select_t`：开在浮层图层上，点外面由图层收起。
/// 键盘口径：空格/回车/↓ 开层，←/→ 移一格、↑/↓ 移一行（夹在色板范围内），
/// 回车/空格取色、Esc 收层。
pub fn color_picker(
  value : @base.Store[String],
  colors~ : Array[String] = [
    "#2D68C4", "#2E9E5B", "#D9822B", "#D64550", "#6B7480", "#1E4FA3", "#3F6E9E",
    "#7A9E4E", "#B86E2B", "#9AA0A6", "#E8EAED", "#BDC1C6", "#4E5560", "#2A2F36",
    "#F5F7FA",
  ],
  on_change~ : (String) -> Unit = fn(_s : String) -> Unit { () },
  width~ : Double = 200.0,
  focus_id~ : Int32 = 0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let cs = colors
  let swatch = 26.0
  let cell_gap = 6.0
  let per_row = 5
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    follow_store_at(w, value)
    watch_theme()
    w.kind = "ui-color-picker"
    // 表单槽（web 端）：取色器落原生 input[type=color]，值读写走 Store +
    // on_change 回调（浏览器取色面板 / 吸管白给）
    w.form = Some({
      kind: "color",
      placeholder: "",
      read_only: false,
      options: [],
      min: "",
      max: "",
      step: "",
      width: width.to_int().to_string() + "px",
      height: "",
      value_get: fn() -> String { value.get() },
      value_set: fn(v : String) -> Unit {
        value.set(v)
        on_change(v)
      },
    })
    let open_id : Ref[Int32] = Ref(0)
    let hi : Ref[Int32] = Ref(0)
    w.focus_id = auto_focus_id(focus_id)
    let close_pop = fn() -> Unit {
      if open_id.val != 0 {
        @widget.overlay_hide(open_id.val)
        open_id.val = 0
      }
    }
    let open_pop = fn() -> Unit {
      // 高亮先对到当前色所在格
      let cur = value.get()
      hi.val = 0
      for i = 0; i < cs.length(); i = i + 1 {
        if cs[i] == cur {
          hi.val = i
        }
      }
      let rows : Array[@widget.Node] = []
      let mut line : Array[@widget.Node] = []
      for i = 0; i < cs.length(); i = i + 1 {
        let c = cs[i]
        line.push(
          color_swatch(
            c,
            swatch,
            cell_gap,
            fn() -> Bool {
              value.get() == c || (hi.val < cs.length() && cs[hi.val] == c)
            },
            fn() -> Unit {
              value.set(c)
              on_change(c)
              close_pop()
            },
          ),
        )
        if (i + 1) % per_row == 0 || i + 1 == cs.length() {
          rows.push(
            view(
              line,
              direction=@yoga.Row,
              height=swatch + cell_gap,
              align_items=@yoga.AlignItems::FlexStart,
            ),
          )
          line = []
        }
      }
      let rows_n = ((cs.length() + per_row - 1) / per_row).to_double()
      open_id.val = @widget.overlay_show_at(
        overlay_pane(
          [view(rows, direction=@yoga.Column, row_gap=0.0, padding=8.0)],
          per_row.to_double() * (swatch + cell_gap) + 16.0,
          16.0 + rows_n * (swatch + cell_gap),
        ),
        w.rect.x,
        w.rect.y + w.rect.h + 2.0,
        anchor=Some(w.rect),
      )
    }
    let pick_hi = fn() -> Unit {
      if cs.length() > 0 {
        let c = cs[hi.val.clamp(min=0, max=cs.length() - 1)]
        value.set(c)
        on_change(c)
        close_pop()
      }
    }

    setup_picker_field(
      w,
      width,
      fn() -> String { value.get() },
      fn() -> Bool { value.get().length() > 0 },
      false,
      fn(_local_x : Double) -> Unit {
        if overlay_alive(open_id.val) {
          close_pop()
        } else {
          open_pop()
        }
      },
    )
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press {
        return false
      }
      let ks = ev.keysym
      if overlay_alive(open_id.val) {
        let n = cs.length()
        if ks == @base.KS_RETURN || ks == @base.KS_SPACE {
          pick_hi()
          true
        } else if ks == @base.KS_ESCAPE {
          close_pop()
          true
        } else if n > 0 && ks == @base.KS_LEFT {
          hi.val = (hi.val - 1).clamp(min=0, max=n - 1)
          @widget.invalidate()
          true
        } else if n > 0 && ks == @base.KS_RIGHT {
          hi.val = (hi.val + 1).clamp(min=0, max=n - 1)
          @widget.invalidate()
          true
        } else if n > 0 && ks == @base.KS_UP {
          hi.val = (hi.val - per_row).clamp(min=0, max=n - 1)
          @widget.invalidate()
          true
        } else if n > 0 && ks == @base.KS_DOWN {
          hi.val = (hi.val + per_row).clamp(min=0, max=n - 1)
          @widget.invalidate()
          true
        } else {
          false
        }
      } else if ks == @base.KS_RETURN ||
        ks == @base.KS_SPACE ||
        ks == @base.KS_DOWN {
        open_pop()
        true
      } else {
        false
      }
    })
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}

///|
/// 色板一格：`size` 见方的色块 + 描边，选中时内圈主色 + 白勾。
fn color_swatch(
  c : String,
  size : Double,
  gap : Double,
  selected : () -> Bool,
  on_pick : () -> Unit,
) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.node.set_width(@yoga.fixed(size))
    w.node.set_height(@yoga.fixed(size))
    w.node.set_flex_shrink(0.0)
    w.cursor = @widget.CURSOR_HAND
    w.set_margin(right=gap)
    // 格子的色是数据不是样式，但仍走同一条槽：折成 background_color 供绘制期读
    @style.apply(w, @style.style(background_color=c))
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      p.set_fill_color(@style.color_of(st.background_color, c))
      p.fill_rect(0.0, 0.0, r.w, r.h)
      p.set_stroke_color(
        @style.color_of(st.border_color, @theme.theme_border()),
      )
      p.set_line_width(1.0)
      p.stroke_rect(0.0, 0.0, r.w, r.h)
      if selected() {
        p.set_stroke_color(@theme.theme_primary())
        p.stroke_rect(1.0, 1.0, r.w - 2.0, r.h - 2.0)
        p.set_stroke_color("#ffffff")
        p.set_line_width(1.4)
        p.begin_path()
        p.move_to(r.w / 2.0 - 5.0, r.h / 2.0)
        p.line_to(r.w / 2.0 - 1.0, r.h / 2.0 + 4.0)
        p.line_to(r.w / 2.0 + 6.0, r.h / 2.0 - 5.0)
        p.stroke()
      }
    })
    w.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => true
        @widget.PointerKind::Up => {
          on_pick()
          false
        }
        _ => false
      }
    })
    w
  })
}

///|
/// 可编辑下拉（EP Combobox 形态）：文本框 + 随输入过滤的候选浮层。
/// 打字即过滤并开层，↑/↓ 移动高亮、回车取高亮、Esc 收层，点候选行直接回填；
/// 编辑语义（选区/双击选词/undo/输入法）全在里面的 `input`，本组件只加「候选」这一层。
///
/// combo 全自绘：浮层开在浮层图层上，收层由图层负责。
fn combo_impl(
  options : Array[String],
  value : @base.Store[String],
  on_change~ : ((String) -> Unit)?,
  placeholder~ : String?,
  width~ : Double?,
  focus_id~ : Int32?,
  handle~ : ((@widget.Widget) -> Unit)?,
) -> @widget.Node {
  let on_change = on_change.unwrap_or(fn(_s : String) -> Unit { () })
  let placeholder = placeholder.unwrap_or("")
  let width = width.unwrap_or(200.0)
  let focus_id = focus_id.unwrap_or(0)
  let handle = handle.unwrap_or(default_handle)
  let opts = options
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    follow_store_at(w, value)
    watch_theme()
    w.kind = "ui-combo"
    let open_id : Ref[Int32] = Ref(0)
    let hi : Ref[Int32] = Ref(0)
    let shown : Ref[Array[String]] = Ref([])
    let close = fn() -> Unit {
      if open_id.val != 0 {
        @widget.overlay_hide(open_id.val)
        open_id.val = 0
      }
    }

    let filtered = fn() -> Array[String] {
      let t = value.get()
      let out : Array[String] = []
      if t.length() == 0 {
        for o in opts {
          out.push(o)
        }
      } else {
        for o in opts {
          if o.contains(t) {
            out.push(o)
          }
        }
      }
      out
    }
    let pick = fn(s : String) -> Unit {
      value.set(s)
      on_change(s)
      close()
    }
    let open = fn() -> Unit {
      let cand = filtered()
      if cand.length() == 0 {
        close()
        return
      }
      if hi.val >= cand.length() {
        hi.val = 0
      }
      let rows : Array[@widget.Node] = []
      for i = 0; i < cand.length(); i = i + 1 {
        let idx = i
        let text = cand[i]
        rows.push(
          select_row(text, fn() -> Bool { hi.val == idx }, fn() -> Unit {
            pick(text)
          }),
        )
      }
      shown.val = cand
      close()
      open_id.val = @widget.overlay_show_at(
        list_popup(rows, cand.length(), width),
        w.rect.x,
        w.rect.y + w.rect.h + 2.0,
        anchor=Some(w.rect),
      )
    }
    let accept = fn() -> Unit {
      let cand = shown.val
      if cand.length() > 0 {
        pick(cand[hi.val.clamp(min=0, max=cand.length() - 1)])
      }
    }

    let box = input(
      value,
      placeholder~,
      width~,
      focus_id~,
      on_change=fn(_t : String) -> Unit { open() },
      on_enter=accept,
    )
    let _ = box.mount_into(w)
    w.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        // 字段里的抬起（选完词、点完插入点）顺手把候选开出来：
        // 输入框自己消费了按下，这一击的抬起才冒泡到这里
        @widget.PointerKind::Up => {
          open()
          false
        }
        _ => false
      }
    })
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press || !overlay_alive(open_id.val) {
        return false
      }
      let n = shown.val.length()
      if ev.keysym == @base.KS_ESCAPE {
        close()
        true
      } else if n > 0 && ev.keysym == @base.KS_DOWN {
        hi.val = (hi.val + 1) % n
        @widget.invalidate()
        true
      } else if n > 0 && ev.keysym == @base.KS_UP {
        hi.val = (hi.val + n - 1) % n
        @widget.invalidate()
        true
      } else {
        false
      }
    })
    handle(w)
    w
  })
}
