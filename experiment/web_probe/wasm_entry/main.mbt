// web_probe/wasm_entry:wasm-gc 目标宿主 import 通道验证——B2 将来若走 wasm-gc 的桥形态。
// FFI 形态照抄 moonbitlang/core(async/tls_util):extern "wasm" + 双段导入名 + stub 声明跳过检查。
// 宿主侧由 node 胶水提供 importObject(host.mjs);先试 moon run 内置宿主认不认自定义模块,
// 不认就走 build 产物 + host.mjs 加载。

///|
#unsafe_skip_stub_check
extern "wasm" fn host_add(a : Int32, b : Int32) -> Int32 = "web_probe" "host_add"

// String 直接过界试探:B2 的命门——wasm-gc import 签名是否支持 stringref。
///|
#unsafe_skip_stub_check
extern "wasm" fn host_str_len(s : String) -> Int32 = "web_probe" "host_str_len"

///|
fn main {
  let r = host_add(20, 22)
  if r == 42 {
    println("PASS wasm.host_add r=\{r}")
  } else {
    println("FAIL wasm.host_add r=\{r}")
  }
  let l = host_str_len("你好月兔")
  println("host_str_len=\{l}")
  println("WASM-FFI done")
}
