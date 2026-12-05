# 上游同步审计（main → latest）

`latest` 以 `upstream/main` `5e25b29`（LiveContainer 3.8.15）为新基线，重放了旧谱系 `main` 的全部自定义改动。
两条历史无关，因此逐文件核对内容，而不是靠 `git merge`。

## 审计方法

三棵树逐 blob 比对：`main`（旧线，81 个提交）、`latest`（新线）、`upstream/main`。

| 分类 | 含义 | 数量 |
|---|---|---|
| 一致 | 两边内容相同 | — |
| `LOST` | `latest` 回到上游状态，`latest != upstream` 不成立 | 11 |
| `BOTH` | 两边都改过，需逐 hunk 判断 | 45 |
| 仅旧线有 | `main` 有、`latest` 无 | 41 |
| 仅新线有 | 上游新增 | 13 |

## 结论

### 必须恢复（已修）

| 文件 | 丢失内容 | 处理 |
|---|---|---|
| `LiveContainerSwiftUI/Views/LCTabView.swift` | 「源」页签被指回上游 `LCSourcesView`，自研 `ESignSourcesView` 变成死代码 | 改回 `ESignSourcesView()` |
| `.gitignore` | `ThirdParty/*/build|dist|logs`、`build/plugins/` 忽略项 | 已补回 |
| `LiveContainer/LCBootstrap.m` | `LCBundledPluginsDisabled` 开关（文档里仍写着，代码里却没了） | 已补回判断 |

### 上游架构变更，保留上游版本

| 文件 | 旧线 | 新线 |
|---|---|---|
| `LiveContainerSwiftUI/Utilities/LCUtils.{h,m}`、`LCUtilsExtensions.swift`、`Models/LCAppInfo.m` | ZSign + `LCP12CertHelper` | `SecuritySigner` / `LiveContainerSwiftUI/codesign/` |
| `Views/Settings/LCJITLessDiagnoseView.swift` | `validateCertificate` 返回 `int` | 返回 `void`，错误单独回调 |
| `SideStoreSupport/SideStoreHooks.m` | 无设备机型 | `uname()` 显示设备机型（`5e25b29`） |
| `LiveContainer.xcodeproj/project.pbxproj` | ZSign 静态库 target + OpenSSL xcframework | 删除 ZSign，新增 `swift-asn1` SPM 依赖 |
| `litehook/` | 内联源码 | git submodule |
| `.github/prepare_dependencies.sh` | 自建依赖脚本 | 上游删除，改用 `submodules: recursive` |

### 已核验未丢失

- 13 个 `LiveContainerSwiftUI/Views/Sources/ESign*.swift`：与 `main` 逐字节相同
- `Resources/Localizable.xcstrings`：490 keys，旧线 151 个自定义 key 全在，取值与旧线一致
- `LiveContainer/Info.plist`：`CFBundleDisplayName = 源盒`、`CFBundleName = SourceBox`，Bundle ID 未动
- 39 个 `Resources/*.lproj/InfoPlist.strings`：均为 `CFBundleName = SourceBox`，无丢 key
- `ThirdParty/`（LCGridLayout `433bc9d` / LCFloatingMenu `db53c8a`，SOURCES.json + build-plugins.sh）
- `build-support/make-entitlements.py`、`examples/*`、`tests/parser/main.swift`、`ESIGN_PORT.md`
- `.github/workflows/esign-build.yml`、`.github/workflows/parser-tests.yml`
- 图标：`Resources/Assets.xcassets/AppIcon.appiconset`（1024 / Dark / Tinted）

### 有意不恢复

- `ZSign/*`（29 个文件）：上游已用 `Security.framework` 签名器取代，恢复会与 `codesign/` 冲突
- `litehook/` 内联源码：改为 submodule，CI 用 `submodules: recursive`
