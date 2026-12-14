name = "NoahLiu/native-gui-experiment"

version = "0.1.0"

preferred_target = "native"

description = "native-gui 平台后端探针与微基准（开发工具集，非库的一部分）"

license = "MIT"

repository = "https://github.com/lb091188/moonbit-native-gui"

import {
  "NoahLiu/native-gui@0.4.0",
  "NoahLiu/yoga-mbt@0.1.3",
  "NoahLiu/gui-gpu@0.1.0",
  "NoahLiu/gui-webview@0.2.0",
  "NoahLiu/native-gui-examples-hello@0.1.0",
}

options(
  "--moonbit-unstable-prebuild": "scripts/prebuild.mbtx",
)
