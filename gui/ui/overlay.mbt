// 浮层组件首批：气泡弹层 / 下拉菜单 / 悬浮提示。
//
// 三件都开在 `widget/overlay.mbt` 的图层上：整窗覆盖、空则不可见（不打扰内容
// 事件）、点浮层外收起最上面那层。浮层内容一律**临开临建、关掉即摘**（不进内容树、
// 不占位、也不需要隐藏态），这与「预建 + 显隐」的切换式组件是两条路：浮层是瞬时
// 的，重建成本换掉了一整族隐藏态与状态同步。
//
// `tooltip` 全自绘：悬停延时后开一层自绘气泡，观感吃主题，代价是自己管延时与收起。

///|
/// 浮层面板：面板底 + 描边 + 可选固定尺寸（0 = 按内容）。
fn overlay_pane(
  children : Array[@widget.Node],
  width : Double,
  height : Double,
  skin~ : @style.Style = @style.empty_style(),
) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-popover"
    watch_theme()
    w.node.set_flex_direction(@yoga.Column)
    if width > 0.0 {
      w.node.set_width(@yoga.fixed(width))
    }
    if height > 0.0 {
      w.node.set_height(@yoga.fixed(height))
    }
    @style.apply(
      w,
      @style.merge_all([
        @style.style(
          background_color="bg_panel",
          border_color="border",
          border_width=1.0,
        ),
        skin,
      ]),
    )
    w.on_pre_paint = Some(fn(self : @widget.Widget) -> Unit {
      let st_p = @style.style_for(self)
      let rad_p = @style.number_of(st_p.border_radius, @theme.radius_ctrl())
      self.clip_rounded = rad_p > 0.0
      self.style_clip_radius = rad_p
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let rad = @style.number_of(st.border_radius, @theme.radius_overlay())

      p.set_fill_color(
        @style.color_of(st.background_color, @theme.theme_bg_panel()),
      )
      if rad > 0.0 {
        p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
      } else {
        p.fill_rect(0.0, 0.0, r.w, r.h)
      }
      p.set_stroke_color(
        @style.color_of(st.border_color, @theme.theme_border()),
      )
      p.set_line_width(@style.number_of(st.border_width, 1.0))
      if rad > 0.0 {
        p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
        p.stroke()
      } else {
        p.stroke_rect(0.0, 0.0, r.w, r.h)
      }
    })
    @widget.mount_children(w, children)
    w
  })
}

///|
/// 浮层是否还开着（图层栈或原生档任一处有效即开着：点外部会被图层/失焦收起，
/// 句柄随之失效——组件因此不必自己跟踪「外面关掉了」这件事）。
fn overlay_alive(id : Int32) -> Bool {
  match @widget.overlay_rect_of(id) {
    Some(_) => true
    None => @widget.overlay_native_opened(id)
  }
}

///|
/// 气泡弹层（EP Popover）：点 trigger 在它下方弹出任意内容，再点一次收起；
/// 点浮层外由图层收起。width/height 传 0 表示按内容定尺寸。
pub fn popover(
  trigger : @widget.Node,
  content : @widget.Node,
  width~ : Double = 0.0,
  height~ : Double = 0.0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-dropdown"
    watch_theme()
    let open_id : Ref[Int32] = Ref(0)
    // trigger 自己仍在最前：它内部控件的事件先跑，抬起冒泡到这里才切换开合
    let _ = trigger.mount_into(w)
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Up => {
          // 开着时再点触发件通常到不了这里：那一击被图层消费掉（点浮层外收起）；
          // 这个分支兜底（程序化投递、或图层被撤掉的形态），免得句柄失效后打不开
          if overlay_alive(open_id.val) {
            @widget.overlay_hide(open_id.val)
            open_id.val = 0
          } else {
            open_id.val = @widget.overlay_show_at(
              overlay_pane([content], width, height, skin=paint_subset(class)),
              self.rect.x,
              self.rect.y + self.rect.h + 2.0,
              anchor=Some(self.rect),
            )
          }
          false
        }
        _ => false
      }
    })
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}

