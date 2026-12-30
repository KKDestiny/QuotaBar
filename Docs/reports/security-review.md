# QuotaBar 安全审查报告

| 项目 | 内容 |
| --- | --- |
| 报告版本 | 第 1 版（初始发布 v1.0.0 审查） |
| 审查对象 | QuotaBar（macOS 菜单栏 AI 用量 / 余额小组件） |
| 代码版本 | v1.0.5（基于 v1.0.0 审查；后续新增菜单栏合并布局、百分比窗口、刷新动画、拖拽排序、导入列表选择、关于页仓库链接、设置项重排、输入框编辑菜单、OpenCode 余额 / 月度趋势与悬停、趋势当前点数值与点击固定面板（点击外部通过事件监听关闭，不引入新权限）及详情面板排版优化；OpenCode 仅新增只读 GET 端点与内存 CSV 解析，仍受 HTTPS / 固定域名 / 1 MB 响应上限约束，未改变网络 / 存储 / 凭据边界） |
| 审查日期 | 2026-12-26 |
| 审查范围 | `Sources/QuotaBar/**`（15 个 Swift 文件，约 3,700 行，含仅在 Debug 编译的预览 / 自测代码）、`Scripts/`、`Resources/Info.plist`、`Package.swift`、`README.md`、GitHub 发布与签名方式 |
| 审查方法 | 威胁建模 + 逐文件手工审计 + 敏感 API 扫描 + 第三方客户端配置格式核查 + 本地复现 / 回归验证 + 构建产物核对（签名 / 架构 / 字符串扫描 / 文件权限） |
| 结论 | **总体风险：低**。审查中发现的 5 项可操作加固问题（2 项中危、3 项低危）已全部修复并在本报告中记录；其余为明文存储、剪贴板、ad-hoc 分发等**已披露 / 已缓解的设计取舍**，无未修复的高危或中危问题 |

> 本文是静态代码审查结合本地构建、真实接口与真实操作验证，未做动态插桩、ASan 或模糊测试。

## 1. 摘要

QuotaBar 是一个以普通用户权限运行的菜单栏小工具，无第三方依赖、无特权辅助进程、无 entitlement。

- **出站网络**：仅向 DeepSeek / MiniMax / 智谱 / OpenCode 四家的**官方 HTTPS 域名**上的额度 / 用量接口发请求（OpenCode 为 `/zen/go/v1/usage`、`/console/api/billing/status`、`/console/api/go/status`、`/console/api/v2/usage/export` 四个只读 GET）；请求只携带对应供应商的 API Key 与固定 `User-Agent`；不上传其它数据、无遥测。
- **本地存储**：全部数据只在 `~/Library/Application Support/QuotaBar/`（目录 `0700`）：`config.json`（`0600`，含明文 API Key）与 `cache.json`（`0600`，不含 Key）。
- **导入功能**：支持从 ZCode / WorkBuddy / Claude Code / MiniMax Agent 的本地配置只读导入（需用户点击）；TRAE 的自定义模型 Key 由 TRAE 服务端加密保存，本地无法读取，因此**不提供 TRAE 导入入口**。
- **敏感操作**：复制 API Key 仅在用户点击按钮时写入系统剪贴板；界面只显示掩码，编辑弹窗可显式点眼睛查看。

本次审查期间修复的主要问题：

