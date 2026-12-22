# MDreader — Markdown Reader（Android + macOS + Linux）

## 许可证

LL-mixed 的原创代码和文档以根目录的 `LICENSE`（MITNC-1.0）为准。SPDX 标识使用
`LicenseRef-MITNC-1.0`，Linux 和 TUI 的 Cargo 清单通过 `license-file` 引用同一文件。
保留第三方资源的原始许可和版权声明，更新内置依赖时同步核对 `THIRD_PARTY_NOTICES.md`。

各平台打包时从仓库根目录直接取 `LICENSE` 和 `THIRD_PARTY_NOTICES.md`，不得维护副本。
Android 放在 APK 的 `assets/`，macOS 放在 `MDreader.app/Contents/Resources/`（随 ZIP 和 DMG 分发），
Linux GUI、TUI 和 Windows 放在包根目录，与可执行文件同级。两份文件统一使用 LF。
GitHub Release 创建前用 `bash tools/check-release-notices.sh 平台 包路径` 逐字节校验，
缺失或不一致时中止发布。临时打包验证使用系统临时目录下的 `mdreader-packaging.XXXXXX`
隔离副本，验证后清理，保留原有分发目录。

## 项目目标

跨平台（Android + macOS + Linux）的 **Markdown 阅读器**。阅读界面只读，macOS 另提供基础纯文本编辑。核心价值：

1. **美观渲染**：把 `.md` 渲染成排版精良、支持代码高亮、表格、数学公式、任务列表、明暗主题的阅读界面。
2. **系统级文件打开者**：注册为 markdown 文件的默认打开方式之一。在微信、文件管理器、Finder 等处点开 `.md` 时，可选择本 app 打开。
3. **缓存与内容管理**：通过外部 app 打开的 md 会**自动缓存**到本 app 私有空间（持久化），并可按「日期 / 内容」浏览、搜索、删除、收藏。

## 技术栈与关键决策（含 why）

| 决策点 | 选择 | 为什么 |
| --- | --- | --- |
| 语言 | Kotlin | Android 官方首选，生态成熟 |
| UI 框架 | Jetpack Compose | 现代、声明式、默认美观、样板代码少；列表/导航/界面外壳全部用 Compose |
| Markdown 渲染 | **WebView + 本地 JS 引擎**（marked.js + highlight.js + KaTeX）+ 精修 CSS | 「美观」是最高准则。WebView 方案能稳定呈现表格/公式/代码高亮/任务列表，且一套 CSS 即可做到 GitHub 级排版；纯原生（Markwon）在表格与公式上成本高 |
| 最低 SDK | 24（Android 7.0） | 覆盖 ~98% 设备，且拥有现代 API |
| Target/Compile SDK | 34 | 当前主流 |
| 构建 | Gradle Kotlin DSL + Version Catalog（libs.versions.toml） | 现代、可复现、依赖集中管理 |
| 缓存元数据 | Room | 需按日期/内容查询与观察，关系型数据库最合适 |
| 缓存正文 | App 内部存储文件（每条一份 `.md`） | 正文体积可变，不适合塞进 DB；文件按 id 命名 |
| 内容去重 | 正文 SHA-256 作为唯一键 | 同一文件多次打开不重复占用空间 |
| macOS 语言 | Swift | 原生体验最佳；WKWebView 是桌面最强 WebView，能零成本加载同一套 `shared/render` 资源，保住「WebView + 精修 CSS = 美观」的核心路线 |
| macOS 缓存 | SwiftData 元数据固定落 `Application Support/MDreader/library.store`，正文落 `Application Support/MDreader/docs/<uuid>.md` | 禁止使用未限定归属的 SwiftData `default.store`，避免非沙盒 App 与其他应用撞库；启动时以正文缓存为兜底恢复缺失索引，保证已打开文档不会因元数据故障从「库」消失 |
| macOS UI | SwiftUI | 声明式、与系统外观融合 |
| macOS 工程 | Xcode + xcodegen（`project.yml` 声明式） | `.xcodeproj` 为生成物（gitignore）；project.yml 可 diff、可复现，贴合「命令行入口」准则 |
| Linux 语言 | Rust | 类型安全、零成本抽象、单二进制分发；`cargo` 统一 build/test，符合「命令行入口」准则 |
| Linux UI | GTK4 | Linux 原生工具包，与 GNOME/系统主题（明暗）融合 |
| Linux 渲染 | **WebKitGTK 6**（webkitgtk-6.0） | 与 macOS WKWebView **同属 WebKit**，共享 `window.webkit.messageHandlers` 桥接 API，JS 桥近乎逐字复刻；Linux 桌面原生 WebView |
| Linux 缓存 | SQLite（rusqlite，bundled） | 关系型查询/观察最合适（对应 Android Room / macOS SwiftData）；bundled 省运行时依赖 |
| Linux 工程 | `cargo` + `build.rs`（GResource 内嵌 `shared/render`） | 原生构建工具、可复现；对齐 gradle/xcodegen 取向 |
| Windows 语言/UI | C# / WinUI 3（Windows App SDK **1.8.x**，.NET 8 LTS） | Windows 最原生栈；延续「每端选该平台最强原生栈」（对应 macOS=SwiftUI、Linux=GTK4）；控件齐全，符合「美观是最高准则」。WASDK 必须 ≥ 1.6：1.5 的 `Microsoft.WinUI.dll` 自带一份 WebView2 Core 类型，与显式引用的 WebView2 SDK 重名冲突（CS0433），1.6 起才改为引用 WebView2 SDK |
| Windows WebView | **WebView2**（Edge Chromium，Win10 1809+ 预装 runtime） | 微软官方桌面 WebView 事实标准；与 WKWebView / WebKitGTK 并列，各端原生 WebView |
| Windows 缓存 | `Microsoft.Data.Sqlite` + 手写 SQL（对应 rusqlite） | 正文落 `%LOCALAPPDATA%\MDreader\docs\<uuid>.md` + SHA-256 去重；安装目录与数据目录同为该路径 |
| Windows 图标 | `scripts\make-icon.ps1` 由 macOS AppIcon PNG 合成 `Assets\app.ico`（`ApplicationIcon`；同时复制到输出目录供运行时使用） | 与 Linux「复用 macOS PNG」一致。exe 内嵌图标供任务栏、`.md` 关联与开始菜单快捷方式使用；窗口自身不带图标，标题栏须由 `AppWindow.SetIcon` 显式指向同一个 `.ico`，否则显示系统默认图标 |
| Windows 工程 | `.sln` + `csproj`（SDK-style，unpackaged）；便携 zip（self-contained：自带 .NET 运行时 + Windows App Runtime） | `dotnet build/test/publish` 统一命令行入口；解压即用、免签名，目标机免装运行时与框架包，对齐 Linux `install.sh` 模式 |
| 跨端复用 | **monorepo：`android/` + `macos/` + `linux/` + `windows/` + `shared/`** | `shared/render/`（index.html / render.js / CSS / marked / highlight / KaTeX / mermaid）是渲染资源**唯一来源**，四端构建各自打包；纯工具逻辑（SvgGuard / MermaidFenceNormalizer / ContentHash / DateBuckets 等）各端重写，不跨语言共享 |