///|
/// 下拉菜单一行（28 高，悬停高亮；`"-"` 画成分隔线）。
/// `selected` 是键盘高亮（↑/↓ 移动的那行）：浅蓝底 + 主色字，与 select_row 同视觉。
fn menu_row(
  text : String,
  on_pick : () -> Unit,
  selected~ : () -> Bool = fn() -> Bool { false },
  skin~ : @style.Style = @style.empty_style(),
) -> @widget.Node {
  if text == "-" {
    return divider()
  }
  let font = @text.Font::new("", 13.0)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-menu-row"
    watch_theme()
    w.node.set_width(@yoga.percent(100.0))
    w.node.set_height(@yoga.fixed(28.0))
    w.cursor = @widget.CURSOR_HAND
    @style.apply(
      w,
      @style.merge_all([
        @style.style(color="text_regular").hover(background_color="fill_hover"),
        skin,
      ]),
    )
    w.on_pre_paint = Some(fn(self : @widget.Widget) -> Unit {
      let st_p = @style.style_for(self)
      let rad_p = @style.number_of(st_p.border_radius, @theme.radius_ctrl())
      self.clip_rounded = rad_p > 0.0
      self.style_clip_radius = rad_p
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let act = selected()
      // 行高亮内缩 2px 走圆角（与下拉候选行同口径，贴边会被浮层圆角裁出缺口）
      if act {
        p.set_fill_color(@theme.theme_primary_light())
        p.fill_round_rect(
          2.0,
          0.0,
          (r.w - 4.0).max(1.0),
          r.h,
          @theme.radius_ctrl(),
        )
      } else {
        // 悬停底来自 hover 桶：没给就是不铺底
        let bg = @style.color_of(st.background_color, "")
        if bg.length() > 0 {
          p.set_fill_color(bg)
          p.fill_round_rect(
            2.0,
            0.0,
            (r.w - 4.0).max(1.0),
            r.h,
            @theme.radius_ctrl(),
          )
        }
      }
      let _ = @text.draw_box_at(
        p,
        10.0,
        0.0,
        (r.w - 10.0).max(1.0),
        r.h,
        text,
        font,
        if act {
          @theme.theme_primary()
        } else {
          @style.color_of(st.color, @theme.theme_text_regular())
        },
        align=@text.Start,
        valign=@text.Center,
      )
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
/// 下拉菜单（EP Dropdown）：触发文字 + 下拉箭头，点开菜单项列表，悬停高亮，
/// 选中回调序号并收起。键盘口径：空格/回车/↓ 开菜单，↑/↓ 移高亮（分隔线跳过）、
/// 回车/空格取高亮、Esc 收起；触发件自动进 Tab 链，聚焦时描边转主题色。
pub fn dropdown(
  trigger : String,
  items : Array[String],
  on_select~ : (Int32) -> Unit = fn(_i : Int32) -> Unit { () },
  width~ : Double = 150.0,
  focus_id~ : Int32 = 0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let font = @text.Font::new("", 13.0)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-dropdown"
    watch_theme()
    let tw = text_width(trigger, font)
    w.node.set_width(@yoga.fixed(tw + 40.0))
    w.node.set_height(@yoga.fixed(30.0))
    w.cursor = @widget.CURSOR_HAND
    w.focus_id = auto_focus_id(focus_id)
    let open_id : Ref[Int32] = Ref(0)
    let hi : Ref[Int32] = Ref(0)
    // 可选中的行号（分隔线 "-" 不占高亮位）：picks 里存的是 items 下标
    let picks : Ref[Array[Int32]] = Ref([])
    let close_pop = fn() -> Unit {
      if open_id.val != 0 {
        @widget.overlay_hide(open_id.val)
        open_id.val = 0
      }
    }
    let open_pop = fn() -> Unit {
      hi.val = 0
      let rows : Array[@widget.Node] = []
      let pick_rows : Array[Int32] = []
      for i = 0; i < items.length(); i = i + 1 {
        if items[i] == "-" {
          rows.push(divider())
          continue
        }
        let idx = i
        let row_idx = pick_rows.length()
        pick_rows.push(idx)
        rows.push(
          menu_row(
            items[idx],
            fn() -> Unit {
              close_pop()
              on_select(idx)
            },
            selected=fn() -> Bool {
              overlay_alive(open_id.val) && hi.val == row_idx
            },
            skin=paint_subset(class),
          ),
        )
      }
      picks.val = pick_rows
      open_id.val = @widget.overlay_show_at(
        overlay_pane(rows, width, 0.0, skin=paint_subset(class)),
        w.rect.x,
        w.rect.y + w.rect.h + 2.0,
        anchor=Some(w.rect),
      )
    }
    // 内置皮肤进槽（基块=常态、hover 桶=悬停底），class 的属性后落即覆盖
    @style.apply(
      w,
      @style.merge_all([
        @style.style(
          color="text_regular",
          background_color="bg_panel",
          border_color="border",
          border_width=1.0,
          border_radius=@theme.radius_ctrl(),
        ).hover(background_color="fill_hover"),
        @style.merge_all(class),
      ]),
    )
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let rad = @style.number_of(st.border_radius, @theme.radius_ctrl())

      p.set_fill_color(
        @style.color_of(st.background_color, @theme.theme_bg_panel()),
      )
      p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
      p.set_stroke_color(
        @style.color_of(st.border_color, @theme.theme_border()),
      )
      p.set_line_width(@style.number_of(st.border_width, 1.0))
      if rad > 0.0 {
        p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
        p.stroke()
      } else {
        p.stroke_rect(0.0, 0.0, r.w, r.h)
      }
      if self.focus_visible {
        p.set_stroke_color(@theme.theme_primary())
        if rad > 0.0 {
          p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
        } else {
          p.stroke_rect(0.0, 0.0, r.w, r.h)
        }
        p.stroke()
      }
      let _ = @text.draw_box_at(
        p,
        10.0,
        0.0,
        (r.w - 30.0).max(1.0),
        r.h,
        trigger,
        font,
        @style.color_of(st.color, @theme.theme_text_regular()),
        align=@text.Start,
        valign=@text.Center,
      )
      // 下拉箭头：展开朝上、收起朝下
      fold_arrow(
        p,
        r.w - 14.0,
        r.h / 2.0,
        4.0,
        overlay_alive(open_id.val),
        @theme.theme_text_secondary(),
      )
    })
    w.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => true
        @widget.PointerKind::Up => {
          if overlay_alive(open_id.val) {
            close_pop()
          } else {
            open_pop()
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
      let ks = ev.keysym
      if overlay_alive(open_id.val) {
        let n = picks.val.length()
        if ks == @base.KS_ESCAPE {
          close_pop()
          true
        } else if n > 0 && (ks == @base.KS_RETURN || ks == @base.KS_SPACE) {
          let idx = picks.val[hi.val.clamp(min=0, max=n - 1)]
          close_pop()
          on_select(idx)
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
/// 提示气泡（实底白字的圆角小条）。
fn tooltip_pane(
  tip : String,
  font : @text.Font,
  skin~ : @style.Style = @style.empty_style(),
) -> @widget.Node {
  let text_w = text_width(tip, font)
  @widget.node_of_new(fn(pane_w : @widget.Widget) -> @widget.Widget {
    pane_w.kind = "ui-tooltip"
    watch_theme()
    pane_w.node.set_height(@yoga.fixed(24.0))
    pane_w.node.set_width(@yoga.fixed(text_w + 16.0))
    // 内置变体类：深底气泡字色取 bg_page（深浅两档自动反转，深档不再白字隐形），
    // 深色档另加描边；瞬态浮层构造期解析一次即可，skin 仍压在其上
    @style.install_builtin_classes()
    @style.apply(
      pane_w,
      @style.merge_all([
        @style.resolve_with_variant(
          ["tooltip", "tooltip-dark:dark"],
          @theme.theme_is_dark(),
        ),
        skin,
      ]),
    )
    pane_w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      p.set_fill_color(
        @style.color_of(st.background_color, @theme.theme_text_primary()),
      )
      fill_round_rect(
        p,
        0.0,
        0.0,
        r.w,
        r.h,
        @style.number_of(st.border_radius, @theme.radius_ctrl()),
      )
      let _ = @text.draw_box_at(
        p,
        0.0,
        0.0,
        r.w,
        r.h,
        tip,
        font,
        @style.color_of(st.color, "#ffffff"),
        align=@text.Center,
        valign=@text.Center,
      )
    })
    pane_w
  })
}

///|
/// 悬浮提示（EP Tooltip）：指针停在内容上 `delay_ms` 毫秒后在它下方开一层气泡，
/// 指针离开即收（延时未到就离开则不出现）。
///
/// 悬停走宿主的 `on_hover_change` 而不是「等子控件的移动事件冒泡上来」：子控件
/// 可能自己消费移动（按钮就是这样，`Move => !is_off()`），包在外面的组件就再也
/// 收不到通知；宿主维护的悬停态带父链语义（与 CSS `:hover` 同义），包住谁都成立。
pub fn tooltip(
  content : @widget.Node,
  tip : String,
  delay_ms~ : Int32 = 500,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let font = @text.Font::new("", 12.0)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-tooltip"
    watch_theme()
    let tip_id : Ref[Int32] = Ref(0)
    let timer : Ref[Int32] = Ref(0)
    let _ = content.mount_into(w)
    w.on_hover_change = Some(fn(self : @widget.Widget, on : Bool) -> Unit {
      if on {
        if timer.val == 0 && tip_id.val == 0 {
          // 锚点先算好再排延时：定时回调不捕获本控件（自捕获是引用环）
          let anchor = self.rect
          let ax = anchor.x
          let ay = anchor.y + anchor.h + 4.0
          timer.val = @shell.set_timeout(delay_ms, fn() {
            timer.val = 0
            tip_id.val = @widget.overlay_show_at(
              tooltip_pane(tip, font, skin=paint_subset(class)),
              ax,
              ay,
              // 轻提示不是模态：点外放行，让概率命中穿到页面控件。用模态档
              // （缺省 true）时，气泡所在图层满窗参与命中，指针在锚点上微动
              // 就会命中图层自身 → 锚点 hover 变 false → 收起 → 再开，反复
              // 闪（真机「按钮内移动不断触发悬浮提示」）。
              dismiss_on_outside=false,
              anchor=Some(anchor),
            )
          })
        }
      } else {
        if timer.val != 0 {
          @shell.clear_timeout(timer.val)
          timer.val = 0
        }
        if tip_id.val != 0 {
          @widget.overlay_hide(tip_id.val)
          tip_id.val = 0
        }
      }
    })
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}

///|
/// 对话框（EP Dialog）：`visible` 驱动弹/收；标题栏（标题 + `✕`）+ 内容区 +
/// 底部按钮区（取消 / 确定，文案传空串隐藏该按钮）。三个出口都会先收起再回调。
/// 遮罩铺满窗口并吃掉点击（视觉模态；`close_on_mask=true` 时点遮罩空白处收起）。
///
/// 遮罩开在**浮层图层**上：对话框天然要压过所有内容与其它浮层，图层正是这个
/// 语义，也不需要常驻一棵隐藏树。
pub fn dialog(
  visible : @base.Store[Bool],
  title : String,
  children : Array[@widget.Node],
  confirm_text~ : String = @i18n.t_or("gui.ui.dialog.confirm", "确定"),
  cancel_text~ : String = @i18n.t_or("gui.ui.dialog.cancel", "取消"),
  on_confirm~ : () -> Unit = fn() -> Unit { () },
  on_cancel~ : () -> Unit = fn() -> Unit { () },
  close_on_mask~ : Bool = false,
  width~ : Double = 420.0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  // 用显式 mount 而不是 `node_of_new`：后者的 finish 在**构造期**就跑
  // （`node_of_new` = `node_of(finish(Widget::new()))`），而「按 Store 立刻开层」
  // 需要浮层宿主已经就位——宿主是 WindowHost 建窗时装的，挂载期调用才稳。
  {
    mount: fn(parent : @widget.Widget) -> @widget.Widget {
      let anchor = @widget.Widget::new()
      watch_theme()
      anchor.kind = "ui-dialog"
      // 锚点自己是个 0 尺寸占位：对话框的可见性只由 Store 驱动
      anchor.node.set_height(@yoga.fixed(0.0))
      let open_id : Ref[Int32] = Ref(0)
      // 底钮的焦点号（进树即在焦点链里）与开框前的焦点（收框时还回去）
      let btn_ids : Array[Int32] = []
      let prev_focus : Ref[Int32] = Ref(0)
      let title_font = @text.Font::new("", 16.0, weight=@text.SemiBold)
      let btn_font = @text.Font::new("", 14.0)
      let close = fn(v : Bool) -> Unit { visible.set(v) }
      let teardown_open = fn() -> Unit {
        if open_id.val != 0 {
          @widget.overlay_hide(open_id.val)
          open_id.val = 0
        }
        if btn_ids.length() > 0 {
          match @widget.host_active() {
            Some(a) => {
              for id in btn_ids {
                a.focus.unregister(id)
              }
              if prev_focus.val > 0 {
                let _ = a.focus.focus(prev_focus.val)
              }
            }
            None => ()
          }
        }
      }
      let open = fn() -> Unit {
        if open_id.val != 0 {
          return
        }
        let panel_w = width
        // 面板：主题面板底 + 描边 + 标题栏/内容/按钮三区
        let panel : @widget.Widget = @widget.Widget::new()
        let panel_node = @widget.node_of(panel)
        let scrim = @widget.node_of_new(fn(
          s : @widget.Widget,
        ) -> @widget.Widget {
          watch_theme()
          // 铺满「铺满窗口的包裹层」：宽度靠内部对齐撑不可靠（内容可能更宽），
          // 显式 100% 才保证遮罩确实盖住整窗
          s.node.set_width(@yoga.percent(100.0))
          s.node.set_height(@yoga.percent(100.0))
          s.node.set_justify_content(@yoga.JustifyContent::Center)
          s.node.set_align_items(@yoga.AlignItems::Center)
          // 遮罩自己吃下按下：视觉模态（点击不穿透到内容）
          s.on_pointer = Some(fn(
            self : @widget.Widget,
            ev : @widget.PointerEvent,
          ) -> Bool {
            match ev.kind {
              @widget.PointerKind::Down => true
              @widget.PointerKind::Up => {
                let ax = ev.x + self.rect.x
                let ay = ev.y + self.rect.y
                if !panel.rect.contains(ax, ay) && close_on_mask {
                  close(false)
                }
                false
              }
              _ => false
            }
          })
          s.on_draw = Some(fn(
            _s : @widget.Widget,
            p : @render.Painter,
            r : @base.Rect,
          ) -> Unit {
            // 半透明黑罩（EP 同款 rgba(0,0,0,.5)）：内容面板之外先压一层暗底
            p.set_fill_color("#000000")
            p.set_global_alpha(0.5)
            p.fill_rect(0.0, 0.0, r.w, r.h)
            p.set_global_alpha(1.0)
          })
          let _ = panel_node.mount_into(s)
          s
        })
        // 面板内容
        let title_bar = @widget.Widget::new()
        title_bar.node.set_flex_direction(@yoga.Row)
        title_bar.node.set_height(@yoga.fixed(40.0))
        title_bar.node.set_align_items(@yoga.AlignItems::Center)
        title_bar.set_padding(left=12.0)
        @style.apply(
          title_bar,
          @style.merge_all([
            @style.style(color="text_primary"),
            paint_subset(class),
          ]),
        )
        title_bar.on_draw = Some(fn(
          self : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          let st = @style.style_for(self)
          let _ = @text.draw_box_at(
            p,
            12.0,
            0.0,
            (r.w - 44.0).max(1.0),
            r.h,
            title,
            title_font,
            @style.color_of(st.color, @theme.theme_text_primary()),
            align=@text.Start,
            valign=@text.Center,
          )
        })
        let close_btn = @widget.Widget::new()
        close_btn.node.set_position(@yoga.Absolute)
        close_btn.node.set_top(@yoga.fixed(8.0))
        close_btn.node.set_right(@yoga.fixed(8.0))
        close_btn.node.set_width(@yoga.fixed(24.0))
        close_btn.node.set_height(@yoga.fixed(24.0))
        close_btn.cursor = @widget.CURSOR_HAND
        @style.apply(
          close_btn,
          @style.merge_all([
            @style.style(
              color="text_secondary",
              border_radius=@theme.radius_ctrl(),
            ).hover(background_color="fill_hover"),
            paint_subset(class),
          ]),
        )
        close_btn.on_draw = Some(fn(
          self : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          let st = @style.style_for(self)
          let bg = @style.color_of(st.background_color, "")
          if bg.length() > 0 {
            p.set_fill_color(bg)
            fill_round_rect(
              p,
              0.0,
              0.0,
              r.w,
              r.h,
              @style.number_of(st.border_radius, @theme.radius_ctrl()),
            )
          }
          p.set_stroke_color(
            @style.color_of(st.color, @theme.theme_text_secondary()),
          )
          p.set_line_width(1.4)
          p.begin_path()
          p.move_to(8.0, 8.0)
          p.line_to(r.w - 8.0, r.h - 8.0)
          p.move_to(r.w - 8.0, 8.0)
          p.line_to(8.0, r.h - 8.0)
          p.stroke()
        })
        close_btn.on_pointer = Some(fn(
          _s : @widget.Widget,
          ev : @widget.PointerEvent,
        ) -> Bool {
          match ev.kind {
            @widget.PointerKind::Down => true
            @widget.PointerKind::Up => {
              close(false)
              false
            }
            _ => false
          }
        })
        let body = @widget.Widget::new()
        body.node.set_flex_direction(@yoga.Column)
        body.node.set_width(@yoga.percent(100.0))
        // 四边留空 + 相邻内容间一档呼吸位：正文不顶标题栏/底栏，输入类内容不贴缘
        body.node.set_gap(0.0, 10.0)
        body.set_padding(left=16.0, right=16.0, top=8.0, bottom=8.0)
        @widget.mount_children(body, children)
        let footer = @widget.Widget::new()
        footer.node.set_flex_direction(@yoga.Row)
        footer.node.set_height(@yoga.fixed(44.0))
        footer.node.set_justify_content(@yoga.JustifyContent::FlexEnd)
        footer.node.set_align_items(@yoga.AlignItems::Center)
        footer.node.set_gap(0.0, 8.0)
        footer.set_padding(right=12.0)
        fn footer_btn(text : String, primary : Bool, act : () -> Unit) -> Unit {
          if text.length() == 0 {
            return
          }
          let b = @widget.Widget::new()
          b.node.set_width(@yoga.fixed(text_width(text, btn_font) + 28.0))
          b.node.set_height(@yoga.fixed(28.0))
          b.cursor = @widget.CURSOR_HAND
          // 底钮进焦点链：弹框开着时链只收这一层（`WindowHost::sync_focus`），Tab 在钮间走
          b.focus_id = auto_focus_id(0)
          btn_ids.push(b.focus_id)
          // 两档皮肤都折进槽：主档 常态 primary / 悬停 primary_hover，
          // 次档 常态 bg_panel / 悬停 fill_hover（悬停分支由 hover 桶承担）
          let skin = if primary {
            @style.style(
              color="#ffffff",
              background_color="primary",
              border_color="border",
              border_width=1.0,
              border_radius=@theme.radius_ctrl(),
            ).hover(background_color="primary_hover")
          } else {
            @style.style(
              color="text_regular",
              background_color="bg_panel",
              border_color="border",
              border_width=1.0,
              border_radius=@theme.radius_ctrl(),
            ).hover(background_color="fill_hover")
          }
          @style.apply(b, @style.merge_all([skin, paint_subset(class)]))
          b.on_draw = Some(fn(
            self : @widget.Widget,
            p : @render.Painter,
            r : @base.Rect,
          ) -> Unit {
            let st = @style.style_for(self)
            p.set_fill_color(
              @style.color_of(
                st.background_color,
                if primary {
                  @theme.theme_primary()
                } else {
                  @theme.theme_bg_panel()
                },
              ),
            )
            fill_round_rect(
              p,
              0.0,
              0.0,
              r.w,
              r.h,
              @style.number_of(st.border_radius, @theme.radius_ctrl()),
            )
            p.set_stroke_color(
              @style.color_of(st.border_color, @theme.theme_border()),
            )
            p.set_line_width(@style.number_of(st.border_width, 1.0))
            p.stroke_round_rect(
              0.0,
              0.0,
              r.w,
              r.h,
              @style.number_of(st.border_radius, @theme.radius_ctrl()),
            )
            let _ = @text.draw_box_at(
              p,
              0.0,
              0.0,
              r.w,
              r.h,
              text,
              btn_font,
              @style.color_of(
                st.color,
                if primary {
                  "#ffffff"
                } else {
                  @theme.theme_text_regular()
                },
              ),
              align=@text.Center,
              valign=@text.Center,
            )
            if self.focus_visible {
              // 焦点环（与消息框底钮同口径）：主色实底上用白环，主题色环压在上面不可见
              p.set_stroke_color(
                if primary {
                  "#ffffff"
                } else {
                  @theme.theme_primary()
                },
              )
              p.set_line_width(1.0)
              p.stroke_rect(1.0, 1.0, r.w - 2.0, r.h - 2.0)
            }
          })
          b.on_pointer = Some(fn(
            _s : @widget.Widget,
            ev : @widget.PointerEvent,
          ) -> Bool {
            match ev.kind {
              @widget.PointerKind::Down => true
              @widget.PointerKind::Up => {
                close(false)
                act()
                false
              }
              _ => false
            }
          })
          b.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
            if !ev.press {
              return false
            }
            if ev.keysym == @base.KS_SPACE || ev.keysym == @base.KS_RETURN {
              close(false)
              act()
              true
            } else {
              false
            }
          })
          footer.append_child(b)
        }

        footer_btn(cancel_text, false, on_cancel)
        footer_btn(confirm_text, true, on_confirm)
        panel.node.set_flex_direction(@yoga.Column)
        panel.node.set_width(@yoga.fixed(panel_w))
        panel.set_padding_all(0.0)
        @style.apply(
          panel,
          @style.merge_all([
            @style.style(
              background_color="bg_panel",
              border_color="border",
              border_width=1.0,
              border_radius=@theme.radius_card(),
            ),
            paint_subset(class),
          ]),
        )
        panel.on_draw = Some(fn(
          self : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          let st = @style.style_for(self)
          p.set_fill_color(
            @style.color_of(st.background_color, @theme.theme_bg_panel()),
          )
          fill_round_rect(
            p,
            0.0,
            0.0,
            r.w,
            r.h,
            @style.number_of(st.border_radius, @theme.radius_card()),
          )
          p.set_stroke_color(
            @style.color_of(st.border_color, @theme.theme_border()),
          )
          p.set_line_width(@style.number_of(st.border_width, 1.0))
          p.stroke_round_rect(
            0.0,
            0.0,
            r.w,
            r.h,
            @style.number_of(st.border_radius, @theme.radius_card()),
          )
        })
        panel.append_child(title_bar)
        panel.append_child(close_btn)
        panel.append_child(body)
        panel.append_child(footer)
        open_id.val = @widget.overlay_show_full(scrim)
        // 开框即把焦点交给第一个底钮（默认是取消位，与消息框「第一个钮=默认」同
        // 口径由调用方的按钮顺序决定）；收框还回开框前的那个焦点
        match @widget.host_active() {
          Some(a) => {
            match a.focus.current() {
              Some(p) => prev_focus.val = p
              None => prev_focus.val = 0
            }
            if btn_ids.length() > 0 {
              for id in btn_ids {
                let _ = a.focus.register(id)
              }
              let _ = a.focus.focus(btn_ids[0])
            }
          }
          None => ()
        }
        handle(anchor)
      }

      // Store 驱动：为真开一层、为假收掉（开着时被图层收起也要同步回 Store）
      let sig = visible.signal()
      let sid = sig.subscribe(fn(v : Bool) -> Unit {
        if v {
          open()
        } else {
          teardown_open()
        }
      })
      @base.sub_bag_register(fn() { sig.remove(sid) })
      if visible.get() {
        open()
      }
      parent.append_child(anchor)
      fold_style(anchor, @style.empty_style(), @style.empty_style(), class)
      anchor
    },
  }
}

///|
/// 轻提示整组的左边界（窗口坐标）：按窗口宽居中，组宽不窄于窗口时钳到 0。
fn toast_left(win_w : Double, group_w : Double) -> Double {
  ((win_w - group_w) / 2.0).max(0.0)
}

///|
/// 轻提示：返回推送函数 `push(text, t)`，每条 `duration_ms` 后自动移除，多条自上而下
/// 堆叠（整组居中显示在窗口顶部）。
///
/// 这条带子开在**浮层图层**上（第一条推送时才开、最后一条撤下就收），提示永远
/// 压在对话框与其它浮层之上，页面里不必常驻一棵空树，入口也只剩一个函数。
/// 没有浮层宿主时是空操作。
///
/// 浮层按**内容尺寸**开（`overlay_show_at`，整组按窗口宽居中），不走 `overlay_show_full`：
/// 后者在「所在窗有原生子件（网页区）」那一档会开一扇**铺满内容区**的真窗口，
/// 而那扇窗的根自带页面底色 —— 轻提示于是变成一整块盖住窗口的板（看着像遮罩）。
/// 轻提示没有「点外收起」语义，也不需要占住整窗。
pub fn toast_layer(
  duration_ms~ : Int32 = 2600,
) -> (String, SemanticType) -> Unit {
  let strip : Ref[@widget.Widget?] = Ref(None)
  let open_id : Ref[Int32] = Ref(0)
  let alive : Ref[Int32] = Ref(0)
  let widest : Ref[Double] = Ref(0.0)
  let font = @text.Font::new("", 13.0)
  // 列 + 交叉轴居中：宽度自然等于最宽那一条，浮层也就只开那么大
  let strip_w = @widget.Widget::new()
  strip_w.node.set_flex_direction(@yoga.Column)
  strip_w.node.set_align_items(@yoga.AlignItems::Center)
  strip_w.set_padding(top=8.0)
  strip.val = Some(strip_w)
  // 窗口内容区宽（居中摆位用）；取不到宿主给 0（摆位退回左上）
  let win_w = fn() -> Double {
    match @widget.host_active() {
      Some(a) => {
        let (w, _h) = a.window().size()
        w.to_double()
      }
      None => 0.0
    }
  }
  let push : (String, SemanticType) -> Unit = fn(
    text : String,
    t : SemanticType,
  ) -> Unit {
    match strip.val {
      None => ()
      Some(c) => {
        let bw = text_width(text, font) + 46.0
        if open_id.val == 0 {
          widest.val = bw
          // dismiss_on_outside=false：轻提示没有「点外收起」语义——图层的默认
          // 行为（点浮层外吞掉这一击并收起最上层）会把在屏那两秒的点击全吃掉，
          // 提示还被这一击误收（2026-10-15 真机反馈）；放行后点击穿到页面控件
          open_id.val = @widget.overlay_show_at(
            @widget.node_of(c),
            toast_left(win_w(), bw),
            0.0,
            dismiss_on_outside=false,
          )
        } else if bw > widest.val {
          // 新条更宽：整组还是居中，按新宽重摆包裹层
          widest.val = bw
          let _ = @widget.overlay_set_pos(
            open_id.val,
            toast_left(win_w(), bw),
            0.0,
          )
        }
        let bar = @widget.Widget::new()
        bar.node.set_width(@yoga.fixed(bw))
        bar.node.set_height(@yoga.fixed(34.0))
        bar.set_margin(bottom=8.0)
        bar.on_draw = Some(fn(
          _s : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          p.set_fill_color(@theme.theme_bg_panel())
          let rad = @theme.radius_ctrl()
          if rad > 0.0 {
            fill_round_rect(p, 0.0, 0.0, r.w, r.h, rad)
          } else {
            p.fill_rect(0.0, 0.0, r.w, r.h)
          }
          p.set_stroke_color(@theme.theme_border())
          p.set_line_width(1.0)
          if rad > 0.0 {
            p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
            p.stroke()
          } else {
            p.stroke_rect(0.0, 0.0, r.w, r.h)
          }
          let kind : @icons.IconKind = match t {
            Primary | Info => @icons.IconKind::InfoCircleFill
            Success => @icons.IconKind::CheckCircleFill
            Warning => @icons.IconKind::WarningCircleFill
            Danger => @icons.IconKind::CloseCircleFill
          }
          @icons.draw_icon(p, kind, 18.0, r.h / 2.0, 7.0, type_color(t))
          let _ = @text.draw_box_at(
            p,
            30.0,
            0.0,
            (r.w - 42.0).max(1.0),
            r.h,
            text,
            font,
            @theme.theme_text_regular(),
            align=@text.Start,
            valign=@text.Center,
          )
        })
        c.append_child(bar)
        alive.val = alive.val + 1
        @widget.invalidate()
        let _ = @shell.set_timeout(duration_ms, fn() {
          let _ = c.remove_child(bar)
          alive.val = alive.val - 1
          if alive.val <= 0 && open_id.val != 0 {
            @widget.overlay_hide(open_id.val)
            open_id.val = 0
          }
          @widget.invalidate()
        })
      }
    }
  }
  push
}

///|
/// 右键上下文菜单：给任意节点包一层，右键（`button == 3`）在指针处开自绘菜单，
/// `items` 是 (文案, 回调)，文案 `"-"` 画分隔线。
///
/// 右键走「祖先优先」派发（见 `widget/widget.mbt` 的 `dispatch_on_path`）：
/// 上下文菜单是容器级能力，包在内层控件外面要能先拿到它——否则包住按钮时按钮
/// 先把按下吃掉，菜单永远弹不出来。
///
/// 右键菜单是开在浮层图层上的自绘面板，位置按事件里的窗口坐标（指针事件本来就
/// 带窗口坐标，不必绕屏幕坐标）。
pub fn context_menu_for(
  content : @widget.Node,
  items : Array[(String, () -> Unit)],
  width~ : Double = 150.0,
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-context-menu"
    watch_theme()
    let _ = content.mount_into(w)
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down =>
          if ev.button != 3 {
            false
          } else {
            let rows : Array[@widget.Node] = []
            for i = 0; i < items.length(); i = i + 1 {
              let input = items[i]
              rows.push(
                menu_row(input.0, fn() -> Unit {
                  @widget.overlay_hide_top()
                  (input.1)()
                }),
              )
            }
            let _ = @widget.overlay_show_at(
              overlay_pane(rows, width, 0.0),
              self.rect.x + ev.x,
              self.rect.y + ev.y,
            )
            true
          }
        @widget.PointerKind::Up => ev.button == 3
        _ => false
      }
    })
    handle(w)
    w
  })
}