| 编号 | 级别 | 问题 | 状态 |
| --- | --- | --- | --- |
| F-01 | **中** | 异常数值 / 时间戳导致运行时陷阱或界面异常（`Int(NaN)` 等） | ✅ 已修复 |
| F-02 | **中** | 网络层自动跟随重定向可能转发 `Authorization`；响应体无大小上限 | ✅ 已修复 |
| F-03 | 低 | API URL 可指向任意主机 / HTTP，可能把 Key 发往非官方地址或明文传输 | ✅ 已修复 |
| F-04 | 低 | 配置写盘后 `chmod` 存在短暂权限窗口 | ✅ 已修复 |
| F-05 | 低 | Release 二进制保留 `QUOTABAR_HOME` 调试覆盖（Debug 入口已剔除） | ✅ 已修复 |
| F-06 | 信息 | API Key 明文存储于 `0600` 配置文件 | ◐ 已缓解 / 设计取舍（已披露） |
| F-07 | 信息 | 多客户端导入会把源配置中的 Key 复制到 QuotaBar 配置 | ◐ 已缓解 / 设计取舍（只读、固定路径、HTTPS 校验） |
| F-08 | 信息 | 复制 API Key 写入系统通用剪贴板 | ◐ 已接受（显式点击才写入） |
| F-09 | 信息 | ad-hoc 签名 + Hardened Runtime、未公证、无 App Sandbox | ◐ 已缓解 / 分发取舍 |

级别定义：**中** = 可被远程输入触发、造成崩溃或凭据泄露风险的问题（无权限提升）；**低** = 健壮性 / 完整性加固项；**信息** = 设计取舍、最佳实践或需告知事项。

## 2. 威胁模型与攻击面

**运行环境**：单用户桌面会话，应用以登录用户权限运行；`LSUIElement = true`（无 Dock 图标）；ad-hoc 签名 + Hardened Runtime；无 TCC 权限申请（除「开机自动启动」使用系统登录项 `SMAppService`）。

| 潜在攻击面 | 说明 | 审查结论 |
| --- | --- | --- |
| 厂商额度接口响应 | 四家官方 HTTPS 接口（OpenCode 含 4 个只读 GET，其中 usage export 返回 CSV），响应字段直接进入数值 / 日期 / 字符串 / CSV 解析 | F-01、F-02 已修复：非有限数值丢弃、日期限制在 2000–2100 年、响应上限 1 MB（CSV 导出约 10 KB）、禁用重定向；CSV 解析仅内存处理，不落盘 |
| 网络传输 | Bearer Token 随请求头发送 | 仅 HTTPS；域名固定为四家官方（ak / 国际区域按官方域名二选一）；F-03 已修复 |
| 本机配置文件 | `~/Library/Application Support/QuotaBar/{config,cache}.json` | 目录 `0700`、文件 `0600`；临时文件 `0600` + 原子 rename；同用户其它进程可读属系统边界内 |
| 第三方客户端配置导入 | 读取 `~/.zcode`、`~/.workbuddy`、`~/.claude`、`~/.minimax` 下的固定文件 | 只读、固定路径、单文件 ≤ 4 MB、仅 HTTPS + 可识别官方域名；不做路径拼接、不执行任何脚本；见 F-07 |
| 界面 / 外部链接 | 「关于」页个人网站链接；设置页点击存储行打开本地文件 / 目录 | 链接为硬编码 HTTPS；本地打开仅限 `AppPaths` 固定路径；无 WebView、无任意 URL 打开 |
| 剪贴板 | 「复制 API Key / 复制 URL」按钮 | 仅在用户点击时写入系统通用剪贴板；见 F-08 |
| 命令行参数 / 环境变量 | `--preview`、`--selftest`、`--import-sources`、`--init-from-zcode`、`QUOTABAR_HOME` | 全部包在 `#if DEBUG`，Release 二进制字符串扫描为 0；F-05 已修复 |
| 分发 / 供应链 | 零第三方依赖的 SwiftPM 工程；GitHub 公开源码 + Release 附件 | ad-hoc + Hardened Runtime；Release 页面提供 SHA256；见 F-09 |

**不在攻击面内**：无本地端口监听、无入站服务、无 WebView、无 AppleScript / 动态代码加载、无 shell 命令执行、无自更新、无文件下载解压。

## 3. 发现详情与修复验证

### F-01 [中 · 已修复] 异常数值 / 时间戳导致运行时陷阱或界面异常

**问题位置（修复前）**：`Core/Networking.swift` 的 `Parse.num` 直接返回 `Double(...)`，未检查 `isFinite`；`Parse.date` 未限制异常时间戳；`QuotaModels.swift` 的 `QuotaFormat.number` / `duration` 对 `NaN` / `Infinity` / 超大值直接做 `Int(...)` / `String(format:)`。

