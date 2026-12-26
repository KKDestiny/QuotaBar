# QuotaBar 发布流程

每次发布新版本严格按以下顺序执行（用户确认的固定流程）：

1. **本机替换 Applications 里的旧版本**
2. **提交并 push 代码**
3. **在 GitHub 发布新版本**

> 约定：不跳过、不乱序；发布前先完成版本号、构建与验证。

## 0. 前置检查与版本号

```bash
cd /Volumes/workplace/workstation/pkc/QuotaBar
git status --short                 # 确认待发布改动
```

- 修改 `Resources/Info.plist`：
  - `CFBundleShortVersionString` → `X.Y.Z`
  - `CFBundleVersion` → 递增整数
- 同步更新仅用于预览 / 关于页的版本字符串：
  - `Sources/QuotaBar/App/Preview.swift` 里的 `AboutView(version: "...")`
- 如涉及权限、数据存储、导入来源或安全相关内容，同步更新 `README.md` 与 `Docs/reports/security-review.md`

## 1. 构建、验证与本机替换

```bash
# 构建 Universal（arm64 + x86_64）Release 应用包
./Scripts/build.sh

# 验证版本、签名、架构
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' \
  dist/QuotaBar.app/Contents/Info.plist
codesign -dv dist/QuotaBar.app 2>&1 | grep -E 'Identifier|Format|flags'
codesign --verify --deep --strict dist/QuotaBar.app
lipo -archs dist/QuotaBar.app/Contents/MacOS/QuotaBar

# Release 不应包含调试入口（全部应为 0）
B=dist/QuotaBar.app/Contents/MacOS/QuotaBar
for s in '--preview' '--selftest' '--import-sources' '--init-from-zcode' 'QUOTABAR_HOME'; do
  printf '%s: ' "$s"; strings "$B" | grep -c -- "$s" || true
done

# 可选：界面预览 / 真实接口自测（debug）
swift build && .build/debug/QuotaBar --preview /tmp/quotabar-preview
.build/debug/QuotaBar --selftest --zcode
```

**把最新版本替换到本机「应用程序」里的旧版本**（目录不存在则首次安装）：

```bash
pkill -x QuotaBar 2>/dev/null || true       # 先退出正在运行的旧版本
rm -rf /Applications/QuotaBar.app
ditto dist/QuotaBar.app /Applications/QuotaBar.app
# 核对 /Applications 中版本与签名
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/QuotaBar.app/Contents/Info.plist
codesign --verify --deep --strict /Applications/QuotaBar.app
```

## 2. 提交并 push 代码

```bash
git status --short
# 确认没有真实 API Key / 用户配置 / 缓存 / .env 进入版本库
git add -A
git commit -m "release: QuotaBar vX.Y.Z"
git push origin main
```

- 远端必须是 SSH：`origin = git@github.com:KKDestiny/QuotaBar.git`
  - 本机全局 git 配置把 `https://github.com/` 重写成了 `gh-proxy.com`，HTTPS push 会因缺少凭据失败；如 remote 被改写，用 `git remote set-url origin git@github.com:KKDestiny/QuotaBar.git` 修正。
- 提交前做一次敏感信息扫描（真实 Key 不得出现；预览截图里的 mock Key 除外）。

## 3. 在 GitHub 发布新版本

```bash
# 生成发布压缩包与 SHA256
rm -f dist/QuotaBar-vX.Y.Z.zip
ditto -c -k --keepParent dist/QuotaBar.app dist/QuotaBar-vX.Y.Z.zip
shasum -a 256 dist/QuotaBar-vX.Y.Z.zip

# 打 tag 并推送
git tag -a vX.Y.Z -m "QuotaBar vX.Y.Z"
git push origin vX.Y.Z

# 写 release notes 后创建 Release（附 zip 附件）
gh release create vX.Y.Z dist/QuotaBar-vX.Y.Z.zip \
  --title "QuotaBar vX.Y.Z" \
  --notes-file /tmp/quotabar-release-notes-vX.Y.Z.md

# 核对
gh release view vX.Y.Z -R KKDestiny/QuotaBar --json name,tagName,url,assets
```

Release notes 模板（保持与 v1.0.0 一致）：

- 版本号与更新内容
- 界面截图（`raw.githubusercontent.com/KKDestiny/QuotaBar/main/Docs/screenshots/...`）
- 系统要求：macOS 13+、Universal（Apple Silicon + Intel）、无额外权限
- 下载与安装：解压 `QuotaBar-vX.Y.Z.zip` → 拖入「应用程序」；ad-hoc 签名 + Hardened Runtime 的首次打开说明与 `xattr -dr com.apple.quarantine /Applications/QuotaBar.app`
- 安全审查报告链接
- **SHA256 (QuotaBar-vX.Y.Z.zip)** 必须与本地 `shasum -a 256` 一致
- 若有新的「从客户端导入」来源或接口限制，在已知限制中同步说明

## 发布后检查清单

- [ ] `/Applications/QuotaBar.app` 已是新版本且可正常启动
- [ ] `main` 已 push 到 `github.com/KKDestiny/QuotaBar`
- [ ] tag `vX.Y.Z` 已推送
- [ ] GitHub Release 已创建且附件 `QuotaBar-vX.Y.Z.zip` 存在
- [ ] Release notes 中的 SHA256 与附件一致
- [ ] 工作区干净（`git status` 无未提交改动）
