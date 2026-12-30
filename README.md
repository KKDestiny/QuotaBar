# QuotaBar

macOS 顶部菜单栏 AI 用量小组件（原生 Swift / AppKit + SwiftUI，macOS 13+）。

通过 DeepSeek / MiniMax / 智谱 GLM Coding Plan / OpenCode Go 的官方额度接口查询用量与余额，OpenCode Go 还支持月度趋势预测；只在本机读取配置、直连官方接口，不经过任何中转服务器。

![菜单栏](Docs/screenshots/preview-statusbar.png)

## 功能

**菜单栏常驻显示**

- 支持两种菜单栏布局（设置页可切换）：
  - **分开**：横向展示 N 个已勾选供应商的用量，鼠标悬停某个供应商查看其详情
  - **合并**：菜单栏只显示设置页指定的**默认供应商**（带下拉箭头）；点击后展开面板，纵向查看**所有已勾选供应商**的完整用量信息与复制按钮
- 进度条百分比（已用 / 剩余可切换），按量计费（DeepSeek）直接显示账户余额，不受切换影响
- 每家供应商前有状态点：绿色正常、橙色 ≥80% 已用或数据过期、红色 ≥100% 已用
- 百分比窗口可选：自动（最接近用尽）/ 5 小时额度 / 周额度 / 月额度
- 分开布局下左键点击某个供应商：立即刷新并弹出详情；合并布局下点击默认供应商：展开 / 收起所有供应商面板；**点击打开的面板会保持展开，直到点击面板外部或再次点击菜单栏项收起**（鼠标悬停自动弹出的面板仍会在鼠标移出后收起）；右键任意位置：刷新全部 / 设置 / 开机自动启动 / 关于 QuotaBar / 退出

![合并布局菜单栏](Docs/screenshots/preview-statusbar-merged.png)

**详情信息框**

分开布局下鼠标移到某家供应商上自动弹出；合并布局下点击默认供应商展开所有已勾选供应商的详情（可滚动），每个供应商都包含完整用量信息：

- 套餐名称、状态、自动续费、到期时间
- 所有窗口（如 5 小时 / 本周 / 本月）：已用 %、剩余 %、进度条、重置倒计时 + 具体重置时间（每秒更新）
- OpenCode Go 额外展示「月度额度」趋势——标题显示月度已用百分比、Go 用量续费日期与预计达到上限日期（未触顶时显示月末预计百分比）；图表包含 50% 一档网格、实际曲线渐变填充、预测线/不确定性区间与斜线纹理、100% 月度上限虚线、触顶标记、X 轴日期条（高亮悬停日期与触顶日期）。额度仅按百分比展示（不同模型计价不同，不展示容易误解的美元额度金额）。鼠标悬停在图表上会显示竖线定位和浮层：实际点显示日期/星期、已用百分比、当天变化与请求数，预测区域显示日期/星期、预测百分比与预测区间
- 余额与明细（充值 / 赠金）；若接口返回费用 / 近 N 天用量也会展示
- 数据刷新时间；刷新失败时保留上次成功数据并标黄提示
- 底部两个复制按钮：**复制 API Key**、**复制 URL**（即该供应商配置的 API 接入地址），点击后 1.5 秒内显示「已复制」
- 右上角：手动刷新、打开设置

![MiniMax 详情](Docs/screenshots/preview-detail-minimax.png)
![DeepSeek 详情](Docs/screenshots/preview-detail-deepseek.png)
![OpenCode 详情](Docs/screenshots/preview-detail-opencode.png)

![合并布局面板](Docs/screenshots/preview-merged-panel.png)

**设置页**

