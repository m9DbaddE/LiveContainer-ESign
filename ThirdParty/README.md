# ThirdParty — 内置宿主插件源码

这里存放随包注入 LiveContainer 宿主的两个插件的**上游源码快照**，以及编译脚本。

| 目录 | 上游仓库 | 分支 | 固定 commit | 版本 |
|---|---|---|---|---|
| `LCGridLayout/` | [Kan9e/LCGridLayout](https://github.com/Kan9e/LCGridLayout) | `main` | `433bc9df9d5ef7f890e536ba0ea757e791cacd27` | v24（`VERSION`） |
| `LCFloatingMenu/` | [dompling/LC-SS-widget-export](https://github.com/dompling/LC-SS-widget-export) | `lcss-original` | `db53c8ae13f1d6baada79072c1880e4cd6839e00` | 1.0.48（`FM_MENU_VERSION`） |

`SOURCES.json` 是机器可读的同一份记录。

许可：`LCGridLayout/LICENSE` 为 AGPL-3.0；`LCFloatingMenu/LICENSE` 见原文件。

## 编译

```bash
bash ThirdParty/build-plugins.sh [输出目录]     # 默认 build/plugins
```

- LCGridLayout 走上游 `scripts/build.sh`（clang → arm64 dylib → codesign → `verify_macho.py`）。
- LCFloatingMenu 走上游 `LCOrbit/Build/build.sh`（含其回归脚本）；若上游脚本失败，
  自动回退为等价的 `xcrun clang … LCOrbit/Core/*.m LCFloatingMenu/LCFloatingMenu.m`
  直编命令，保证总能产出 dylib。
- 产物：`LCGridLayout.dylib`（arm64 / iOS 15+）、`LCFloatingMenu.dylib`（arm64 / iOS 16+）。

CI（`.github/workflows/esign-build.yml`）会执行同一脚本，把两个 dylib放进
`Payload/LiveContainer.app/Frameworks/`，`ldid -S` 签名后打包 IPA。

## 更新上游

```bash
git clone --depth 1 https://github.com/Kan9e/LCGridLayout.git /tmp/LCGridLayout
git clone --depth 1 --branch lcss-original https://github.com/dompling/LC-SS-widget-export.git /tmp/LC-SS-widget-export
# 用新源码替换 ThirdParty/LCGridLayout 与 ThirdParty/LCFloatingMenu（保留目录结构）
# 更新 SOURCES.json 与上面的表格
```

无需改动 `build-plugins.sh` 与 CI：`LCFloatingMenu` 的回退编译使用通配符收集
`LCOrbit/Core/*.m`，新增源文件会自动纳入。

## 运行时如何生效

`LiveContainer/LCBootstrap.m`：

1. `LCLoadBundledHostPlugins()` 在 SwiftUI 框架加载之后、`main` 之前执行：
   先 `dlopen Frameworks/CydiaSubstrate.framework/CydiaSubstrate`，再依次
   `dlopen Frameworks/LCGridLayout.dylib`、`Frameworks/LCFloatingMenu.dylib`；
2. 两个 dylib **不会**被复制进 `Documents/Tweaks`（全局 tweak 目录），
   所以 TweakLoader 不会把它们注入到任何 Guest —— 它们只存在于宿主进程；
3. 上游的 `LCLoadTweaksToSelf`（把用户 tweaks 注入宿主）保持默认关闭；
4. 如需停用内置插件，写入 UserDefaults `LCBundledPluginsDisabled = YES`。

日志里可以看到 `[LC] Loaded bundled host plugin <name>`。
