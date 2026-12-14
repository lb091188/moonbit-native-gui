// web 端入口（mng dev web 将来生成的临时入口包同此形态）：
// 页面函数来自 hello 的 pages 包（与 native 端同一份生成码）。
fn main {
  let ok = @webshell.mount_page([@pages.hello()], title="你好，MoonBit（web）")
  if !ok {
    println("WEB-MOUNT-FAIL")
  }
}