**风险**：如果厂商响应（或中间人之外的异常服务端响应）出现 `"NaN"`、`"Infinity"` 或超大时间戳，Swift 的 `Int(Double.nan)` / `Int(Double.infinity)` 会触发运行时陷阱导致应用崩溃；异常倒计时也会显示错乱。

**修复**：

- `Core/Networking.swift:107-135`：`Parse.num` 同时检查 `NSNumber` 与字符串转 `Double` 的 `isFinite`，非有限值返回 `nil`。
- `Core/Networking.swift:147-181`：新增 `validDate(_:)`，数值 / ISO 8601 / 日期字符串解析后统一限制在 2000-01-01 至 2100-01-01 之间。
- `Core/QuotaModels.swift`：`QuotaFormat.amount`、`number`、`duration` 增加有限值与范围保护（倒计时超过 10 年视为无效），`Int` 转换前做范围校验。

**验证**：`--selftest --zcode` 仍正常解析真实 DeepSeek 余额与 OpenCode 三个窗口；代码审计确认所有 `Int(...)` 转换前的数值均来自有限值 / 已 clamp 的字段，无 `NaN` / `Infinity` 可进入。

### F-02 [中 · 已修复] 网络层自动跟随重定向与无响应体上限

**问题位置（修复前）**：`Core/Networking.swift` 使用 `URLSession.data(for:)` + 默认 `URLSession`，两方面：

1. `URLSession` 默认跟随 HTTP 3xx 重定向；跨主机重定向时可能把 `Authorization: Bearer <API Key>` 转发到非预期主机（取决于系统实现）。
2. `data(for:)` 一次性把整个响应读入内存，没有大小上限；异常 / 恶意服务端可返回超大响应造成内存压力。

**修复**（`Core/Networking.swift:14-100`）：

- 新增 `NoRedirectDelegate: URLSessionTaskDelegate`，在 `willPerformHTTPRedirection` 中一律 `completionHandler(nil)`，不跟随任何重定向（3xx 直接按非 2xx 失败处理）。
- `HTTPClient.maxBodyBytes = 1_000_000`（1 MB）：先检查 `expectedContentLength`，再用 `session.bytes(for:)` 流式读取，超过上限立即中止并返回「响应过大」错误。
- 请求前强制 `url.scheme == "https"`，HTTP 直接拒绝（与 F-03 共同覆盖）。

**验证**：`--selftest --zcode` 4 家接口（含真实 OpenCode / DeepSeek）均正常返回；`--import-sources` 与界面导入正常；无重定向需求（所有端点均为官方直连地址）。

### F-03 [低 · 已修复] API URL 可指向任意主机 / HTTP 导致 Key 外泄或明文传输

**问题位置（修复前）**：`Core/QuotaService.swift` 中 DeepSeek 使用用户 `baseURL` 的 origin 拼 `/user/balance`；OpenCode 直接在用户 `baseURL` 上拼 `/usage`。如果配置被改成第三方域名或 `http://`，API Key 会被发往该地址或明文传输。导入器也未校验 URL scheme。

**修复**：

- `Core/QuotaService.swift:47-49`：DeepSeek 查询固定为 `https://api.deepseek.com/user/balance`；`Core/QuotaService.swift:204-206`：OpenCode 查询固定为 `https://opencode.ai/zen/go/v1/usage`。API URL 仅用于展示 / 复制 / 区域识别。
- MiniMax（`:69-73`）与智谱（`:158-161`）本就只根据配置域名在官方国内 / 国际域名间二选一，不接受任意主机。
- `Core/ClientImporters.swift:302-318`：`normalizedBaseURL` 仅接受 HTTPS、拒绝 userinfo / query / fragment，去掉 `/chat/completions` 后缀；`:284-300` 的 `inferAdapter` 只识别四家官方域名（或空 URL 时按名称兜底），未知域名（如阿里云百炼、基源律动、商汤、火山方舟等中转 / 其它厂商）直接跳过，不导入。
- `Core/Networking.swift:48-50`：所有请求统一 HTTPS-only 兜底。

