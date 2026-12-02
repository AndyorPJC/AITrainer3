# 人工智能训练师三级 · 离线刷题 App（iOS / IPA）

把两份 HTML 刷题系统打包成**一个 iPhone App**：首页列出两个界面版本，点进去就能用，**完全离线**，做题记录存在手机本地。

```
┌─────────────────────────────┐
│  🏠    [ 新版 | 经典 ]       │  ← 顶部切换栏（含状态栏安全区）
├─────────────────────────────┤
│                             │
│      当前版本刷题界面        │
│      （新版 / 经典）         │
│                             │
└─────────────────────────────┘
```

- **新版界面** = `人工智能训练师三级刷题系统_v3.html`（卡片式首页 · 5 个标签页）
- **经典界面** = `人工智能训练师三级_刷题系统.html`（仪表盘首页 · 4 个标签页）

两套题库都是 1081 题，界面风格不同，学习记录各自独立保存、互不覆盖。

---

## 目录结构

```
AITrainer3/
├─ www/                        网页部分（App 里的全部内容）
│  ├─ index.html               启动页 / 首页 + 顶部切换栏
│  ├─ app-a.html               新版界面（原 v3）
│  ├─ app-b.html               经典界面（原 刷题系统）
│  ├─ manifest.webmanifest     PWA 用（网页版）
│  ├─ sw.js                    PWA 离线缓存（网页版）
│  └─ icons/                   网页图标
├─ data/                       题库母本、ID 映射与更新流程（见 data/README.md）
├─ ios/                        原生壳（Xcode 工程，用 XcodeGen 生成）
│  ├─ project.yml              工程描述文件
│  ├─ Info.plist               App 名称、权限、启动屏
│  └─ Sources/
│     ├─ AppDelegate.swift
│     ├─ SceneDelegate.swift
│     ├─ WebViewController.swift   WKWebView + 文件导入 / 导出分享
│     ├─ LocalWebServer.swift      本地 127.0.0.1 静态服务
│     └─ Assets.xcassets/          App 图标
├─ scripts/make-icons.ps1      重新生成图标（Windows PowerShell）
├─ scripts/build-bank.mjs      题库生成与校验（只追加 / 不删除 / 不重排）
└─ .github/workflows/
   ├─ build-ipa.yml            ★ 云端编译出 IPA
   └─ pages.yml                可选：把网页版发布到 GitHub Pages
```

---

## 一、编译出 IPA（免费，不需要 Mac）

IPA 必须在 macOS 上编译。这里用 **GitHub Actions 的免费 macOS 机器**帮你编译，你在 Windows 上只负责上传和下载。

> 费用：公开仓库完全免费；私有仓库每月有 2000 分钟免费额度，一次编译约 3~6 分钟。

### 1. 建仓库并上传

在 GitHub 新建一个空仓库（不要勾选 README），然后二选一：

**方式 A：命令行（推荐，最不容易漏文件）**

```bash
cd AITrainer3
git init
git add .
git commit -m "AI 训练师三级 离线刷题 App"
git branch -M main
git remote add origin https://github.com/你的用户名/你的仓库名.git
git push -u origin main
```

**方式 B：GitHub Desktop**（图形界面，拖文件夹即可，能正确包含 `.github` 隐藏目录）

> ⚠️ 不建议用网页版 "Upload files" 拖文件夹：它经常会漏掉 `.github` 这类以点开头的目录，导致没有编译流水线。

### 2. 触发编译

1. 打开仓库页面 → 顶部 **Actions** 标签
2. 如果提示工作流被禁用，点 **I understand my workflows, go ahead and enable them**
3. 左侧选 **Build iOS IPA** → 右侧 **Run workflow** → 绿色 **Run workflow** 按钮
4. 等 3~6 分钟，列表里出现绿色 ✓

### 3. 下载 IPA

点进这次运行记录 → 页面最下方 **Artifacts** → 下载 `AITrainer3-unsigned-ipa.zip` → 解压得到：

```
AITrainer3-unsigned.ipa
```

这是一个**未签名**的 IPA，接下来用你自己的 Apple ID 签名安装。

---

## 二、安装到 iPhone（Windows + Sideloadly）

### 准备工作