> 这些决策是默认方案，若有更好的第一性路径直接提出来改文档、再改实践。

## 目录结构约定

```
MDreader/
├── AGENT.md                       # 本文件：项目约定
├── Makefile                       # 仓库根目录命令，make install-macos 本地更新
├── android/                       # Android 工程（完整 Gradle，独立根）
│   ├── settings.gradle.kts
│   ├── build.gradle.kts
│   ├── gradle/libs.versions.toml  # 依赖版本目录
│   ├── gradle/wrapper/            # Gradle Wrapper
│   ├── gradlew, gradlew.bat
│   └── app/
│       ├── build.gradle.kts       # assets.srcDir 指向 ../../shared
│       ├── proguard-rules.pro
│       └── src/
│           ├── main/
│           │   ├── AndroidManifest.xml
│           │   ├── java/com/mdreader/   # 源码，包名 com.mdreader
│           │   │   ├── MainActivity.kt
│           │   │   ├── ui/              # Compose 界面（主题、组件、屏幕）
│           │   │   ├── data/            # Room 实体、DAO、数据库、仓库
│           │   │   ├── render/          # WebView 渲染器与资源装载
│           │   │   └── util/            # 工具（哈希、时间格式化等）
│           │   └── res/                 # 图标、字符串、主题等资源
│           └── test/                    # 单元测试（JVM）
│               └── java/com/mdreader/
├── macos/                         # macOS 工程（xcodegen 声明式）
│   ├── project.yml                # 工程声明（唯一来源）
│   ├── scripts/                   # build.sh 打包分发，MacInstaller.swift 负责本地安装与重启
│   ├── MDreader.xcodeproj         # 生成物（gitignore）
│   ├── MDreader/                  # Swift 源码
│   │   ├── MDreaderApp.swift      # @main 入口
│   │   ├── ContentView.swift      # 主窗口
│   │   └── render/                # WKWebView 渲染 + Swift 版工具逻辑
│   └── Tests/                     # XCTest 单元测试
├── linux/                         # Linux GUI 工程（cargo + GTK4 + WebKitGTK6）
│   ├── Cargo.toml                 # cargo = build + test 入口；feature=gui（默认），依赖 tui 的 mdreader_core lib
│   ├── build.rs                   # 编译 render.gresource.xml 内嵌 ../shared/render（gui only）
│   ├── resources/                 # render.gresource.xml、icons
│   ├── data/                      # .desktop（GUI StartupWMClass=mdreader + TUI Terminal=true）、.metainfo.xml
│   ├── scripts/install.sh         # 用户级安装：GUI（binary+.desktop+icons+metainfo）/ --tui（binary+.desktop）；--set-default / --uninstall
│   ├── scripts/build-tui.sh       # 构建 TUI（在 ../tui 下）+ strip + 版本化 tarball → outputs/
│   └── src/                       # Rust 源码（GUI app + 共享 lib：render / store / util）
│       └── render/                # WebKitWebView 渲染（gui）+ Rust 版工具逻辑（共享）
├── tui/                           # 跨平台 TUI 工程（纯 Rust，macOS/Linux；lib = mdreader_core，bin = mdreader-tui）
│   ├── Cargo.toml                 # lib（mdreader_core）+ bin（mdreader-tui），无 GTK/WebKit 依赖
│   └── src/                       # lib + tui app（render / store / util，与 linux 共享同一份逻辑）
├── windows/                       # Windows 工程（dotnet + WinUI 3 + WebView2）
│   ├── MDreader.sln
│   ├── MDreader/                  # C# 源码（App / MainWindow / LibraryModel）
│   │   ├── MDreader.csproj        # unpackaged；shared/render 作 render/ Content 复制；EnableMsixTooling 必须为 true
│   │   ├── Assets/app.ico         # 应用图标（make-icon.ps1 生成，入库）
│   │   ├── SplitterBar.cs         # 侧栏/正文分隔条（WinUI 3 无内置 GridSplitter）
│   │   ├── Render/                # WebView2 + BridgeShim（mdreaderNative）+ Payload + Preprocess + Outline + RendererUrl
│   │   ├── Store/                 # DocRepository(Sqlite) / DocStore / Session/Zoom/Settings
│   │   └── Util/                  # ContentHash / SvgGuard / MermaidFence / Fence / Titles / DateBuckets
│   ├── MDreader.Tests/            # xUnit 单测（向量对齐 Rust/Swift）；不放 UseWinUI
│   └── scripts/                   # build.ps1（self-contained zip）/ install.ps1（用户级安装 + .md 关联）/ make-icon.ps1（图标）
├── shared/                        # 跨端 common，渲染资源唯一来源
│   ├── render/                    # index.html / render.js / render.css / marked / highlight / KaTeX / mermaid
│   └── sample.md                  # 内置样例文档
├── docs/                          # 设计文档、截图（可选）
└── tools/                         # 辅助脚本
```

