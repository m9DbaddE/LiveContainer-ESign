# ESign / QNQ 软件源支持移植说明

本仓库是 [LiveContainer](https://github.com/LiveContainer/LiveContainer) 的改造版，
把 SideKite 2.x（`com.zhosix.sidekite`）中 **ESign 风格软件源**的完整能力移植进
LiveContainer 的「软件源」标签页，并保持与原 App 一致的界面与交互。

## 1. 功能范围

| 能力 | 说明 |
|---|---|
| 源管理 | 添加 / 编辑 / 删除 / 拖动排序 / 批量导入（每行一个 URL）/ 导出（复制全部 URL）/ 内置推荐源 |
| 源解析 | 明文 JSON、plist、顶层数组、任意嵌套容器（`apps` `applist` `applications` `data` `list` `items` `result` `content` …） |
| 字段兼容 | 每个逻辑字段都按 SideKite 的别名表匹配：`downloadURL/downloadUrl/download_url/ipa_url/ipaUrl/plist_url/file_url/fileUrl/content/downurl/url/ipa` 等；`appName/app_name/displayName/name`；`bundleId/bundleIdentifier/bid`；`versionString/version_name/versionName/appVersion`；`fileSize/size_bytes/appSize/…`（含 `12.3 MB` 这类人类可读写法）；`iconURL/iconUrl/icon/appicon/logo_url/…`；`updateTime/versionDate/fullDate/…`（时间戳 / ISO8601 / `yyyy-MM-dd`）；`isLocked/locked/needCode/…`；`isPaid/paid/needPay/price/…`；`payURL/codeURL/kamiURL/unlockURL/verifyURL/…` |
| 加密源 | QNQ（全能签）加密载荷：base64 / hex 膨胀 → AES-128/192/256 的 CBC / ECB 尝试解密，内置已知共享密钥列表，解密结果做 JSON 校验；URL 含 `qnq_` / `nuosike.com` 时优先按 QNQ 处理 |
| 内置分类 | 全部 / 应用 / 游戏 / 影音 / 插件 / 工具（中英、拼音、数字 id 都能识别） |
| 付费筛选 | 全部 / 免费 / 收费；仅对 ESign 风格源生效，普通源在启用筛选时被隐藏（与原版提示文案一致） |
| 锁定与解锁 | 源锁定横幅、解锁码输入、设备 UDID 展示/复制、恢复解锁、清除已解锁状态；解锁记录放 Keychain，源请求同时以 query 与 header 形式携带 `udid` / `code` |
| 应用浏览 | 源内应用列表、应用详情（图标、开发者、版本、大小、最低系统、权限、分类、来源、截图、描述、版本历史、Bundle ID 复制）、全部源应用聚合浏览 + 搜索 + 排序 |
| 排序 | 名称 / 时间 / 大小 / 版本 / 来源，升降序 |
| 刷新 | 单源刷新、全部刷新、顶部刷新进度卡、下拉刷新、磁盘缓存、并发去重 |
| 错误提示 | 与原版 `sources.err_*` 文案一一对应：网络失败、超时、HTTP 状态、服务端错误、响应过大、解析失败、加密不兼容、ATS 拦截、VPN Fake-IP、解锁码无效/已使用等 |
| 安装 | 点击下载直接把 IPA URL 交给 LiveContainer 既有安装流程 |
| 国际化 | 新增键全部带 `en` 与 `zh-Hans`，其余语言回退英文 |

## 2. 源码位置

```
LiveContainerSwiftUI/Views/Sources/
├── ESignSourceModels.swift     数据模型、分类/价格/排序枚举、错误目录
├── ESignParser.swift           宽容解析器（字段别名表 + 容器探测）
├── ESignQNQCrypto.swift        QNQ 加密载荷解密（CommonCrypto AES）
├── ESignLoader.swift           网络层、错误映射、解锁参数注入
├── ESignDeviceIdentity.swift   设备标识 + Keychain 封装
├── ESignSourcesStore.swift     源列表状态、持久化、刷新、解锁生命周期
├── ESignSourcesView.swift      软件源主界面（工具栏 / 统计 / 空态 / 推荐源）
├── ESignSourceCardView.swift   源卡片 + 分类/价格胶囊 + 应用行
├── ESignAppDetailView.swift    应用详情
├── ESignSourceEditors.swift    添加 / 编辑 / 管理 / 筛选 / 排序 / 全部应用
└── ESignUnlockSheet.swift      解锁流程
```

`LiveContainerSwiftUI/Views/LCTabView.swift` 的「软件源」标签页指向 `ESignSourcesView`。
旧的 `LCAltStoreSourcesView.swift` 保留（其中注册过的源会在首次启动时自动迁移到新列表）。

## 3. 构建

仓库自带一个 GitHub Actions 工作流（`.github/workflows/esign-build.yml`），
在 `macos-15` 上执行 `xcodebuild archive` 并打包成未签名 IPA：

产物：`LiveContainer-ESign.ipa`（Actions → 运行记录 → Artifacts）。

本地构建步骤与原项目一致：

```bash
bash .github/prepare_dependencies.sh
xcodebuild archive -project LiveContainer.xcodeproj -scheme LiveContainer \
  -sdk iphoneos -arch arm64 -configuration Release -archivePath archive
```

## 4. 源格式示例

见 `examples/` 目录：

- `examples/esign-plain-source.json` —— 明文 ESign 源
- `examples/qnq-style-source.json` —— 全能签 / QNQ 字段命名风格（明文，仅字段名不同）

两者都会被同一个解析器接受。
