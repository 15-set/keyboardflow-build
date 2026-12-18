# 键盘流畅度 0.1.0（RootHide 原型）

这是一个保守的微信输入法诊断与宿主预热插件，不是通用“键盘加速”或越狱隐藏工具。它的目标是先取得可信的弹出耗时，并减少微信第一次初始化系统键盘框架的额外开销；第三方键盘扩展自己的冷启动、布局和绘制问题需要根据真机日志继续处理。

## 进程与功能

| 模块 | 唯一匹配目标 | 当前行为 |
| --- | --- | --- |
| KeyboardFlowSpringBoard.dylib | `com.apple.SpringBoard` | 记录 SpringBoard 自己收到的键盘 willShow / didShow / didHide 通知及耗时 |
| KeyboardFlowClient.dylib | `com.tencent.xin` | 微信进入前台后延迟 2.5 秒，最多预热一次 `UITextInputMode` 和运行时可用的 `UIKeyboardImpl`；记录微信内键盘通知 |
| KeyboardFlowClient.dylib | `com.tencent.wetype.keyboard` | 记录 `viewDidLoad`、`viewWillAppear`、首次布局和 `viewDidAppear` 耗时 |
| KeyboardFlowPrefs.bundle | 系统设置 | 总开关、宿主预热、扩展计时、SpringBoard 计时和文件日志开关 |

没有 `com.apple.UIKit` 全局过滤器，没有固定内存偏移，没有按键回调 hook，也不会读取 `textDocumentProxy` 或输入文字。私有类和方法都经过运行时检查，原方法始终调用。日志写盘在后台串行队列执行。

## 明确限制

- SpringBoard、微信宿主 App 和微信输入法扩展是不同进程。SpringBoard 模块不能直接控制扩展内部的布局和绘制。
- 宿主预热只可能减少系统键盘框架第一次初始化的开销，不会主动启动或驻留微信输入法扩展，也不能保证消除冷启动卡顿。
- 如果 RootHide 明确禁止某个进程注入，本插件不会绕过该限制。宿主 App 屏蔽插件时，独立扩展模块是否仍能加载取决于 RootHide 的实际配置。
- 本版没有通用反越狱检测、文件隐藏、检测函数替换或签名校验绕过。精确进程过滤只能减少注入范围，不能阻止 App 通过其他方式发现越狱。
- 未经过用户真机验证前，不能宣称已经解决卡顿。若预热没有改善，可在设置中单独关闭，保留扩展诊断。

## 安装与测试

1. 在 Sileo 中安装 deb，注销一次设备，让 SpringBoard 模块重新加载。
2. 彻底结束微信后台，再重新打开微信。到系统设置中找到“键盘流畅度”，首次测试保留默认配置。
3. 切换到微信输入法，在同一页面、相同文字长度和设备温度下重复打开键盘。冷启动测试要先结束微信及键盘扩展，再重新进入；普通连续弹出不能代表冷启动。
4. 对照未安装或关闭预热时的表现。单次感受不足以判断，建议每种场景至少测试 5～10 次。
5. 设置变更会广播到已加载模块。关闭“预热微信键盘框架”后，需要结束微信后台再打开；扩展计时和日志开关即时生效。

卸载可直接在 Sileo 中完成。日志保留在 `/var/mobile/Library/Logs/KeyboardFlow.log`，超过 512 KB 后轮转为 `KeyboardFlow.old.log`。扩展沙箱可能拒绝直接写该文件，此时使用设备上的统一日志系统：

```sh
log show --last 30m --info --predicate 'subsystem == "com.colorblack.keyboardflow"'
```

日志只包含进程角色、生命周期事件、耗时、输入模式数量和目标类是否可用，不记录输入内容。反馈时请附上 iOS 版本、RootHide 版本、微信和微信输入法版本，以及对应日志。

## 如何读日志

- `WeTypeKeyboard viewDidLoad` 或 `since_load_ms` 很大：更偏向扩展进程启动和初始化瓶颈，SpringBoard-only 方案无法修复。
- `viewWillAppear original_ms` 或首次布局耗时很大：更偏向键盘扩展自身界面构建和布局。
- 扩展各阶段很短，但微信 `will_to_did_ms` 很长：更偏向宿主与远程键盘视图协调或系统动画，需要宿主侧证据。
- 完全没有 `WeTypeKeyboard` 行：先检查扩展是否实际启动、RootHide 是否允许扩展注入，以及过滤器是否被其他规则禁用，不要据此判断键盘没有卡顿。

## 构建

需要 macOS、Xcode iPhoneOS SDK 和 Theos。使用 Apple clang 才能产出 arm64e ABI v2，二进制使用 macOS 自带 codesign 做 ad-hoc 签名，deb 由 Python 标准库打包，不需要 Homebrew。

```sh
make clean
make stage FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide \
  TARGET_CODESIGN=codesign TARGET_CODESIGN_FLAGS='--force --sign -'
make before-package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide \
  TARGET_CODESIGN=codesign TARGET_CODESIGN_FLAGS='--force --sign -'
python3 Tools/repackage.py
```

`Tools/repackage.py` 会检查 arm64、arm64e ABI v2、代码签名块、RootHide 的 `Library` 包根布局和精确 Bundle 过滤器，并生成使用 `control.tar.gz` / `data.tar.gz` 的 Sileo 兼容 deb。`dist/modules/` 同时保留独立 dylib、过滤器和设置 bundle，便于单独检查或手动部署。
