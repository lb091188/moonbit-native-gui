// web_probe/core_check:月兔 core 在三目标(native / js / wasm-gc)的覆盖度检查。
// 不 import 仓库任何模块(零 gui 依赖)——依赖树只有 moonbitlang/core,
// 保证 js / wasm-gc 目标构建不被 native FFI 拖死。
//
// 读数口径:每项检查打印 `PASS <名>` 或 `FAIL <名>: <差>`;末行 `CORE-CHECK done pass=N fail=M`。
// 跑法:
//   moon run experiment/web_probe/core_check                    # native 基线
//   moon run experiment/web_probe/core_check --target js        # node 跑
//   moon build experiment/web_probe/core_check --target wasm-gc # 产物形态另查

// 结构体与方法(组件语义的代用形态)——类型必须顶层
#derive(Debug)
struct Node {
  tag : String
  mut text : String
}

///|
fn check(fn_name : String, ok : Bool, p : Int, f : Int, detail~ : String = "") -> (Int, Int) {
  if ok {
    println("PASS " + fn_name)
    (p + 1, f)
  } else {
    println("FAIL " + fn_name + ": " + detail)
    (p, f + 1)
  }
}

///|
fn run_checks() -> (Int, Int) raise {
  let mut p = 0
  let mut f = 0
  // 1. 字符串:中英 emoji 拼接
  let s = "你好,月兔 🐰 " + "native-gui"
  let (np, nf) = check("string.concat", s == "你好,月兔 🐰 native-gui", p, f)
  p = np
  f = nf
  // 2. 字符串插值
  let n = 42
  let s2 = "n=\{n}"
  let (np, nf) = check("string.interpolate", s2 == "n=42", p, f)
  p = np
  f = nf
  // 3. 数组与迭代
  let arr = [1, 2, 3]
  let mut sum = 0
  for x in arr {
    sum += x
  }
  let (np, nf) = check("array.iter", sum == 6, p, f)
  p = np
  f = nf
  // 4. Map
  let m : Map[String, Int] = { "a": 1, "b": 2 }
  let (np, nf) = check("map.get", m.get("b") == Some(2) && m.get("z") == None, p, f)
  p = np
  f = nf
  // 5. StringBuilder
  let sb = StringBuilder()
  sb.write_string("往")
  sb.write_string("返!")
  let (np, nf) = check("stringbuilder", sb.to_string() == "往返!", p, f)
  p = np
  f = nf
  // 6. Option / Result
  let o : Option[Int] = Some(7)
  let r : Result[Int, String] = Ok(3)
  let ok = match (o, r) {
    (Some(v), Ok(w)) => v + w == 10
    _ => false
  }
  let (np, nf) = check("option_result", ok, p, f)
  p = np
  f = nf
  // 7. Int / Double 与字符串互转(parse_int 在 core/string 包)
  let d = 3.5
  let (np, nf) = check(
    "num_string",
    (7).to_string() == "7" && d.to_string().length() >= 3 && @str.parse_int("12") == 12,
    p,
    f,
  )
  p = np
  f = nf
  // 8. 大数组(冒烟 GC)
  let big : Array[String] = []
  for i in 0..<100_000 {
    big.push("item-\{i}")
  }
  let (np, nf) = check("array.big", big.length() == 100_000 && big[99_999] == "item-99999", p, f)
  p = np
  f = nf
  // 9. UTF-16 码元口径(emoji 是双码元——B2 的字符↔DOM 文本映射按这个口径)
  let e = "🐰"
  let units = e.length()
  let (np, nf) = check("string.utf16_units", units == 2, p, f, detail="length=\{units}")
  p = np
  f = nf
  // 10. 结构体与方法
  let node = { tag: "ui-text", text: "你好" }
  node.text = "你好!"
  let (np, nf) = check("struct.mutate", node.tag == "ui-text" && node.text == "你好!", p, f)
  p = np
  f = nf
  (p, f)
}

///|
fn main {
  let (p, f) = try run_checks() catch {
    e => {
      println("CORE-CHECK raised: \{e}")
      (0, 1)
    }
  }
  println("CORE-CHECK done pass=\{p} fail=\{f}")
}