- 菜单栏布局：分开 / 合并；合并时可在「默认供应商」中选择菜单栏显示的那一家
- 显示方式：已用百分比 / 剩余额度（按量计费供应商始终显示余额，不受此设置影响）
- 百分比窗口：自动（最接近用尽）/ 5 小时额度 / 周额度 / 月额度（决定菜单栏百分比按哪个窗口计算；供应商没有所选窗口时回退到最接近用尽的窗口；按量计费供应商仍显示余额）
- 自动刷新间隔：1 / 5 / 10 / 30 / 60 分钟（默认 5 分钟；只刷新菜单栏中显示的供应商）
- 供应商列表：勾选一个或多个在菜单栏显示；添加 / 编辑 / 删除；拖动供应商行即可调整显示顺序（菜单栏与合并面板同步生效）；支持四种类型
  - **DeepSeek**：按量计费，`GET /user/balance` → 余额
  - **MiniMax**：`GET /v1/token_plan/remains` → 5 小时 / 本周（需 Token Plan 订阅 Key，通常 `sk-cp` 开头）
  - **智谱 GLM Coding Plan**：`GET /api/monitor/usage/quota/limit` → 5 小时 / 本周
  - **OpenCode Go**：`GET /zen/go/v1/usage` → 5 小时 / 本周 / 本月；`GET /console/api/go/status` → 当前账期与趋势校准（界面只展示百分比）；`GET /console/api/v2/usage/export?range=90d` → 当前账期每日用量（聚合为月度趋势）；同时读取 Console 账户余额 `GET /console/api/billing/status`（USD，`prepaid` + `pay-as-you-go` 时展示；仅个人 API Key 可读余额，service account key 只显示订阅窗口；无 Go 订阅的按量计费账号直接显示余额）
- API URL 用于识别国内 / 国际区域（MiniMax `minimaxi.com` ↔ `minimax.io`、智谱 `open.bigmodel.cn` ↔ `api.z.ai`），同时就是「复制 URL」复制的内容
- 「从客户端导入」会自动检测本机可读取的常用客户端，只列出**真正能读到受支持供应商 + API Key** 的来源：
  - **ZCode**：`~/.zcode/v2/provider_config.json` + `~/.zcode/v2/config.json`（含内置 Coding Plan）
  - **WorkBuddy**：`~/.workbuddy/models.json`
  - **Claude Code**：`~/.claude/settings.json` / `settings.local.json` 的 `ANTHROPIC_*` 环境变量
  - **MiniMax Agent**：`~/.minimax/config.yaml` 的 `custom_provider`
  - 选择来源后会弹出供应商列表，**只导入用户勾选的条目**；已存在的供应商（按类型 + Key 判断）置灰显示「已存在」不可重复勾选；同类型默认只勾选第一个显示在菜单栏，其余可在列表里手动勾选
  - 不会显示读不到 Key 的客户端；例如 **TRAE** 的自定义模型 Key 由 TRAE 服务端加密保存（本地 `state.vscdb` 里只有密文），本机无法解密，因此不提供 TRAE 导入入口
- 开机自动启动（`SMAppService`）

![设置](Docs/screenshots/preview-settings.png)

**关于**

右键菜单 →「关于 QuotaBar」：展示应用图标与版本、开发者（林晓州）、个人网站、开源仓库 GitHub 地址、支持的供应商、MIT 协议说明与数据存储路径。

![关于](Docs/screenshots/preview-about.png)

## 构建

只需要 Command Line Tools（无需完整 Xcode）：

```bash
./Scripts/build.sh            # 生成 dist/QuotaBar.app（release，Universal：arm64 + x86_64）
open dist/QuotaBar.app
```

`Scripts/build.sh` 在 Apple Silicon 上会自动交叉编译 x86_64 并用 `lipo` 合成 Universal 二进制（最低系统 macOS 13）。

其它命令：

```bash
Scripts/build.sh --debug                  # 调试构建
swift build                               # 仅编译 debug 二进制
swift Scripts/make-icon.swift             # 重新生成图标 → Resources/AppIcon.iconset（再 iconutil -c icns 生成 .icns）
.build/debug/QuotaBar --preview /tmp/p    # 离屏渲染各视图 PNG（仅 debug 构建）
.build/debug/QuotaBar --selftest --zcode  # 用 ZCode 本机供应商实测四家接口，只打印用量摘要（不打印 Key）
.build/debug/QuotaBar --import-sources    # 列出当前检测到的可导入客户端与供应商（不打印 Key）
```

