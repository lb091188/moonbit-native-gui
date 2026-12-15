// 表单语义槽（web 交付端批 2）：native 自绘表单件向 DOM 映射暴露的
// 「值读写面 + 原生形态」。native 端不消费（自绘路径零影响）——web 端
// 据此产原生控件（input / checkbox / range…）并把用户输入经同一条
// Store 通道写回，两端组件逻辑不写两套。
//
// 口径：
// - `kind` 是**原生控件形态**（"text" / "password" / "checkbox" /
//   "range"…），由组件构造时按自身语义选——native 是什么件，web 就
//   落什么原生件；
// - `value_get` / `value_set` 是值的**唯一读写口**：web 的受控同步
//   （外部 Store 变化 → DOM value）与用户输入回写（DOM input 事件 →
//   Store）都走这对闭包，与 native 的 Editor/Store 同源，不建第二条。

///|
/// 表单语义槽：控件构造时写入，DOM 映射消费。
pub(all) struct FormSpec {
  /// 原生控件形态（input 的 type；checkbox / range 等由组件定）。
  kind : String
  /// 占位文本（无值时原生控件显示）。
  placeholder : String
  /// 原生控件是否只读（readonly 属性；可选中不可改）。
  read_only : Bool
  /// 读当前值（受控同步的「想要值」）。
  value_get : () -> String
  /// 写值回组件（用户输入经它落 Store——与 native 键入同一通道）。
  value_set : (String) -> Unit
}