> Android 经 `app/build.gradle.kts` 的 `assets.srcDir` 把 `shared/` 作为 assets 根（→ APK 内 `assets/render/*`、`assets/sample.md`）；macOS 经 `project.yml` 的 folder reference 引 `../shared`（→ bundle 内 `Resources/shared/*`）；Linux 经 `build.rs` 遍历 `../shared/render` 编进 GResource，由 `mdreader://` 自定义 scheme 同源加载（WebKitGTK 不支持 `resource://` 加载 web 内容，故自定义 scheme 等价于 macOS bundle / Android asset）。三端各自处理自己的 bundle 路径，`shared/` 是物理唯一来源。

命名约定：包 `com.mdreader`；类名 PascalCase；资源 snake_case；代码与变量英文，注释/文档/commit message 之外的面向用户文本中文。

## 构建与验证流程

- **每次功能改动后必须能通过构建**。
- **任何功能都必须有命令行入口 + 测试用例**（见全局准则）：纯逻辑（哈希、文件名、模板拼装、SVG/Mermaid 预处理等）走单元测试；UI/Intent 行为留 instrumentation 测试或手动验证清单。
- **每次改动后完整通过所有测试用例**，再提交。
- 工具链：JDK 17（`JAVA_HOME` 指向 JDK 17；本机用 `/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`）+ Android SDK（`ANDROID_HOME` 指向 SDK 根，含 platform-tools、platforms;android-34、build-tools;34.0.0）。
- Windows 工具链：.NET 8 SDK + WebView2 Runtime（Win10/11 预装），**无需 Visual Studio**。本机的 .NET 8 SDK 是用户级安装 `C:\Users\ll\.dotnet`，不在系统 PATH 上（PATH 里的 `dotnet` 仍是 6.0）——跑 `windows/` 下任何命令前先把该目录放到 PATH 最前面。

**Android**（在 `android/` 下）：
```
./gradlew assembleDebug              # 出 APK
./gradlew :app:testDebugUnitTest     # JVM 单测
```

**macOS**（在 `macos/` 下，需 `brew install xcodegen`）：