1. 电脑装 **iTunes**（微软商店版即可）或 **Apple Devices** 应用 —— 提供 USB 驱动
2. 下载 **Sideloadly**：https://sideloadly.io （选 Windows 版）
3. 手机用数据线连电脑，手机上点「信任此电脑」

### 安装步骤

1. 打开 Sideloadly，`IPA` 一栏拖入 `AITrainer3-unsigned.ipa`
2. `Apple ID` 填你的 Apple ID（普通账号就行，不需要开发者账号）
3. 点 **Start**，输入 Apple ID 密码；如果开了双重认证，会提示输入 6 位验证码
4. 进度条走完，手机上出现 **AI训练师三级**
5. 首次打开会提示「未受信任的开发者」：
   **设置 → 通用 → VPN 与设备管理 → 开发者 App → 点你的 Apple ID → 信任**

### 免费 Apple ID 的限制（重要）

| 项目 | 限制 |
|---|---|
| 有效期 | **7 天**，到期 App 打不开，需要重新签一次 |
| 同时安装 | 最多 3 个自签 App |
| 每周新建 App ID | 最多 10 个 |

**到期后怎么续：** 用 Sideloadly 再签一次同样的 IPA，**覆盖安装**即可。

> 🔴 重签时**不要先删除 App**，直接覆盖安装，否则本地做题记录会一起被删掉。
> 保险起见，建议在应用里「设置 → 导出学习记录」定期存一份 JSON。

---

## 三、其他安装方式

| 方式 | 适合谁 | 说明 |
|---|---|---|
| **Sideloadly** | 大多数人 | Windows/Mac 都能用，免费 Apple ID 即可 |
| **AltStore / SideStore** | 想少插线的人 | 需要在电脑或同一 Wi-Fi 下常驻刷新，7 天自动续签 |
| **付费开发者账号（$99/年）** | 长期使用 | Ad Hoc 签名一次可用 1 年（最多 100 台设备）；或走 TestFlight 分发 |
| **TrollStore** | 系统版本合适的越狱环境 | iOS 14.0~16.6.1 等特定版本可永久安装未签名 IPA，不用签名、不过期 |

---

## 四、不想装 App？用网页版（PWA）

同一个 `www` 目录也能当网页用，iPhone 上「添加到主屏幕」后是全屏、离线的：

1. 仓库 **Settings → Pages → Source** 选 **GitHub Actions**
2. 等 `Deploy web version (PWA)` 跑完，访问 `https://你的用户名.github.io/你的仓库名/`
3. iPhone 用 **Safari** 打开 → 分享按钮 → **添加到主屏幕**

优点：不用签名、不会 7 天过期；缺点：本质是网页，没有原生分享/文件导入的完整体验。

---

## 五、改内容后怎么重新打包

| 想改什么 | 改哪里 |
|---|---|
| 题库内容（加题 / 改题） | 改 `data/question-bank.json` 后跑 `node scripts/build-bank.mjs --write`，详见 `data/README.md` |
| 换题库 / 换界面 | 直接替换 `www/app-a.html`、`www/app-b.html` |
| 首页文案、卡片名称 | `www/index.html` 里的 `APPS` 对象和卡片文字 |
| 手机上的 App 名称 | `ios/Info.plist` 的 `CFBundleDisplayName` |
| Bundle ID | `ios/project.yml` 的 `PRODUCT_BUNDLE_IDENTIFIER`（改了会装成另一个 App，旧记录不通用） |
| 图标 | 改 `scripts/make-icons.ps1` 后运行，或直接替换 `ios/Sources/Assets.xcassets/AppIcon.appiconset/` 里的 PNG |
| 版本号 | `ios/project.yml` 的 `MARKETING_VERSION`、`CURRENT_PROJECT_VERSION` |

改完 `git push`，Actions 会自动重新编译，再去 Artifacts 下载新的 IPA 覆盖安装即可。

> **替换 `app-a.html` / `app-b.html` 时注意**：这两个页面在 iframe 里运行，底部安全区用的是
> `calc(env(safe-area-inset-bottom,0px) + var(--sab,0px))`，`--sab` 由 `index.html` 动态算好再注入。
> 如果新文件里没有 `var(--sab,0px)`，底部标签栏会贴到屏幕最下沿（Home 指示条压住文字）；
> 反之如果在外层 iframe 上再加 `padding-bottom`，就会空出两条安全区（多一条白边）。
> 顶部同理：外壳顶栏已经占掉刘海安全区，iframe 里不能再直接用 `env(safe-area-inset-top)`，
> 否则内容会被顶下去一大截。`index.html` 会注入内层实测值 `--sat`，页面写成
> `max(0px, calc(env(safe-area-inset-top,0px) - var(--sat,0px)))` 即可抵消。