**验证**：`--import-sources` 输出确认 ZCode（MiniMax / 智谱 / DeepSeek / 4 个 OpenCode）、WorkBuddy（DeepSeek / MiniMax）、Claude Code（MiniMax）、MiniMax Agent（DeepSeek / OpenCode）均只产出受支持官方域名；`--selftest --zcode` 真实请求正常。

### F-04 [低 · 已修复] 配置写盘的短暂权限窗口

**问题位置（修复前）**：`Core/Storage.swift` 的 `writePrivate` 先 `data.write(to:options:.atomic)` 再 `chmod 0600`。虽然所在目录为 `0700`（其它用户无法进入），但文件本身在 `chmod` 前存在一个短暂窗口按默认 umask 权限创建。

**修复**（`Core/Storage.swift:33-54`）：在同一 `0700` 目录内用 `createFile(attributes: [.posixPermissions: 0o600])` 创建随机临时文件并写入，设置 `0600` 后 `rename` 原子替换目标文件；失败则清理临时文件。

**验证**：临时 `QUOTABAR_HOME` 下执行 `--init-from-zcode` 后 `stat`：

```text
drwx------  <tmp>/                 （0700）
-rw-------  <tmp>/config.json      （0600）
```

### F-05 [低 · 已修复] Release 二进制保留调试环境变量覆盖

**问题位置（修复前）**：`AppPaths.supportDir` 在 Release 也检查 `QUOTABAR_HOME` 环境变量并覆盖配置目录。虽然需要本地同用户才能设置，但属于不必要的调试后门。

**修复**（`Core/Storage.swift:5-13`）：`QUOTABAR_HOME` 覆盖包进 `#if DEBUG`；`--preview` / `--selftest` / `--import-sources` / `--init-from-zcode` 与 `Preview.swift` / `SelfTest.swift` 同样仅 Debug 编译。

**验证**（Release 二进制 `strings` 扫描）：

```text
--preview: 0        --selftest: 0       --import-sources: 0
--init-from-zcode: 0  QUOTABAR_HOME: 0  PreviewRunner: 0  SelfTestRunner: 0
```

### F-06 [信息 · 已缓解] API Key 明文存储于 `0600` 配置文件

**现状**：`~/Library/Application Support/QuotaBar/config.json`（目录 `0700`、文件 `0600`）保存供应商 API Key 明文。

**为什么需要**：额度接口需要明文 Key 作为 Bearer Token 发送；不引入 Keychain 是为了保持零依赖 / 可复现构建，并让用户在设置页「数据存储」区域可以直接打开查看与备份（已明确提示明文）。

**缓解 / 披露**：

- 文件权限 `0600`、目录 `0700`（非当前用户无法读取）；启动 / 保存时都会收紧权限。
- README「数据与隐私」与设置页提示明确说明「API Key 为明文存储」。
- 界面只显示 `sk-c••••1234` 掩码；日志只打印系统错误，不打印配置内容或 Key。
- **残余风险**：同一用户会话下的其它进程（含恶意软件）、Time Machine / 磁盘备份、未加密的完整磁盘镜像可读取 Key；若对此敏感，建议不要在此应用保存 Key 或改用系统钥匙串方案（后续可演进）。

### F-07 [信息 · 已缓解] 多客户端导入复制明文 Key

**现状**：设置页「从客户端导入」会读取本机 ZCode、WorkBuddy、Claude Code、MiniMax Agent 的固定配置文件，将其中受支持供应商的 API Key 复制到 QuotaBar 配置。

**风险**：读取其它应用的凭据；源配置文件权限可能较宽（例如本机 `~/.workbuddy/models.json` 为 `0644`）；Key 会在 QuotaBar 的 `config.json` 里再存一份。

**缓解**：