版本号以 `macos/project.yml` 的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION` 为唯一来源；生成的 Info.plist 必须分别通过 `$(MARKETING_VERSION)` 和 `$(CURRENT_PROJECT_VERSION)` 引用，禁止依赖 XcodeGen 默认版本或手改生成物。发布时递增构建号，并核对构建出的 `.app` 实际版本。

本地编译、安装和重启统一在仓库根目录执行 `make install-macos`。先运行共享渲染器与 macOS 测试，构建 Release，校验暂存副本后正常退出已安装版及本仓库的运行实例。首次安装直接移入，更新时在 `/Applications` 同卷原子交换。验证新进程从安装路径启动后将旧版移入废纸篓。启动失败时恢复旧版，禁止强制退出、改写用户文档库或清空分发目录。安装测试使用临时目录和模拟的进程操作。构建日志与安装工具放在 `macos/build/`，可随构建缓存清理。

```
xcodegen generate
xcodebuild -project MDreader.xcodeproj -scheme MDreader -configuration Debug -destination 'platform=macOS' build
xcodebuild -project MDreader.xcodeproj -scheme MDreader -destination 'platform=macOS' test
```

**共享渲染器与发布包校验**（在仓库根目录，打包校验测试使用 Bash、tar、zip 和 unzip）：
```
node --test shared/render/render.test.js
node --test tools/check-release-notices.test.js
```

**Linux**（在 `linux/` 下，GUI 需 `libgtk-4-dev` + `libwebkitgtk-6.0-dev`，Rust ≥ 1.74）：
```
cargo build --release          # 出 GUI 二进制 mdreader（默认 feature=gui）
cargo test                     # 纯逻辑单测（hash / fence / svg / mermaid / cache …）
cargo run -- path/to/file.md   # CLI 入口：打开 .md
./scripts/install.sh           # 装进 GNOME 应用列表 + 注册为 .md handler（用户级，免 root）
./scripts/install.sh --set-default   # 同时设为 .md 默认打开方式
```

**Linux TUI**（在 `tui/` 下构建，**纯 Rust，无 GTK/WebKit 依赖**，可在任意能跑 cargo 的平台构建；发布脚本在 `linux/scripts/`）：
```
cd tui
cargo build --release                         # 出 TUI 二进制 mdreader-tui
cargo test                                    # 同一套单测（与 GUI 共享：hash / fence / svg / mermaid / cache …）
cargo run --bin mdreader-tui -- path/to/file.md
cd ../linux
./scripts/build-tui.sh                        # 构建 + strip + 打版本化 tarball 到 outputs/
./scripts/install.sh --tui                    # 用户级安装：binary + Terminal=true .desktop
```
TUI 是独立 crate（`tui/`），与 GUI 共享 `mdreader_core` 纯逻辑层（缓存/会话/主题/渲染预处理），在无桌面环境（headless / SSH）也能用。

**Windows**（在 `windows/` 下，需 .NET 8 SDK，最低 Win10 1809）：
```
dotnet build MDreader.sln -c Release          # 构建
dotnet test MDreader.sln                       # xUnit 单测（向量对齐 Rust/Swift）
.\scripts\build.ps1                            # 出 self-contained 便携 zip（自带 .NET + Windows App Runtime，内含 install.ps1）
.\scripts\install.ps1 -Source .\publish        # 用户级安装：复制到 %LOCALAPPDATA%\MDreader + 注册 .md 关联（HKCU，免管理员）
.\scripts\install.ps1 -Source .\mdreader-windows-x64.zip   # 或直接从 zip 安装（解压后在包内运行 install.ps1 同理）
.\scripts\install.ps1 -SetDefault              # 注册后引导系统设置选默认（UserChoice 限制，无法静默）
.\scripts\install.ps1 -Uninstall               # 卸载：删程序文件与本应用注册项，保留缓存库（-PurgeData 连缓存一起删）
```
实测得出的硬约束：
- `build.ps1` 里的 `-p:Platform=x64 -p:WindowsAppSDKSelfContained=true` 不可省：self-contained 模式拒绝 `Platform=AnyCPU`，且缺后者时 zip 不带 Windows App Runtime。
- `MDreader.csproj` 的 `EnableMsixTooling` 必须为 `true`（即使 unpackaged）：否则应用 PRI（编译后的 XAML）不进发布产物，启动即 `0xC000027B`。
- 含中文的 `.ps1` 必须存为 **UTF-8 with BOM**：Windows 自带的 PowerShell 5.1 对无 BOM 文件按 ANSI 解码，会把换行并入注释而报语法错误。
- `install.ps1` 绝不能对已存在的注册表键 `New-Item -Force`（会重建键、清空其它程序在 `.md\OpenWithProgids` 下的登记），只增改 `MDreader.md` 自己的值。
- 未打包的 WinUI 3 窗口自身不带图标（`WM_GETICON` 为空）：标题栏显示系统默认图标，而任务栏取 exe 内嵌图标，两者对不上。窗口构造时必须 `AppWindow.SetIcon` 指向输出目录里的 `Assets\app.ico`。
- 导航守卫（`NavigationStarting` / `NavigationCompleted`）判定渲染页必须忽略 fragment 与 query（`RendererUrl.IsPage`）：点过文内 `#` 链接后页面 URL 是 `…/index.html#xxx`，整串比较会把随后的 reload 当成外部链接取消并交给系统浏览器，即使刷新完成也不重新注入 payload（白屏）。

Windows 端本地 macOS/Linux 无法 build（WinUI 3/WebView2 仅 Windows），验证走 `.github/workflows/windows-ci.yml`（push 触发 `dotnet build` + `dotnet test`）。

## 增量交付里程碑

每个里程碑：实现 → build 通过 → 测试通过 → git 提交 → 继续。

1. **M1 脚手架**：Gradle 工程、空 Activity、能 `assembleDebug` 出 APK、能装、能跑。
2. **M2 渲染内核**：WebView + 本地 JS/CSS，能渲染内置样例 md，明暗主题。
3. **M3 文件打开者**：Manifest 注册 intent-filter，能从外部打开 `.md`/`text/markdown`。
4. **M4 缓存层**：Room 元数据 + 内部存储正文 + SHA-256 去重，打开即缓存。
5. **M5 内容管理**：列表（按日期分组）、搜索、详情、删除、收藏。
6. **M6 图标与发布**：应用图标、名称、Release APK。

### macOS 里程碑（SwiftUI + WKWebView，复用 shared/render）

