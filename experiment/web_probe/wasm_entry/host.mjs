// web_probe/wasm_entry 的宿主胶水:提供 web_probe 模块的 host_add,B2 若走 wasm-gc 的桥形态即此。
// 跑法:
//   moon build experiment/web_probe/wasm_entry --target wasm-gc
//   node experiment/web_probe/wasm_entry/host.mjs \
//     _build/wasm-gc/debug/build/NoahLiu/native-gui-experiment/web_probe/wasm_entry/wasm_entry.wasm
import fs from 'node:fs'
import process from 'node:process'

const wasmPath = process.argv[2]
const bytes = fs.readFileSync(wasmPath)
const spectestPrint = (...xs) => console.log('[spectest]', ...xs)
const { instance } = await WebAssembly.instantiate(new Uint8Array(bytes), {
  web_probe: {
    host_add: (a, b) => a + b,
    // wasm-gc 的 String 过界是宿主侧不可读的不透明 GC 对象(typeof=object、JSON.stringify=undefined),
    // host_str_len 只在探针里保留作读数;真要用须 wasm 侧导出 string→bytes 辅助(编解码桥)。
    host_str_len: () => 0,
  },
  spectest: {
    print_i32: spectestPrint,
    print_i64: spectestPrint,
    print_f32: spectestPrint,
    print_f64: spectestPrint,
    print_i32_f32: spectestPrint,
    print_f64_f64: spectestPrint,
    print_char: (c) => process.stdout.write(String.fromCharCode(c)),
    global_i32: 666,
    global_i64: 666n,
  },
})
const exports_ = instance.exports
const entry = exports_.main ?? exports_._start ?? exports_[Object.keys(exports_).find(k => !k.startsWith('_') )]
entry()
