// 终端页：terminal 控件真机入口——三档着色样本、OSC/DCS 清洗样本、键入回显、
// 清空。模型 / ANSI / 绘制 / 输入四面已有 gui/ui 四个 wbtest 无头守护，本页
// 只开真机观感入口（验收面见 TODO「终端控件真机验收」）。

///|
/// 16 色档样本：SGR 30-37 基本色 + 90-97 亮色 + 40-47/100-107 背景档。
fn term_feed_16(term : @ui.Terminal) -> Unit {
  term.feed(
    "\u{1b}[1m\u{1b}[31m16 色档：粗体红字\u{1b}[0m  \u{1b}[32m绿 \u{1b}[33m黄 \u{1b}[34m蓝 \u{1b}[35m品红 \u{1b}[36m青\u{1b}[0m\n",
  )
  term.feed(
    "\u{1b}[91m亮红 \u{1b}[92m亮绿 \u{1b}[93m亮黄 \u{1b}[94m亮蓝 \u{1b}[0m\u{1b}[41m 红底 \u{1b}[0m\u{1b}[44m 蓝底 \u{1b}[0m\u{1b}[100m 亮灰底 \u{1b}[0m\n",
  )
}

///|
/// 256 色档样本：SGR 38;5;N 前景抽样 + 48;5;N 背景一档。
fn term_feed_256(term : @ui.Terminal) -> Unit {
  term.feed("256 色档（38;5;N 前景）：\n")
  let mut line = ""
  for n in [82, 118, 154, 190, 226] {
    line = line + "\u{1b}[38;5;\{n}m▉ \{n}\u{1b}[0m  "
  }
  term.feed(line + "\n")
  term.feed(
    "\u{1b}[38;5;208m橙 208\u{1b}[0m  \u{1b}[38;5;129m紫 129\u{1b}[0m  \u{1b}[48;5;236m 深灰底 236 \u{1b}[0m\n",
  )
}

///|
/// truecolor 档样本：SGR 38;2;R;G;B 前景渐变 + 48;2 背景档。
fn term_feed_true(term : @ui.Terminal) -> Unit {
  term.feed("truecolor 档（38;2;R;G;B）：\n")
  let mut line = ""
  for i in 0..<6 {
    let r = 30 + i * 40
    let b = 220 - i * 30
    line = line + "\u{1b}[38;2;\{r};60;\{b}m▉\u{1b}[0m"
  }
  term.feed(line + " 渐变前景\n")
  term.feed(
    "\u{1b}[38;2;255;140;0m橙字\u{1b}[0m \u{1b}[48;2;20;80;160m\u{1b}[37m 蓝底白字 \u{1b}[0m\n",
  )
}

///|
pub fn page_terminal(_app : @shared.App) -> @widget.Node {
  let term = @ui.Terminal::new(cols=88, rows=18, scrollback=1000)
  term.feed(
    "终端控件 demo：喂文本即用；拖选复制、滚轮回看缓冲。\n键入经 on_input 出口回显（回显接线由应用做，控件不本地回显）。\n\n",
  )
  @shared.page([
    @shared.section(
      "终端",
      "终端控件",
      "等宽网格 + ANSI 子集：三档着色 / OSC·DCS 清洗 / 回看缓冲 / 拖选 / 键入回显。",
      [
        @ui.row(
          [
            @ui.button("喂 16 色", on_click=fn() { term_feed_16(term) }),
            @ui.button("喂 256 色", on_click=fn() { term_feed_256(term) }),
            @ui.button("喂 truecolor", on_click=fn() { term_feed_true(term) }),
            @ui.button(
              "清洗样本",
              on_click=fn() {
                term.feed(
                  "OSC/DCS 清洗：\u{1b}]0;窗口标题\u{7}标题串不该出现\u{1b}P+q1234\u{1b}\\DCS 串也不该出现\u{1b}\\清洗后正常文本\n",
                )
              },
            ),
            @ui.button("清空", on_click=fn() { term.clear() }),
          ],
          column_gap=8.0,
        ),
        @ui.terminal(term, height=320.0, on_input=fn(s) {
          term.feed("回显> " + s)
        }),
      ],
    ),
  ])
}