1. **MM1 脚手架**：xcodegen 工程、空 SwiftUI 窗口、`xcodegen generate && xcodebuild build` 出 `.app`。✅
2. **MM2 渲染内核**：WKWebView 加载 `shared/render`，渲染内置样例 md，明暗主题。✅（Swift 版 SvgGuard / MermaidFenceNormalizer + XCTest 已对齐 Android 行为）
3. **MM3 文件打开者**：Info.plist 注册 `.md` UTI，Finder「打开方式」、拖拽打开。✅（`CFBundleDocumentTypes` + `UTImportedTypeDeclarations` 声明 `com.mdreader.markdown`；`.onOpenURL` 处理 Finder/双击打开、`.onDrop` 处理拖拽；`ReaderModel` 文件读取有单测）
4. **MM4 缓存层**：SwiftData/CoreData 元数据 + App Support 正文 + SHA-256 去重（对应 Android ContentHash/DocRepository）。✅（SwiftData `@Model CachedDoc` + `DocStore` + `DocRepository`；元数据使用专属 `Application Support/MDreader/library.store`，禁止使用全局 `default.store`；启动时自动从 `docs/<uuid>.md` 恢复缺失索引；`deploymentTarget` 提到 macOS 14；打开/拖拽即缓存落盘）
5. **MM5 内容管理**：Sidebar 列表（按日期分组）、搜索、详情、删除、收藏（对应 Android DateBuckets/Titles/Library）。✅（`NavigationSplitView` + `LibraryView`；`DateBuckets`/`Titles` Swift 移植；右键 contextMenu 删除/收藏；repository 返回值类型 `DocInfo` 避免 SwiftData fault）
6. **MM6 图标与发布**：应用图标、名称、Release `.app` / DMG。
7. **MM7 源文件变更追踪（auto-reload）**：当前打开的 `.md` 被外部编辑器修改后自动重载渲染。✅（`SourceFileWatcher` 封装 `DispatchSource`，**per-window** 监听 `ReaderModel.currentSourceURL`；复用幂等的 `DocRepository.refreshFromSource(id:)`——hash 比对，未变不刷新；`.write`/`.extend` 经 0.25s debounce 触发一次 reload，`.delete`/`.rename`（原子保存/删除）尝试 reopen 同 path 重建 source，文件永久消失则自我 cancel；回调在私有 serial queue，`@Published` 写一律切回主线程。`ReaderModel` 新增 `currentDocID`（统一覆盖 file/drag-drop/library 三入口，原 `selectedDocID` 仅库内高亮用）；reload 走轻量路径——直接更新 `markdown`+`resetOutline`+`refreshDocs`，**不**走 `openCached` 以保住 scroll/zoom/outline。Linux/Android/Windows 暂不做，保持各自现状。）

**大纲（Outline）**：sidebar 顶部「库/大纲」切换；大纲数据来自 render.js 的 DOM 标题（`indexHeadings`/`onActiveHeading`/`scrollToHeading`，与 Android 共享零改动），点击跳转 + 滚动高亮当前标题（对应 Android `OutlineDrawer`）。macOS 大纲行必须使用具备 press action 的原生 `Button` 语义；每次点击都是独立导航事件，重复点击同一标题以及切换文档后点击相同 index 都必须再次执行，禁止仅按标题 index 去重。

macOS 大纲失效判断统一放在 Markdown 正文变化处；重复打开、重新载入或从源刷新未变正文时，保留已有大纲和当前章节高亮，禁止清空后依赖一次不会发生的重绘。正文变化时清空旧大纲和待处理导航，由新渲染结果填充；正文与主题都相同但源目录变化时，也必须重新渲染以重建本地资源解析。

**文档内链接（In-document Links）**：`shared/render/render.js` 必须为没有显式 `id` 的 Markdown 标题生成稳定、去重的 GitHub 风格 slug，并保留原始 HTML 标题的显式 `id`。正文中的 `#fragment` 链接必须在当前文档内滚动到对应标题或 `<a name>` 锚点；重复点击同一链接、百分号编码的 Unicode fragment 和重复标题都必须工作。侧栏大纲按标题 DOM 顺序滚动，禁止通过覆盖标题 `id` 维护自身索引。共享行为通过 `node --test shared/render/render.test.js` 验证。

**缩放（Zoom）**：工具栏 −/百分比/+/重置 + 快捷键 ⌘+/⌘−/⌘0；WKWebView `pageZoom` 缩放正文，outline 字体同步缩放（30%–300%）。

**macOS 文档统计（Statistics）**：在标题栏右侧、正文查找按钮之前展示当前 Markdown 的字符数、行数、阅读页数和预估阅读时间，每个文档 tab 独立维护。字符数按 Unicode 字素计数，包含 Markdown 语法、空格及换行（CRLF/CR 统一为 LF）；行数包含空行，空文档为 0 行，末尾换行不额外增加一行。阅读页数为最终渲染高度除以当前正文视口高度并向上取整，至少 1 页；缩放、窗口调整、图片和 Mermaid 异步布局变化时自动更新。阅读时间从渲染后的可见正文估算，包含代码和图中文字，排除隐藏文本、Markdown 语法及链接目标；按中日韩字符 500 字/分钟、其他文字 200 词/分钟累计，界面向上取整到分钟并明确标记为估计值。鼠标悬停显示精确数值和计算口径；外部网页停用 Markdown 统计。禁止通过轮询或每次滚动重算全文。CLI `MDreader --stats PATH [--viewport WIDTHxHEIGHT] [--zoom FACTOR]` 使用同一渲染器输出 JSON，默认正文视口为 800×600、缩放为 1，参数、读取和渲染失败必须反馈到 stderr 并返回非零退出码。

统计文字必须与原生工具栏的圆角边缘保留安全内边距；窄窗口使用紧凑数值，文字不得贴边或溢出。

**macOS 正文查找（Find）**：每个文档 tab 独立保存页内查找状态；工具栏和 `⌘F` 打开并聚焦搜索栏，输入后对渲染后的可见正文执行不区分大小写的字面匹配，显示当前项/总数并高亮；回车、`⌘G` 查找下一处，`⇧回车`、`⇧⌘G` 查找上一处，首尾循环，Esc 关闭并清除高亮。匹配支持跨行内格式的文字，禁止改写正文 DOM 或源 Markdown。重新渲染后自动更新结果；导航到外部页面时停用正文查找。CLI `MDreader --find KEYWORD PATH` 打开指定 Markdown 并显示预填关键词的搜索栏，参数和文件读取错误必须明确反馈。