> **更新题库时注意（只追加 / 不删除 / 不重排）**：学习记录只按题目数字 ID 关联，不保存题干和选项。
> 追加新题必须接在末尾；改答案、改选项顺序、删除或中间插入都会让旧记录失真，生成器会直接拦截。
> 题库母本、ID 映射和完整流程见 `data/README.md`。

> **改答题逻辑时注意（选项打乱）**：选项顺序每次启动都会重新随机，所以**任何要保存的作答都必须存“原始选项序号”**。
> `S.rec[id].sel`、`S.exams[].ans`、`S.snap.ans` 存的都是原始序号，只在渲染时用 `permFor()` / `dispAns()` 换算成显示序号。
> 两者混用会出现“勾选跑到别的选项上”“回顾时自己的答案对不上”这类问题。

> **本地服务（白屏 / 127.0.0.1 报错）**：网页由 App 内置的 `127.0.0.1` 服务提供，见 `ios/Sources/LocalWebServer.swift`。
> 端口必须固定（origin 含端口，换端口等于换网站，localStorage 里的进度会“消失”）。
> 服务被系统回收时会自动在原端口重建；`index.html` 在 iframe 加载失败时会重试，
> 并通过 `webkit.messageHandlers.repair` 请原生立即重建服务，恢复后自动重新加载，不会再停留在浏览器的错误页上。

---

## 六、常见问题

**Q：编译失败怎么办？**
点进失败的运行记录，展开红色 ✗ 的步骤看日志。常见原因：
- 没有 `.github/workflows/build-ipa.yml`（上传时漏了）→ 用 GitHub Desktop 或命令行重新上传
- `www/` 里文件名被改过 → 检查 `app-a.html`、`app-b.html` 是否存在

**Q：打开 App 白屏？**
编译日志里有一项 `Verify bundled web assets`，它会检查网页是否真的打进了 App。若通过仍白屏，把 iPhone 连 Mac 用 Safari「开发 → 你的手机 → 网页检查器」查看报错。

**Q：Sideloadly 报证书错误 / 无法创建证书？**
1. 先在 https://appleid.apple.com 登录一次，完成双重认证
2. 换个网络（部分运营商网络会拦截）
3. 更新到最新版 Sideloadly 和 iTunes

**Q：提示 "maximum number of apps for free development profiles has been reached"？**
免费账号最多同时装 3 个自签 App，删掉不用的再签，或等 7 天。

**Q：学习记录会不会丢？**
- 不上传、不联网，只存在手机本地
- **重签覆盖安装**：记录保留
- **删除 App / 恢复出厂 / 换手机**：记录消失
- 建议定期在应用内「设置 → 导出学习记录」保存 JSON，换机后「导入学习记录」恢复

**Q：会消耗流量吗？**
不会。App 只在 `127.0.0.1`（手机自己）上读取本地文件，不访问任何网络。

---

## 七、实现说明（给想深究的人）

**为什么不用 `file://` 直接加载 HTML？**
WKWebView 对 `file://` 页面没有稳定的同源策略，`localStorage` 经常无法持久化，做题记录会丢。所以内置了一个极简 HTTP 服务（`LocalWebServer.swift`），把 App 包里的 `www` 目录挂在 `http://127.0.0.1:47821`，网页就拥有固定 origin，存储、历史记录、iframe 全部按标准网页行为工作。端口固定是为了保证每次启动的 origin 一致。

**为什么用 iframe 而不是两个页面？**
两个界面各自运行在独立文档里，CSS/JS 全局变量互不污染；切换时只是显示/隐藏，秒切且保留当前做题位置。

**为什么锁定浅色模式？**
两个界面本身是浅色设计，锁定后状态栏、启动屏、切换栏配色统一，不会出现半黑半白的割裂感。

**安全边界**
- 服务只监听回环地址 `127.0.0.1`，局域网内其他设备访问不到
- 只读 App 包内文件，路径做了 `..` 越权校验
- 无任何网络请求、无统计 SDK、无广告
