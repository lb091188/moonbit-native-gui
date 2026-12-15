// 组件基础样式单（批 1 面）：按 kind 选择器承载组件的**内置观感**。
// native 端这些值硬编码在绘制闭包与 yoga 直调里（按钮高度 = control_height、
// 内边距 12、文本行高、分隔线颜色…），web 端由这份样式单对齐——与
// style/tokens.mbt 的组件令牌同源维护，token 全走 var(--…)。
// 「浏览器形」放行：阴影 / 抗锯齿 / 惯性滚动条形态等由浏览器默认。

///|
/// 组件基础 CSS 文本（批 1 家族：容器 / 文本 / 按钮 / 分隔线 / 图标）。
pub fn base_component_css() -> String {
  let out = StringBuilder()
  // —— 通用底盘：页面底色随主题；盒模型统一 border-box（与自绘端「边框盒」
  // 口径一致——yoga 的 width 含 padding/border）
  out.write_string(
    "html,body{margin:0;padding:0;background:var(--bg_page);color:var(--text_regular);font-size:13px;}",
  )
  out.write_string("#natigui-frame, #natigui-frame *{box-sizing:border-box;}")
  out.write_string("button{font:inherit;color:inherit;}")
  // —— 容器缺省 display:flex：yoga 语义里节点缺省就是 flex 容器，CSS 缺省是
  // block——「布局缺省对齐 web」的缝隙在基础样式单收口（ui-col / ui-row 的
  // flex-direction 走各自内联样式，这里只补 display 档）
  out.write_string(
    ".ui-view,.ui-col,.ui-row,.ui-panel,.ui-card,.Window{display:flex;}",
  )
  out.write_string(".Window{flex-direction:column;align-items:stretch;}")
  out.write_string("span{display:block;}")
  // —— 文本件：块级段落缺省（wrap=true 的排版口径定案），行高随字号档
  out.write_string(".ui-text{white-space:pre-wrap;word-break:break-word;}")
  // —— 按钮：高度 / 内边距 / 收缩口径（native 直调 yoga 的同值）；焦点环交
  // :focus-visible（浏览器原生轮廓即焦点环样式，样式细节浏览器形放行）
  out.write_string(
    ".ui-button{height:var(--control_height);padding:0 12px;border:none;border-radius:var(--radius-2);display:flex;align-items:center;justify-content:center;flex-shrink:0;background:var(--fill_hover);color:var(--text_primary);}",
  )
  out.write_string(".ui-button:hover{filter:brightness(0.96);}")
  out.write_string(".ui-button:active{filter:brightness(0.92);}")
  // —— 分隔线：横线沿交叉轴撑满，色随描边 token（native on_draw 同源）
  out.write_string(
    ".ui-divider{background:var(--border);min-height:1px;width:100%;}",
  )
  // —— 图标：内联 SVG 尺寸语义（精灵块由构建期注入，运行时 <use> 引用）
  out.write_string(
    ".ui-icon{display:inline-flex;align-items:center;justify-content:center;}",
  )
  // —— 输入件（批 2 原生化后）：观感对齐 native（control_height 高、描边
  // 圆角、占位次要色、聚焦描边转主色——与 native 焦点指示同口径）
  out.write_string("input.ui-input{height:var(--control_height);padding:0 8px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);color:var(--text_primary);outline:none;font:inherit;}")
  out.write_string("input.ui-input:focus{border-color:var(--primary);}")
  out.write_string("input.ui-input::placeholder{color:var(--text_secondary);}")
  out.write_string("input.ui-input[readonly]{background:var(--fill_zebra);}")
  // —— 多行文本：原生 textarea（padding/描边/占位/聚焦与单行同一口径）
  out.write_string("textarea.ui-textarea{padding:4px 8px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);color:var(--text_primary);outline:none;font:inherit;resize:none;line-height:1.4;}")
  out.write_string("textarea.ui-textarea:focus{border-color:var(--primary);}")
  out.write_string("textarea.ui-textarea::placeholder{color:var(--text_secondary);}")
  out.write_string("textarea.ui-textarea[readonly]{background:var(--fill_zebra);}")
  // —— 复选框 / 开关：原生 checkbox（accent-color 跟主题主色），label 包装
  // 承担行内对齐与可点文案
  out.write_string("label.ui-checkbox{display:inline-flex;align-items:center;gap:6px;cursor:pointer;}")
  out.write_string("label.ui-checkbox > input[type=checkbox]{width:14px;height:14px;margin:0;accent-color:var(--primary);}")
  out.write_string("label.ui-checkbox > input[type=checkbox]:disabled{cursor:not-allowed;}")
  // 开关：checkbox 重画成 40×20 胶囊轨道 + 16 圆滑珠（与 native 直绘同尺寸）
  out.write_string("label.ui-switch{display:inline-flex;align-items:center;gap:6px;cursor:pointer;}")
  out.write_string("label.ui-switch > input[type=checkbox]{appearance:none;-webkit-appearance:none;width:40px;height:20px;margin:0;border-radius:10px;background:var(--border);position:relative;cursor:pointer;transition:background 0.15s;flex-shrink:0;}")
  out.write_string("label.ui-switch > input[type=checkbox]::after{content:'';position:absolute;top:2px;left:2px;width:16px;height:16px;border-radius:50%;background:#ffffff;transition:transform 0.15s;}")
  out.write_string("label.ui-switch > input[type=checkbox]:checked{background:var(--primary);}")
  out.write_string("label.ui-switch > input[type=checkbox]:checked::after{transform:translateX(20px);}")
  out.write_string("label.ui-switch > input[type=checkbox]:disabled{opacity:0.5;cursor:not-allowed;}")
  // —— 滑块：原生 input[type=range]（accent-color 跟主色，宽度由内联样式给）
  out.write_string("input.ui-slider[type=range],input.ui-rate[type=range]{height:var(--control_height);margin:0;accent-color:var(--primary);cursor:pointer;}")
  out.write_string("input.ui-slider[type=range]:disabled,input.ui-rate[type=range]:disabled{opacity:0.5;cursor:not-allowed;}")
  // —— 单选组：原生 radio + label 包装（与复选框同款行内对齐）
  out.write_string("label.ui-radio{display:inline-flex;align-items:center;gap:6px;cursor:pointer;min-height:20px;}")
  out.write_string("label.ui-radio > input[type=radio]{width:14px;height:14px;margin:0;accent-color:var(--primary);}")
  out.write_string("label.ui-radio > input[type=radio]:disabled{cursor:not-allowed;}")
  // —— 下拉选择：原生 select（描边/圆角/聚焦与输入件同口径）
  out.write_string("select.ui-select{height:var(--control_height);padding:0 8px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);color:var(--text_primary);outline:none;font:inherit;}")
  out.write_string("select.ui-select:focus{border-color:var(--primary);}")
  out.write_string("select.ui-select:disabled{opacity:0.5;cursor:not-allowed;}")
  // —— 取色器：原生 color（高同控件令牌，内边距收窄让色块铺开）
  out.write_string("input.ui-color-picker{height:var(--control_height);padding:2px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);cursor:pointer;}")
  out.write_string("input.ui-color-picker:focus{border-color:var(--primary);outline:none;}")
  // —— 日期选择：原生 date（形制同输入件）
  out.write_string("input.ui-date-picker{height:var(--control_height);padding:0 8px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);color:var(--text_primary);outline:none;font:inherit;}")
  out.write_string("input.ui-date-picker:focus{border-color:var(--primary);}")
  // —— 日期时间字段（区间选择器内的 date / time 子字段）：形制同输入件
  out.write_string("span.ui-date-range-picker{display:inline-flex;gap:4px;align-items:center;}")
  out.write_string("span.ui-date-range-picker > input{flex:1;min-width:0;height:var(--control_height);padding:0 4px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);color:var(--text_primary);outline:none;font:inherit;}")
  out.write_string("input.ui-time-field{height:var(--control_height);padding:0 6px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);color:var(--text_primary);outline:none;font:inherit;}")
  out.write_string("input.ui-time-field:focus{border-color:var(--primary);}")
  // —— 步进器：原生 input[type=number]（浏览器自带步进钮，形制同输入件）
  out.write_string("input.ui-stepper{height:var(--control_height);padding:0 6px;border:1px solid var(--border);border-radius:var(--radius-2);background:var(--bg_panel);color:var(--text_primary);outline:none;font:inherit;}")
  out.write_string("input.ui-stepper:focus{border-color:var(--primary);}")
  out.write_string(".ui-scroll{overflow:auto;}")
  out.write_string(".ui-split{overflow:hidden;}")
  out.to_string()
}