**窗口标签与会话（Window Tabs / Session）**：原生 tab 仍由多个 SwiftUI `WindowGroup(for: UUID.self)` 文档窗口组成，但禁止遍历或修改 `NSApp.windows`。每个 `ContentView` 必须通过 `DocumentWindowProbe` 登记其确切 `NSWindow`，`WindowTabber` 只接受已登记且带标题栏的非 `NSPanel` 文档窗口，并按文档 UUID 配对后调用 `addTabbedWindow`；Tooltip、Settings、About 等临时窗口不得进入标签协调器。`SessionStore` 按窗口记录全部打开文档和当前文档，关闭 tab 时移除、应用退出时保留，并兼容旧版仅含 `lastDocID` 的 `session.json`；启动时过滤已删除文档并恢复其余 tabs。

**WebView 重载语义（Reload）**：Swift `ReaderModel` / `MarkdownWebView.Coordinator` 是当前文档 payload 的唯一权威来源。document-start bridge 只能安装无内容的静态 API，不得嵌入创建 WebView 时的 Markdown 快照；每次 `shared/render/index.html` 导航完成都必须重新注入当前 payload 并渲染，以覆盖 WKWebView 右键 Reload、Reload From Origin（丢弃缓存/中间态）和从外部链接返回文档。首次加载后的 renderer reload 必须先通过 `ReaderModel` 同步重读源 Markdown，不能依赖文件监听一定送达；即使 Markdown 正文未变，也必须重新解析本地图片/SVG 依赖。http(s) 等外部页面禁止注入本地文档内容。

**macOS 本地图片解析**：Markdown 图片语法与原始 HTML `<img src>` 使用同一套资源解析规则；相对路径以源 `.md` 所在目录为基准。可读取的本地图片必须改写为仅当前 WebView 可访问的随机 token URL，由 `WKURLSchemeHandler` 从内存白名单返回图片数据；禁止把大图片 Base64 内联进 Markdown payload，也禁止通过扩大 `WKWebView.loadFileURL` 的读取范围访问源目录或文件系统根目录。重复引用同一图片时复用 token 和内存数据；重新载入时必须重建白名单以读取最新资源。无法读取的资源保留原始引用，供渲染层展示缺失状态。

**macOS 本地链接导航**：Markdown 链接和原始 HTML `<a href>` 的相对本地路径必须以当前源 `.md` 所在目录为基准，禁止按 App Bundle 内的 `shared/render` 目录解析。链接到 Markdown 文档时，先缓存目标文档，再通过已登记的文档窗口在新原生 tab 中打开，以保留当前文档及阅读位置；链接到其他现存本地文件时交给 macOS 默认应用。页内 `#fragment` 保持 WebView 原生跳转，`http(s)` 保持现有的 WebView 导航和“返回文档”行为。路径不存在、Markdown 无法读取或系统没有可用打开者时，界面必须明确反馈原因和目标路径，禁止静默失败。

本地文件打开请求必须来自隔离脚本环境中的真实用户点击。原生侧必须核对发送消息的 WebView、主框架、发起页和当前页，只有两处 URL 均指向应用内置的 `shared/render/index.html` 时才允许打开；允许页内锚点，拒绝外部页面、同名本地文件、子框架和页面脚本直接发送的请求。

**macOS 库源路径**：库列表项必须在标题下展示源文件的标准化绝对路径，窄侧栏使用中间截断并通过 tooltip 提供完整路径；无 `sourceURI` 的记录显示“仅缓存副本”。右键菜单必须提供“复制路径”和“在 Finder 中显示”：复制路径在源文件已删除时仍复制记录的绝对路径；Finder 定位要求源文件仍存在，失败时显示原因和目标路径；无源路径时两项均禁用。App 可执行文件必须提供对应的 `--copy-path PATH` 和 `--open-location PATH` 命令行入口。

**macOS 当前文档路径操作**：右上角工具栏提供“复制绝对路径”和“在 iTerm2 中打开所在目录”。路径取自当前标签页本次打开的源文件，包含从 Finder 拖入的文件。打开库记录时沿用记录的源路径，即使文件已删除也能复制。无源路径或正在浏览外部网页时禁用两项。每次打开终端均以源文件的父目录新建 iTerm2 会话，直接传递目录 URL，不拼接 shell 命令。目录不可用、未安装 iTerm2 或启动失败时显示原因和目录。命令行使用 `--copy-path PATH` 和 `--open-iterm PATH`，参数均为源文件路径。

**macOS 基础编辑**：工具栏“编辑”优先用已配置的外部应用打开源文件。未配置时打开当前标签页的内置纯文本编辑器，编辑 Markdown 原文，支持撤销、重做和 `⌘S`。编辑草稿与阅读内容隔离，显式保存后更新源文件、阅读内容和库缓存。放弃修改需确认。源文件已被外部修改时保留草稿并提示另存，禁止静默覆盖。没有源文件时通过保存面板另存为 Markdown。浏览外部网页时停用编辑。`MDreader --edit PATH` 直接打开内置编辑器。

内置编辑器保存和另存草稿时保留源文件原有的 UTF-8 BOM，无 BOM 的文件不添加。BOM 不计入正文。编辑期间外部程序增删 BOM 或改动正文时，原地保存仍须提示冲突。