要开机自启，请把 `QuotaBar.app` 拖到「应用程序」文件夹后再在设置中打开。

## 首次使用

1. 打开 `QuotaBar.app`，首次启动会自动打开设置页
2. 点「从客户端导入」选择检测到的客户端（ZCode / WorkBuddy / Claude Code / MiniMax Agent），或点「添加供应商」手动选择类型并填写 API Key / API URL
3. 勾选要显示在菜单栏的供应商，关闭设置页即可看到数值；鼠标悬停查看详情，点底部按钮复制 API Key / URL

## 数据与隐私

- 所有请求直连各厂商官方 HTTPS 域名（DeepSeek `api.deepseek.com`；MiniMax 按 API URL 选 `api.minimaxi.com` / `api.minimax.io`；智谱 `open.bigmodel.cn` / `api.z.ai`；OpenCode `opencode.ai` 的 `/zen/go/v1/usage`、`/console/api/billing/status`、`/console/api/go/status`、`/console/api/v2/usage/export`），禁止 HTTP 与自动重定向，响应上限 1 MB；不经过任何第三方服务器，无遥测
- 所有数据只存放在本机一个目录：`~/Library/Application Support/QuotaBar/`（目录 `0700`）
  - `config.json`（`0600`）：供应商、API Key（**明文存储**，仅当前用户可读）、显示方式、刷新间隔
  - `cache.json`（`0600`）：最近一次用量快照（不含 Key），用于启动时立即显示上次数据、失败时保留旧值并标 stale
- 设置页「数据存储」区域会展示以上路径与权限说明；**点击任意一行即可打开**对应目录 / 配置文件 / 缓存文件（在访达或默认编辑器中），便于随时查看或备份
- 失败退避：连续失败按 10 分钟 → 30 分钟 → 60 分钟退避（手动刷新绕过退避）；绝不会用 0 冒充失败
- 「从客户端导入」只在你点击时读取上述固定路径的本地配置文件（单个文件上限 4 MB，只读、不修改源文件），并把匹配到的 Key 复制一份到 QuotaBar 配置（`0600`）；非 HTTPS 地址与无法识别的第三方中转域名会被跳过
- API Key 仅在点击「复制 API Key」时写入系统剪贴板；日志与界面均不打印完整 Key（设置页只显示 `sk-c••••1234` 掩码，编辑弹窗可点眼睛查看）
- 不请求任何系统权限（无辅助功能 / 位置 / 摄像头等）；仅「开机自动启动」使用系统登录项 API
- 完整安全审查报告见 [Docs/reports/security-review.md](Docs/reports/security-review.md)

## 已知限制与说明

- **费用 / 近 N 天用量**：数据模型与详情界面已预留 `cost`、`usage` 字段，DeepSeek / MiniMax / 智谱官方额度接口不返回这两项；OpenCode Go 的月度趋势来自 Console 的 `go/status` 与 90 天 usage export（导出中的每日金额为列表价，内部按 `go/status` 的当月用量比例等比校准后再转成百分比；预测线、波动区间与触顶日期为按近 3 个完整日加权日均的本地估算，仅供参考）
- **MiniMax** 只支持 Token Plan 套餐额度接口；按量计费的普通 Key 会返回 `no active token plan subscription`，详情框会原样提示
- 菜单栏百分比为「最接近用尽」窗口的数值；悬停详情可看到所有窗口
- 国内 / 国际区域由 API URL 的域名推断，不需要单独选择区域；如果账号与区域不匹配，会在详情框提示检查 API URL
- 仅支持上述四家有官方额度接口的供应商；其它聊天中转 / OpenAI / Anthropic 没有额度接口，不会出现在列表中
- **TRAE** 自定义模型的 API Key 由 TRAE 服务端加密保存，本地无法读取，因此不提供 TRAE 导入入口
- 启动时若有缓存快照会先显示旧值，再按刷新间隔更新

## License

[MIT](LICENSE)
