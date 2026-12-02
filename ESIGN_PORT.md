# ESign / QNQ 软件源支持移植说明

本仓库是 [LiveContainer](https://github.com/LiveContainer/LiveContainer) 的改造版，
把 SideKite 2.x（`com.zhosix.sidekite`）中 **ESign 风格软件源**的完整能力移植进
LiveContainer 的「软件源」标签页，界面、文案与交互对齐原 App。

## 0. 现成产物

- Release 直下（未签名 IPA，需用 AltStore / SideStore / 轻松签 等重签）：
  <https://github.com/m9DbaddE/LiveContainer-ESign/releases/download/esign-1.0/LiveContainer-ESign.ipa>
- Actions 产物（每次 push 自动构建）：`.github/workflows/esign-build.yml` → `LiveContainer-ESign.ipa`
- 解析器测试（无需 macOS）：`.github/workflows/parser-tests.yml` → 82 项断言

## 1. 功能范围

| 能力 | 说明 |
|---|---|
| 源管理 | 添加 / 编辑 / 删除 / 拖动排序 / 批量导入（每行一个 URL）/ 导出（复制全部 URL）/ 内置推荐源 / 旧版 AltStore 源列表自动迁移 |
| 源解析 | 明文 JSON、plist、顶层数组、任意嵌套容器（`apps` `applist` `applications` `data` `list` `items` `result` `content` …），包装层 `{"code":200,"data":{...}}` 会自动还原源名/图标/公告 |
| 字段兼容 | 每个逻辑字段按 SideKite 的别名表匹配：`downloadURL/downloadUrl/download_url/ipa_url/ipaUrl/plist_url/file_url/fileUrl/content/downurl/url/ipa`；`appName/app_name/displayName/name`；`bundleId/bundleIdentifier/bid`；`versionString/version_name/versionName/appVersion`；`fileSize/size_bytes/appSize`（含 `12.3 MB`、`48M` 之类写法）；`iconURL/iconUrl/icon/appicon/logo_url`；`updateTime/versionDate/fullDate`（时间戳/ISO8601/`yyyy-MM-dd`）；`isLocked/locked/needCode`；`isPaid/paid/needPay/price`；`payURL/codeURL/kamiURL/unlockURL/verifyURL`；`versions[]` 版本历史 |
| 加密源 | QNQ（全能签）载荷：base64 / hex 膨胀 → AES-128/192/256 的 CBC / ECB 全组合尝试，内置已知共享密钥列表，解密结果必须通过 JSON 校验；URL 含 `qnq_`、`nuosike.com`、`/qnq` 时优先按 QNQ 处理 |
| QNQ 端点 | 只填域名时自动回退到 `/api.php?act=applist`（全能签常用目录接口） |
| 内置分类 | 全部 / 应用 / 游戏 / 影音 / 插件 / 工具（中英、拼音、数字 id 均可识别） |
| 付费筛选 | 全部 / 免费 / 收费；仅对 ESign 风格源生效，启用筛选时隐藏不支持的普通源（与原版提示一致） |
| 锁定与解锁 | 空目录 + 锁定标记（`isLocked`/`needCode`/`encrypted`/`message` 含“解锁/授权/卡密”）判定为需要解锁；解锁码输入、设备 UDID 展示与复制、恢复解锁、清除解锁；解锁记录存 Keychain，请求同时以 query（`udid`/`code`/`unlock_code`/`kami`）与 header（`X-UDID`/`X-Unlock-Code`）携带 |
| 应用浏览 | 源内应用列表、应用详情（图标、开发者、版本、大小、最低系统、权限、分类、来源、截图、描述、版本历史、Bundle ID 复制）、全部源应用聚合浏览 + 搜索 + 排序 |
| 排序 | 名称 / 时间 / 大小 / 版本 / 来源，升降序 |
| 刷新 | 单源刷新、全部刷新、顶部刷新进度卡、部分失败横幅、下拉刷新、磁盘缓存、旧源并发去重 |
| 错误提示 | 与 `sources.err_*` 文案一一对应：网络失败、超时、HTTP 状态、服务端错误、响应过大、解析失败、加密不兼容、ATS 拦截、VPN Fake-IP、解锁码无效/已使用等 |
| 安装 | 点击下载把 IPA URL 交给 LiveContainer 既有安装流程；`plist_url` 面单会先解析出真实 IPA 再安装 |
| 国际化 | 新增 100+ 键全部带 `en` 与 `zh-Hans`，其余语言回退英文 |

## 1.5 内置宿主插件（LCGridLayout + LCFloatingMenu）

构建产物额外注入了两个宿主侧插件，装好后无需任何设置即可生效：

| 插件 | 上游 | 版本 | 作用 |
|---|---|---|---|
| LCGridLayout | [Kan9e/LCGridLayout](https://github.com/Kan9e/LCGridLayout) | v24（`433bc9d`） | 把「我的应用」列表换成桌面式图标网格：4/5 列、名称显隐、拖动排序、长按菜单、底部长按计数、自定义背景、顶部「恢复原生」 |
| LCFloatingMenu | [dompling/LC-SS-widget-export](https://github.com/dompling/LC-SS-widget-export)（`lcss-original`） | 1.0.48（`db53c8a`） | 侧边悬浮玻璃抽屉：返回 LiveContainer、重启、切换 Guest、内置设置与诊断日志 |

注入方式（源码级，非改包；按用户要求恢复「全局 tweak 目录」方案）：

1. 两个 dylib 由 `ThirdParty/build-plugins.sh` 用上游自带脚本编译（LCGridLayout 用 `scripts/build.sh`；
   LCFloatingMenu 用 `LCOrbit/Build/build.sh`，失败时回退到等价的直编命令）。插件源码保持上游
   最新开发版原样，未打任何补丁。产物随包放在 `LiveContainer.app/HostTweaks/`。
2. **安装 + 重签**：`LCBootstrap` 在 `main()` 之前把两个 dylib 复制进全局 tweak 目录
   （独立包 `Documents/Tweaks`，共享包 `AppGroup/LiveContainer/Tweaks`），随后调用
   LiveContainer 自带的签名接口 `LCUtils -signFilesWithZSignWithURLs:completionHandler:`
   （ZSign + 设置里保存的证书）**用当前证书重签这两个副本**，并同步等待完成。
   散装 dylib 若只带 ad-hoc 签名，真机 dlopen 会直接报
   `code signature invalid (errno=1)`（已由真机日志确认），这一步就是为它准备的。
3. **加载**：`LCLoadTweaksToSelf` 在未显式设置时默认开启，`LCBootstrap` 把
   `LC_GLOBAL_TWEAKS_FOLDER` 指向该目录后 `dlopen Frameworks/TweakLoader.dylib`，
   由官方 TweakLoader 先加载 CydiaSubstrate、再加载目录内 tweak 到宿主进程。
4. **副作用（已知并接受）**：全局 tweak 目录按 LiveContainer 的定义会被注入每个 Guest。
   `LCGridLayout` 自带宿主判定，在 Guest 里会自行退出；`LCFloatingMenu` 本身就是宿主/Guest
   双用插件。若不想影响 Guest，可把这两个文件移到某个 app-specific tweak 文件夹，
   或写入 UserDefaults `LCBundledPluginsDisabled = YES` 停用内置插件。
5. 插件在 LC 的 Tweaks 页可见，可随时重新签名、停用或删除；`LCBootstrap` 只在包内副本
   与目录副本大小不一致时才重新复制，避免覆盖用户已签名的版本。

### 1.5.1 验证记录

构建 run [`46703410092`](https://github.com/m9DbaddE/LiveContainer-ESign/actions/runs/46703410092)
（commit `0455569`）全部步骤 success，产物逐项核验：

- `Payload/LiveContainer.app/Frameworks/LCGridLayout.dylib` — 192,848 字节，Mach-O `MH_DYLIB`、
  arm64、`LC_BUILD_VERSION platform=iOS minos=15.0`，含 `LCGridLayout`／`Host gate passed` 字符串
- `Payload/LiveContainer.app/Frameworks/LCFloatingMenu.dylib` — 1,130,256 字节，`MH_DYLIB`、
  arm64、`platform=iOS minos=16.0`，含 `LCFloatingMenu`／`LCOrbit` 字符串
- `Frameworks/LiveContainerShared.framework/LiveContainerShared`（LCBootstrap 实际所在，主可执行只是
  加载 `preloadLibraries.txt` 的 launcher stub）含 `[LC] Loaded bundled host plugin %@`、
  `[LC] Failed to load bundled host plugin %@: %s`、`LCGridLayout.dylib`、`LCFloatingMenu.dylib`、
  `LCBundledPluginsDisabled`
- ESign 源相关符号与本地化仍在（`lc.sources.unlock`、`ESignSourcesView`）
- 四个可执行文件都带 entitlements（`entitlements_check.py` 解析 `LC_CODE_SIGNATURE` 的 SuperBlob）：
  `LiveContainer` / `LiveProcess` 含 `com.apple.security.application-groups`（`group.com.SideStore.SideStore`、
  `group.com.rileytestut.AltStore`）、`keychain-access-groups`（128 个 `…com.kdt.livecontainer.shared[.N]`）、
  `application-identifier`、`team-identifier`、`get-task-allow`、healthkit 与 increased-memory-limit；
  `LaunchAppExtension` / `ShareExtension` 含同样的两个 App Group
- 插件源位于 `LiveContainer.app/HostTweaks/`，运行时复制进全局 tweak 目录并由
  `LCUtils -signFilesWithZSignWithURLs:` 重签；`LiveContainerShared` 里含
  `[LC] Installed bundled plugin %@`、`[LC] Bundled plugin signing %@%@` 日志串
- 包体 5,807,106 字节；SHA-256 以 Release 里的 `LiveContainer-ESign.ipa.sha256` 为准
  （当前构建 `630422f9…9332`，每次重新构建的签名时间戳会让哈希变化，内容一致）

### 1.5.2 下载

| 文件 | 链接 |
|---|---|
| IPA（未签名） | <https://github.com/m9DbaddE/LiveContainer-ESign/releases/download/esign-1.0/LiveContainer-ESign.ipa> |
| SHA-256 | <https://github.com/m9DbaddE/LiveContainer-ESign/releases/download/esign-1.0/LiveContainer-ESign.ipa.sha256> |
| LCGridLayout.dylib | <https://github.com/m9DbaddE/LiveContainer-ESign/releases/download/esign-1.0/LCGridLayout.dylib> |
| LCFloatingMenu.dylib | <https://github.com/m9DbaddE/LiveContainer-ESign/releases/download/esign-1.0/LCFloatingMenu.dylib> |

## 1.7 Entitlements（重签工具识别 App Group）

归档用 `CODE_SIGNING_ALLOWED=NO`，Xcode 既不展开 `$(...)` 变量也不嵌入 entitlements，
于是 IPA 里没有任何权限声明；AltStore / SideStore / 轻松签 这类重签工具读不到
`com.apple.security.application-groups`，重签后会把 App Group 丢掉，LiveContainer
就拿不到共享容器（多 LC、共享 tweak、JITLess 诊断等一起失效）。

修复（CI 打包阶段）：

1. `build-support/make-entitlements.py` 把四个模板的变量展开为固定值
   （`$(APP_GROUP_SIDESTORE)` → `group.com.SideStore.SideStore`、
   `$(APP_GROUP_ALTSTORE)` → `group.com.rileytestut.AltStore`、
   `$(DEVELOPMENT_TEAM)` / `$(AppIdentifierPrefix)` → `AAAAA11111`、
   `$(PRODUCT_BUNDLE_IDENTIFIER)` → `com.kdt.livecontainer`），并校验展开结果仍是合法 plist 且保留两个 App Group；
2. `ldid -S<plist>` 分别给主可执行与三个 appex 注入 entitlements：
   `LiveContainer`、`PlugIns/LaunchAppExtension.appex/LaunchAppExtension`、
   `PlugIns/ShareExtension.appex/ShareExtension`、`PlugIns/LiveProcess.appex/LiveProcess`；
3. `ldid -e` 回读每个二进制，用 `grep` 断言 `com.apple.security.application-groups`
   与 `group.com.SideStore.SideStore` 都在，否则构建直接失败；
4. `Info.plist` 补 `ALTAppGroups = [group.com.SideStore.SideStore]`（AltStore/SideStore 的约定键）；
5. 展开后的模板与回读结果一起作为 `entitlements` artifact 上传，便于核对。

## 1.8 本轮改进（真实源联调后）

用你提供的源 `https://1canmore.cn:5091/appstore` 实测（21325 条应用，11.5 MB）：

| # | 问题 | 处理 |
|---|---|---|
| 1 | UDID 不能自己填 | 解锁页与工具栏「设备 UDID」都可输入，**默认空**，不预置任何值；保存在 Keychain；「恢复解锁」只用该 UDID 向源确认绑定状态 |
| 2 | 推荐软件源 | 已移除（推荐区块与数据源都删掉） |
| 3 | 应用总数不符 | 原因确认：解析器里的 20000 条上限把 21325 条的目录截断了；上限已删除，卡片与统计现在显示真实数量 |
| 4 | 兼容性 | 用该源跑通：GET 目录（全锁）→ GET `?udid=`（恢复解锁，全部可下载）→ POST `unlockURL`（兑换）→ 再 GET `?udid=`；`message` 正确识别为公告，`type` 1–5 映射到五类，`lock`/`size`/`versionDate` 均正确解析 |
| 5 | 分批渲染 | 每个源先渲染 30 行，滚动到哨兵行再追加 30 行，不再有数量上限；「浏览所有源应用」同样分页 |
| 6 | 默认排序 | 发布日期升序（先发布的在前），可在排序面板切换模式与方向 |
| 7 | 无图标应用 | 用名称首字符 + 名称哈希生成稳定渐变色块（相当于参照实现里的生成图标），不再显示灰块 |
| 8 | 排序方式 | 名称 / 时间 / 大小 / 版本 / 来源 + 升序降序，入口在工具栏菜单 |
| 9 | 卡顿 | 目录解析移到后台（`Task.detached`），排序/筛选结果加缓存，store 改为共享单例，负载上限提到 64 MB，切到「源」标签不再解析主线程上的 2 万条数据 |

解锁协议细节（以该源为准）：

```
GET  https://1canmore.cn:5091/appstore                  -> 全部 lock=1、downloadURL 为空
GET  https://1canmore.cn:5091/appstore?udid=<UDID>      -> 已绑定则返回全部 downloadURL（恢复解锁）
POST https://1canmore.cn:5091/unlock  udid=&code=       -> 兑换解锁码
```

解锁码**不能**拼到目录 URL 上：带 `code` 时该源返回 `{"code":0,"msg":"解锁码已使用"}`，所以代码只在兑换请求里发送。

## 2. 源码位置

```
LiveContainerSwiftUI/Views/Sources/
├── ESignSourceModels.swift     数据模型、分类/价格/排序枚举、错误目录
├── ESignParser.swift           宽容解析器（别名表 + 容器探测 + 锁定判定 + 版本历史）
├── ESignQNQCrypto.swift        QNQ 载荷解密（CommonCrypto AES，多密钥/多模式）
├── ESignLoader.swift           网络层、错误映射、解锁参数注入、api.php 回退、面单解析
├── ESignDeviceIdentity.swift   设备标识 + Keychain 封装
├── ESignSourcesStore.swift     源状态、持久化、刷新管线、解锁生命周期
├── ESignSourcesView.swift      软件源主界面（工具栏 / 统计 / 空态 / 推荐源 / 进度）
├── ESignSourceCardView.swift   源卡片 + 公告 + 分类/价格胶囊 + 应用行
├── ESignAppDetailView.swift    应用详情（含版本历史与截图）
├── ESignSourceEditors.swift    添加 / 编辑 / 管理 / 筛选 / 排序 / 全部应用
└── ESignUnlockSheet.swift      解锁流程
```

`LiveContainerSwiftUI/Views/LCTabView.swift` 的「软件源」标签页指向 `ESignSourcesView`。

宿主插件相关：

```
build-support/make-entitlements.py  展开模板变量，生成可注入的 entitlements
ThirdParty/                         上游源码（LCGridLayout v24 / LCFloatingMenu 1.0.48）+ SOURCES.json
ThirdParty/build-plugins.sh         编译两个 dylib
LiveContainer/LCBootstrap.m         LCInstallBundledHostPlugins() + LCLoadTweaksToSelf 默认开启
.github/workflows/esign-build.yml   编译插件 -> 放入 Frameworks -> ldid 签名 -> 打包 IPA
```
旧的 `LCAltStoreSourcesView.swift` 保留，其中注册过的源会在首次启动时迁移。

## 3. 构建与测试

```bash
# CI（推荐）：macos 侧需要 Xcode 27 SDK（上游用到 Liquid Glass API）
# 触发方式：push 或手动 dispatch
.github/workflows/esign-build.yml   -> LiveContainer-ESign.ipa

# 解析器测试（Linux，秒级）
swiftc -o /tmp/parser-tests \
  LiveContainerSwiftUI/Views/Sources/ESignSourceModels.swift \
  LiveContainerSwiftUI/Views/Sources/ESignQNQCrypto.swift \
  LiveContainerSwiftUI/Views/Sources/ESignParser.swift \
  tests/parser/main.swift
/tmp/parser-tests

# 本地 macOS 构建
bash .github/prepare_dependencies.sh
xcodebuild archive -project LiveContainer.xcodeproj -scheme LiveContainer \
  -sdk iphoneos -arch arm64 -configuration Release -archivePath archive
```

## 4. 源格式示例

- `examples/esign-plain-source.json` —— 明文 ESign 源（含版本历史、付费、锁定条目）
- `examples/qnq-style-source.json` —— 全能签字段命名风格（`appname` / `downurl` / `filesize` / `typename` / `data.list` 包装）

两者都由同一个解析器接受，`tests/parser/main.swift` 会对其逐字段断言。