**macOS 文件导出语义（Save As / PDF）**：阅读界面的“另存为…”通过系统 `NSSavePanel` 将 `ReaderModel.markdown` 的 UTF-8 原文导出为 `.md` 副本，不改变当前文档的 `currentSourceURL`、缓存 UUID 或文件监听关系，默认文件名由当前标题生成，快捷键为 `⇧⌘S`。Markdown 另存为使用保存型图标；“导出 PDF”必须使用文档/PDF 语义图标，禁止复用会被理解为保存源文件的 `square.and.arrow.down`。PDF 导出必须在生成前从最终 DOM 采集 `h1…h6` 的标题、层级和纵坐标，生成后用 PDFKit 写入可跳转的 `PDFOutline`；书签层级以最近的较低级标题为父级，跳级标题不得丢失，空标题不生成书签。

PDF 保存面板默认使用当前源文件名，仅将最后一个扩展名替换为 `.pdf`，保留文件名中的其他点号。无源文件名时使用当前文档标题，空标题回退到 `MDreader.pdf`。`MDreader --pdf-name PATH` 输出同一规则生成的默认文件名。

### Linux 里程碑（Rust + GTK4 + WebKitGTK6，复用 shared/render）

1. **LM1 脚手架**：cargo 工程、空 GTK4 窗口 + WebKitGTK6、`build.rs` 把 `../shared/render` 编进 GResource，`mdreader://` 自定义 scheme 同源加载；`cargo build` 出二进制。✅（已验证：sample.md 经 marked + highlight + KaTeX + Mermaid + inline-SVG + 表格 + 任务列表完整渲染）
2. **LM2 渲染内核**：`mdreaderNative` 桥（复刻 macOS bridgeScript）+ payload；明暗主题。移植纯逻辑 + 单测对齐 macOS：`content_hash`（SHA-256 向量）/ `svg_guard` / `mermaid_fence` / `fence`。✅
3. **LM3 文件打开者**：`GApplication::open` 处理 `.md` 参数；`.desktop` `MimeType=text/markdown;` + `xdg-mime`；窗口 drop + webview drop script。✅
4. **LM4 缓存层**：rusqlite 元数据 + `$XDG_DATA_HOME/MDreader/docs/<uuid>.md` 正文 + SHA-256 去重（对应 macOS `CachedDoc`/`DocRepository`）；移植 + 单测。✅
5. **LM5 内容管理**：`Paned` sidebar（库/大纲 `Stack`+`StackSwitcher` 切换）+ 日期分组列表 + 搜索 + 右键菜单（新窗口/刷新/收藏/删除）；大纲（DOM 标题 + 滚动高亮 + 字体随缩放）+ 缩放（工具栏 −/百分比/+/重置 + Ctrl±0 + Ctrl 滚轮 + 按 content-hash 持久化）；session restore。对应 macOS `LibraryView`/`OutlineView`/Zoom。✅
6. **LM6 图标与发布**：图标（复用 macOS PNG，打进 GResource；启动时 lazy extract 到 `$XDG_DATA_HOME/icons/hicolor/<size>/apps/`——GTK4/GNOME 任务栏只读**磁盘** icon theme、不读进程内 `IconTheme::add_resource_path`，必须落盘才会有 `_NET_WM_ICON`/任务栏图标；idempotent 仅首次写）、`.desktop`、`.metainfo.xml`、release 二进制；外部编辑器（配置命令或 `xdg-open`，**argv 直起不经 shell**）、PDF 导出（`WebKitPrintOperation` 预置 Print to File）、关于窗口（`GtkAboutDialog` + `build.rs` 注入 git hash/build time）、应用菜单（header hamburger `MenuButton`：关于/首选项/退出 + 快捷键）。✅（84 单测全绿；release 8.8M）
   - **有意分歧（非缺陷）**：① 不做 macOS `WindowTabber` 标签合并（GNOME 无原生对应，「新窗口打开」即 Linux 等价）；② 外部 http(s) 链接交系统浏览器打开（而非 mac 的 webview 内加载 + 返回按钮，UX 更干净）；③ 编辑器配置为「命令」语义（如 `code`/`typora`/`code -n`）而非 mac 的「应用名 + `open -a`」。

### Windows 里程碑（C# + WinUI 3 + WebView2，复用 shared/render）