- 仅在用户点击菜单项时读取；源文件只读，不修改 / 不删除。
- 路径全部为 `FileManager.homeDirectoryForCurrentUser` 下的固定相对路径，不接受外部输入；单文件 ≤ 4 MB。
- 仅导入四家官方域名且通过 HTTPS 的条目；未知域名 / 非 HTTPS 一律跳过（避免把 Key 导入到不受支持的中转配置）。
- 不支持的客户端不显示：**TRAE** 的 `model_list_map` 中 `ak` 为服务端加密密文（本地无明文、`no_encrypt` 流程表明解密在服务端），因此 UI 不提供 TRAE 入口（已核查本机 TRAE 数据目录，无任何明文 Key 落盘）。
- 导入后的 Key 同样受 `0600` 配置权限保护；README 已披露。

**验证**：`--import-sources` 列出 4 个来源；界面菜单只出现 `ZCode / WorkBuddy / Claude Code / MiniMax Agent` 四项；实测点击「从 WorkBuddy 导入」后配置生成 2 个供应商（DeepSeek / MiniMax），菜单栏正常显示 `DeepSeek -¥0.08，MiniMax —`。

### F-08 [信息 · 已接受] 复制 API Key 写入系统通用剪贴板

**现状**：详情信息框底部「复制 API Key」按钮把完整 Key 写入 `NSPasteboard.general`，1.5 秒内显示「已复制」。

**风险**：通用剪贴板可被其它应用、剪贴板管理器读取，且会进入系统剪贴板历史（如系统开启）。

**缓解 / 取舍**：只在用户显式点击时写入；界面不自动复制；不打印到日志；这是用户明确要求的功能（便于粘贴到其它客户端）。如需更强保护，可由用户在系统设置里限制剪贴板访问或改用密码管理器。

### F-09 [信息 · 已缓解] 分发方式：ad-hoc 签名 + Hardened Runtime、未公证、无 App Sandbox

**现状**：`Scripts/build.sh:41` 使用 `codesign --force --options runtime --sign -`，产物为 ad-hoc + Hardened Runtime 的 Universal（arm64 + x86_64）应用；无 Developer ID、无 Apple 公证、无 App Sandbox。

**为什么**：项目无付费开发者账号；无 App Sandbox 是因为需要读取用户其它客户端的本地配置并直连厂商接口，且本应用无持久化后台服务、无特权辅助进程。

**缓解**：Hardened Runtime 已启用；零第三方依赖、源码公开、构建脚本可复现；Release 页面提供安装包 SHA256 与大小；使用说明提示从官方仓库下载并核对哈希。

**验证**：

```text
Identifier=com.linxiaozhou.QuotaBar
Format=app bundle with Mach-O universal (x86_64 arm64)
CodeDirectory ... flags=0x10002(adhoc,runtime)
codesign --verify --deep --strict  → OK
```

## 4. 安全控制清单

- **网络**：HTTPS-only；四家官方域名固定（DeepSeek / OpenCode 固定 URL；MiniMax / 智谱仅官方国内 / 国际域名）；禁止重定向；响应体上限 1 MB；单次重试仅针对 5xx / 网络错误；超时 15s（资源 25s）。
- **凭据**：只存于 `0600` 的 `config.json`（目录 `0700`）；不写日志；界面掩码；复制需显式点击；导入时仅匹配官方域名 / HTTPS。
- **解析**：JSON / YAML 子集 / CSV 解析全部使用可选类型与安全转换；数值 `isFinite`；日期限制 2000–2100；第三方配置文件大小上限 4 MB；CSV 解析结果仅在内存中聚合为趋势快照；无 `try!` / 强制类型转换（`AppDelegate` 的隐式可选仅用于 `applicationDidFinishLaunching` 前初始化的内部对象）。
- **本地文件**：只写 `AppPaths` 固定路径；写入使用 `0600` 临时文件 + 原子 rename；设置页「数据存储」打开文件只针对这三个固定路径。
- **界面 / 链接**：SwiftUI 绘制，无 WebView / HTML 渲染；外链只有「关于」页硬编码的 `https://linxiaozhou.com`；无任意 URL 打开入口。
- **构建 / 发布**：SwiftPM 无第三方包；Release 不含 Debug 入口；Universal 二进制；ad-hoc 签名 + Hardened Runtime；GitHub 公开发布并附 SHA256。

