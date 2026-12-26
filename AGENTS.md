# QuotaBar 项目约定（AGENTS）

macOS 菜单栏 AI 用量 / 余额小组件，原生 Swift（AppKit + SwiftUI），macOS 13+，零第三方依赖。

## 目录

- `Sources/QuotaBar/App/`：入口、AppDelegate、状态栏控制器、Debug 预览
- `Sources/QuotaBar/Core/`：数据模型、网络与解析、4 家额度适配器、配置/缓存存储、多客户端导入器、自测
- `Sources/QuotaBar/UI/`：菜单栏自绘、悬停详情框、设置页、关于页
- `Docs/reports/security-review.md`：安全审查报告
- `Docs/RELEASE.md`：**发布流程（固定步骤，必须遵守）**
- `Docs/screenshots/`：README 引用截图（mock 数据，不含真实 Key）

## 常用命令

```bash
./Scripts/build.sh            # Release Universal 构建 → dist/QuotaBar.app
swift build                   # Debug 构建
.build/debug/QuotaBar --preview /tmp/p
.build/debug/QuotaBar --selftest --zcode
.build/debug/QuotaBar --import-sources
```

## 发布流程（用户指定顺序）

1. **先在本机用最新构建替换 `/Applications/QuotaBar.app` 里的旧版本**
2. **提交并 push 代码到 GitHub（`main`，SSH remote）**
3. **在 GitHub 发布新版本（tag + Release + zip 附件 + SHA256）**

完整命令、版本号要求与检查清单见 [Docs/RELEASE.md](Docs/RELEASE.md)。不要跳过或调整顺序。

## 注意事项

- 远端：`git@github.com:KKDestiny/QuotaBar.git`（本机 git 全局把 GitHub HTTPS 重写到 `gh-proxy.com`，HTTPS push 会失败，保持 SSH）。
- 禁止提交真实 API Key、用户配置/缓存、`.env`；`config.json` 位于用户 `~/Library/Application Support/QuotaBar/`，仓库里不得出现。
- 调试入口（`--preview` / `--selftest` / `--import-sources` / `--init-from-zcode` / `QUOTABAR_HOME`）只能在 `#if DEBUG` 内；发布前用 `strings` 扫描 Release 二进制确认为 0。
- 安全约束见 `Docs/reports/security-review.md`：HTTPS-only、官方域名固定、禁止重定向、响应上限 1 MB、配置文件 0600 / 目录 0700、导入器只读固定路径。
- 支持的导入客户端：ZCode / WorkBuddy / Claude Code / MiniMax Agent；TRAE 因为 Key 服务端加密、本地不可读，不提供入口。