1. **WM1 脚手架**：`.sln` + `csproj`（unpackaged WinUI 3）+ `App`/`MainWindow` + WebView2 + `SetVirtualHostNameToFolderMapping("app.local", ...)` 加载 `shared/render` + `mdreaderNative` shim 骨架。
2. **WM2 渲染内核**：完整桥（`AddScriptToExecuteOnDocumentCreated` 只装**静态** `mdreaderNative` + `WebMessageReceived` + 每次 `NavigationCompleted` 用 `ExecuteScriptAsync` 注入当前 payload）+ payload 预处理；正文主题跟随窗口 `ActualTheme`（即系统明暗）。移植纯逻辑 + xUnit 向量对齐：`ContentHash`/`SvgGuard`/`MermaidFenceNormalizer`/`Fence`/`Preprocess`。桥不内嵌文档快照的原因同 macOS「WebView 重载语义」：WebView2 每次重载都会重跑 document-start 脚本。
3. **WM3 文件打开者**：`Environment.GetCommandLineArgs` 处理 `.md` 参数（unpackaged 双击/`MDreader.exe file.md`）；`install.ps1` 注册 `.md` ProgId（HKCU）；页面内 drop script（`postMessage` dropFile）。
4. **WM4 缓存层**：`Microsoft.Data.Sqlite` 元数据 + `%LOCALAPPDATA%\MDreader\docs\<uuid>.md` 正文 + SHA-256 去重；移植 `DocRepository`/`DocStore` + 单测。
5. **WM5 内容管理**：split sidebar（库/大纲切换 + 可拖拽分隔条 `SplitterBar`，双击复位）+ `CollectionViewSource` 日期分组列表 + 搜索 + 右键 `MenuFlyout`（收藏/从源刷新/新窗口/删除）+ 大纲（DOM 标题 + 点击跳转）+ 缩放（工具栏 + Ctrl±0，主行与小键盘键都支持；页面 CSS zoom 实现，按 content-hash 持久化）+ session restore。
6. **WM6 发布**：`build.ps1`（self-contained zip）+ `install.ps1`/`-Source`/`-SetDefault`/`-Uninstall`/`-PurgeData`（注册 `.md` ProgId + `Applications\MDreader.exe` + 开始菜单快捷方式）+ 应用图标（`make-icon.ps1`）+ 外部编辑器（`Process.Start`，argv 直起）+ PDF 导出（`PrintToPdfAsync`）+ 关于（`ContentDialog`）+ `release.yml` 的 `build-windows` job 直接调用 `build.ps1`。
   - **有意分歧（非缺陷）**：① 默认应用 `-SetDefault` 无法静默（Win10/11 `UserChoice` hash 保护），仅注册关联 + 引导用户在系统设置确认；② 外部链接交默认浏览器（对齐 Linux）；③ 发布为便携 zip（self-contained），非 MSIX（免签名，对齐 Linux `install.sh`）；④ 卸载默认保留缓存库（安装目录即数据目录）。
   - **状态（2026-12-14 实测：Windows 11 26300 / .NET SDK 8.0.428 / Windows App SDK 1.8.260921001 / WebView2 Runtime 158）**：`dotnet build` 0 错误，77 个 xUnit 单测全绿；`build.ps1` 产出 87.8MB zip；`install.ps1` 装入 `%LOCALAPPDATA%\MDreader` 并从安装位置启动验证通过（路径含空格与中文的 `.md`、KaTeX/表格/代码高亮/任务列表、深色主题、库列表与会话恢复、大纲切换与点击跳转、Ctrl+小键盘+/−/0 缩放、关于对话框、标题栏与任务栏图标一致）。Windows CI 待 push 后首次运行。
   - **状态（2026-12-22，rebase 到带新渲染器的 master 之后）**：新 `render.js`（GitHub 风格 slug id、文内 `#fragment` 链接）在 WebView2 Runtime 159 下工作正常；修掉点过文内链接后 reload 失效的守卫漏洞（见硬约束）。单 WebView 切换文档时先清掉上一篇留在 URL 里的 `#fragment` 并回到顶部：`render.js` 每次渲染都会 `restoreCurrentFragment()`，否则下一篇会被带到同名锚点，同一篇重新渲染也会被拉回旧锚点；reload / 主题变化 / 从源刷新同一篇则保持当前位置。`dotnet build` 0 错误，95 个 xUnit 单测全绿（SDK 8.0.428 与 10.0.405 各一遍）；`build.ps1` 产出 87.8MB zip；`install.ps1` 重装后已安装文件与发布产物逐字节一致，缓存库与注册表项前后不变。重装后没有启动验证（会在正在使用的桌面上抢焦点），真实窗口里的 F5 与切换文档留待人工确认。
   - **首次在 Windows 上实编时修掉的移植缺陷**（原代码从未在 Windows 上编译过）：① `GridSplitter` 不在 WinUI 3（属 Community Toolkit）→ 自写 `SplitterBar`；② Windows App SDK 1.5 与 WebView2 SDK 类型冲突（CS0433）→ 升 1.8；③ `{ThemeResource AppBarBackground}` 键不存在、运行时才崩 → `LayerFillColorDefaultBrush`；④ `CoreWebView2.ZoomFactor` / `new CoreWebView2PrintSettings()` 不存在 → CSS zoom / `Environment.CreatePrintSettings()`；⑤ `EnableMsixTooling=false` 时 PRI 不进发布产物 → 启动即 `0xC000027B`；⑥ 测试工程带 `UseWinUI` 导致依赖不复制到输出、测试宿主起不来；⑦ `install.ps1` 对已存在的 `.md` 键 `New-Item -Force` 会清空其它程序的登记；⑧ `DocRepository.QueryFirstOrDefault` 局部变量重名；⑨ 主题写死浅色、启动打开文档后不刷新库列表、外部链接在阅读器 WebView 内导航。
   - **待人工确认**（自动化验证会在正在使用的桌面上抢焦点、注入键鼠，不再用脚本做）：分隔条拖拽调宽；焦点在正文内时按 F5 重载会先重读源文件；点过文内 `#` 链接后按 F5 应正常重载并回到该锚点，随后切到另一篇应从顶部开始（守卫与注入逻辑已由离屏 WebView2 探针验证）。
   - **已知行为（与 macOS 一致，非缺陷）**：无文件监听；同一文件内容变化后再次打开会在「库」里新增一条（去重键是内容哈希，非路径）。

## 编码约定

- 测试夹具使用临时目录或虚构的通用示例路径，禁止带入开发机目录、其他项目名、文件名及相关业务描述。
- 不使用 shell 脚本改动代码；单次少量修改。
- 行末不留空字符；源码统一 Unix（LF）换行，**禁止 DOS**。
- 不为让代码跑起来而注释掉报错，找根因。
- 密钥/token/密码不进代码。
- commit message 英文、简洁描述意图；**不**加 `Co-Authored-By`。
- `git push` 仅用于跨设备同步，不自动执行，等用户指示。