## 5. 验证记录

| 验证项 | 命令 / 方式 | 结果 |
| --- | --- | --- |
| 真实接口自测 | `.build/debug/QuotaBar --selftest --zcode` | DeepSeek 返回余额 `CNY -0.08`；OpenCode 返回 5 小时 / 本周 / 本月三个窗口百分比、账期与月度趋势摘要（测试账号 17 天样本、预测与触顶区间；部分账号 100% 与错误 Key 提示）；MiniMax 返回 `no active token plan subscription`；智谱返回 `当前用户不存在coding plan`（错误均原样展示、不上报 Key） |
| 多来源解析 | `.build/debug/QuotaBar --import-sources` | ZCode 7 个、WorkBuddy 2 个、Claude Code 1 个、MiniMax Agent 2 个；全部为官方域名供应商，无 Key 输出 |
| 界面导入 | 实机点击菜单 →「从 WorkBuddy 导入」 | 配置写入 DeepSeek / MiniMax 两条并自动刷新；菜单栏显示 `DeepSeek -¥0.08，MiniMax —` |
| 文件权限 | `stat -f '%Sp %N'` | 目录 `drwx------`（0700）；`config.json` `-rw-------`（0600） |
| 签名 / 架构 | `codesign -dv --verify`、`lipo -archs` | `flags=0x10002(adhoc,runtime)`、verify OK、`x86_64 arm64` |
| Release 调试入口扫描 | `strings dist/QuotaBar.app/Contents/MacOS/QuotaBar` | `--preview` / `--selftest` / `--import-sources` / `--init-from-zcode` / `QUOTABAR_HOME` / `PreviewRunner` / `SelfTestRunner` 均为 0 |
| 源码敏感信息检查 | `grep` + 人工核对 | 仓库无真实 API Key、无 `.env`、无用户配置 / 缓存；截图使用 mock 数据 |
| 界面导入菜单 | System Events 读取 | 只显示 ZCode、WorkBuddy、Claude Code、MiniMax Agent；无 TRAE |

## 6. 残余风险与建议

1. **同用户权限边界**：任何以当前用户身份运行的恶意程序都能读取 `config.json`、剪贴板和网络流量；这是普通桌面应用的通用边界。
2. **明文凭据**：如未来需要更强保护，可迁移到 macOS Keychain（`SecItem` / Keychain Access）并在设置页切换存储位置；当前已通过 `0600` + 明确披露 + 可选不保存来缓解。
3. **签名与公证**：当前 ad-hoc 签名可在本地正常运行但首次打开会触发 Gatekeeper 提示；若后续有 Apple Developer ID，可升级为 Developer ID 签名 + 公证并发布 SHA256。
4. **依赖与更新**：无自动更新机制，用户需手动下载新版本并核对 Release 哈希；建议仅从本仓库 Releases 获取。
5. **TRAE 导入**：TRAE 把模型 API Key 以服务端可解密的密文保存在 `state.vscdb` 中，本机无法取得明文 Key，因此按「不支持就不放」的原则不提供入口；如果未来 TRAE 提供本地可读配置，可再增加导入器。

## 7. 审查文件清单

- `Sources/QuotaBar/Core/QuotaService.swift`、`QuotaCenter.swift`、`QuotaModels.swift`、`Networking.swift`、`Storage.swift`、`ClientImporters.swift`、`SelfTest.swift`
- `Sources/QuotaBar/UI/MenuBarView.swift`、`ProviderDetailView.swift`、`SettingsView.swift`、`AboutView.swift`
- `Sources/QuotaBar/App/AppMain.swift`、`AppDelegate.swift`、`StatusBarController.swift`、`Preview.swift`
- `Resources/Info.plist`、`Package.swift`、`Scripts/build.sh`、`Scripts/make-icon.swift`、`README.md`
