# MDreader

跨平台 Markdown 阅读器，把 `.md` 文件渲染成排版精良的阅读界面，并注册为系统级 `.md` 文件打开者——在微信、文件管理器、Finder、GNOME 文件等处点开 `.md` 时可选择本应用打开。打开过的文件自动缓存到应用私有空间，可按日期/标题浏览、搜索、收藏、删除。macOS 还支持基础纯文本编辑。

同一套渲染资源（marked + highlight.js + KaTeX + Mermaid + 自研 GitHub 风格 CSS），四个原生壳：

| 平台 | 语言 / UI | WebView | 缓存 |
| --- | --- | --- | --- |
| Android | Kotlin / Jetpack Compose | Android WebView | Room + 内部存储 |
| macOS | Swift / SwiftUI | WKWebView | SwiftData + App Support |
| Linux | Rust / GTK4 | WebKitGTK 6 | SQLite (rusqlite) + `$XDG_DATA_HOME` |
| Windows | C# / WinUI 3 | WebView2 | SQLite + `%LOCALAPPDATA%` |

四端共用 `shared/render/`（渲染资源唯一来源），各自打包；纯工具逻辑（哈希、SVG/Mermaid 预处理、日期分桶等）按端重写。

## 功能

- **渲染**：GitHub 风格排版，代码高亮、表格、数学公式、任务列表、Mermaid 图、内联 SVG，明暗主题
- **文件打开者**：注册 `.md` / `text/markdown`，从外部点开即用本应用阅读
- **缓存**：打开即落盘，SHA-256 正文去重，元数据入库
- **内容管理**：按日期分组的列表、标题/正文搜索、详情、收藏、删除
- **大纲**：从 DOM 标题抽取，点击跳转、滚动高亮当前章节
- **缩放**：30%–300%，按文件持久化
- **macOS 文档统计**：标题栏显示 Markdown 原文字符数、行数、当前视口阅读页数和可见正文的预估阅读时间；缩放、窗口调整及资源加载后自动更新

## Android

```bash
cd android
./gradlew :app:assembleDebug          # debug APK
./gradlew :app:testDebugUnitTest      # JVM 单测
./gradlew :app:installDebug           # 装到已连接设备
```

要求 JDK 17，`local.properties` 里设 `sdk.dir`。模拟「从外部打开」：

```bash
adb shell am start -a android.intent.action.VIEW \
  -d "file:///sdcard/README.md" -t text/markdown com.mdreader/.MainActivity
```

Release 签名凭据放 `local.properties`（已 gitignore）：

```properties
mdreader.storeFile=<绝对路径>/mdreader.jks
mdreader.storePassword=<密码>
mdreader.keyAlias=mdreader
mdreader.keyPassword=<密码>
```

## macOS

在仓库根目录执行以下命令，即可编译、安装并启动本机最新版。首次使用需要 Xcode、XcodeGen（`brew install xcodegen`）、Node.js 和 `/Applications` 写权限。

```bash
make install-macos
```

命令先运行共享渲染器和 macOS 测试，再构建并校验 Release。安装时会请求已安装版和本仓库的运行实例正常退出，替换 `/Applications/MDreader.app` 并启动。首次安装也用同一条命令。若应用未能退出，请保存草稿、关闭对话框后重试。

新版启动成功后，旧版移入废纸篓。若启动失败，安装器会尝试恢复并重新打开旧版。测试和构建日志分别在 `macos/build/install-test.log` 和 `macos/build/install-release.log`。本地安装保留 `macos/outputs/` 中的分发包。

仅调试或运行单元测试时，可单独执行以下步骤。

```bash
cd macos
xcodegen generate
xcodebuild -project MDreader.xcodeproj -scheme MDreader \
  -configuration Debug -destination 'platform=macOS' build
xcodebuild -project MDreader.xcodeproj -scheme MDreader \
  -destination 'platform=macOS' test
```

需要 `brew install xcodegen`，最低 macOS 14。`.md` UTI 在 `Info.plist` 声明，Finder「打开方式」、双击、拖拽均可。

右上角工具栏的「复制绝对路径」会把当前标签页的源文件路径写入剪贴板。
「在 iTerm2 中打开所在目录」会新建一个终端会话，工作目录为该文件的父目录。
查看没有源路径的缓存副本、内置样例或外部网页时，两项均不可用。

点「编辑」可修改 Markdown 原文，按 `⌘S` 保存并返回阅读页。设置了外部编辑器时优先用它打开源文件。
没有源文件的内容会提示另存为。若编辑期间源文件发生变化，可以将草稿另存为其他文件。
导出 PDF 时默认沿用源文件名，例如 `报告.v2.md` 导出为 `报告.v2.pdf`。

以下命令分别复制绝对路径、打开 iTerm2、直接进入内置编辑器和预览 PDF 默认文件名。

```bash
/Applications/MDreader.app/Contents/MacOS/MDreader --copy-path ./docs/report.md
/Applications/MDreader.app/Contents/MacOS/MDreader --open-iterm ./docs/report.md
/Applications/MDreader.app/Contents/MacOS/MDreader --edit ./docs/report.md
/Applications/MDreader.app/Contents/MacOS/MDreader --pdf-name ./docs/report.md
```

命令行查询文档统计（输出 JSON，使用与阅读窗口相同的渲染器）：

```bash
/Applications/MDreader.app/Contents/MacOS/MDreader --stats /path/to/report.md
/Applications/MDreader.app/Contents/MacOS/MDreader --stats /path/to/report.md \
  --viewport 800x600 --zoom 1.61
```

字符数按原文 Unicode 字符计算，包含空白及 Markdown 语法，换行统一为 LF。
行数包含空行，末尾换行不额外增加一行。页数按渲染高度除以正文视口高度
向上取整，随缩放及窗口大小变化；命令行默认视口为 800×600、缩放为 1。
阅读时间按可见正文中的中日韩字符 500 字/分钟、其他文字 200 词/分钟估算，
界面向上取整到分钟。隐藏内容和链接目标不计入阅读时间。

## Linux

```bash
cd linux
cargo build --release          # 出二进制 mdreader
cargo test                     # 纯逻辑单测
cargo run -- path/to/file.md   # CLI 打开 .md
./scripts/install.sh           # 用户级安装：binary + .desktop + 图标 + metainfo
./scripts/install.sh --set-default   # 同时设为 .md 默认打开方式
```

依赖 `libgtk-4-dev` 与 `libwebkitgtk-6.0-dev`，Rust ≥ 1.74。`.desktop` 已声明 `MimeType=text/markdown;`，外部 http(s) 链接交系统浏览器，编辑器可配置（`code` / `typora` 等命令，argv 直起不经 shell）。

### Linux TUI

TUI 是独立 crate（`tui/`，构建在 `tui/` 下），发布脚本仍在 `linux/scripts/`：

```bash
cd tui
cargo build --release                                # 出 mdreader-tui（纯 Rust，无 GTK 依赖）
cargo test                                           # 单测
cd ../linux
./scripts/build-tui.sh                               # 打版本化 tarball 到 outputs/
./scripts/install.sh --tui                           # 用户级安装：binary + 终端 .desktop
mdreader-tui path/to/file.md                         # 终端里读 .md
```

同一套数据层（缓存/会话/主题），在无桌面/headless/SSH 环境也能用。键位：`Tab` 库/大纲、`j/k` 选择、`Enter` 打开/跳转、`J/K` 滚动、`Ctrl-f/b` 翻页、`o` 隐藏侧栏、`t` 切主题、`q` 退出。

## Windows

```powershell
cd windows
dotnet build MDreader.sln -c Release          # 构建
dotnet test MDreader.sln                       # xUnit 单测
.\scripts\build.ps1                            # 出 self-contained 便携 zip（自带 .NET + Windows App Runtime）
.\scripts\install.ps1 -Source .\publish        # 用户级安装：复制到 %LOCALAPPDATA%\MDreader + 注册 .md 关联
.\scripts\install.ps1 -SetDefault              # 注册后引导系统设置选默认
.\scripts\install.ps1 -Uninstall               # 卸载（保留缓存库；-PurgeData 连缓存一起删）
```

需 .NET 8 SDK，最低 Win10 1809（WebView2 运行时 Win10/11 预装），无需 Visual Studio。便携 zip 解压即用、自带运行时、免签名，包内附 `install.ps1`。安装只登记为「打开方式」候选，不改动现有默认打开方式。编辑器可配置（`code` / `typora` 等命令，argv 直起不经 shell）；外部链接交默认浏览器。

## 目录结构

```
MDreader/
├── android/    # Gradle 工程（独立根）
├── macos/      # xcodegen 工程（project.yml 为唯一来源）
├── linux/      # cargo + GTK4 + WebKitGTK6
├── windows/    # dotnet + WinUI 3 + WebView2
├── shared/     # 跨端渲染资源（render/ + sample.md）
├── tools/      # 辅助脚本（图标生成等）
└── docs/       # 设计文档
```

详细约定见 [AGENTS.md](AGENTS.md)。

## 许可证

MDreader 中 LL-mixed 的原创代码和文档采用 [MIT + NO CLAUDE（MITNC-1.0）](LICENSE)。
第 2 条排除 Anthropic 及该条定义的其他主体。独立用户为自身目的使用时可自行选择开发工具。
再分发时请保留版权声明、许可声明和第 2 条的排除条款。

第三方组件沿用各自的许可，详见[第三方声明](THIRD_PARTY_NOTICES.md)。旧版本已授予的许可保持不变。

各平台构建时自动带上仓库根目录的 `LICENSE` 和 `THIRD_PARTY_NOTICES.md`。

| 发布包 | 两份文件的位置 |
| --- | --- |
| Android APK | `assets/` |
| macOS 应用、ZIP 和 DMG | `MDreader.app/Contents/Resources/` |
| Windows 便携 ZIP、Linux GUI 和 TUI 的 tar.gz | 解压后与可执行文件同级 |

GitHub Release 创建前会逐字节核对包内文件。也可在 macOS 或 Linux 上运行
`bash tools/check-release-notices.sh android path/to/app.apk`，平台参数可选
`android`、`macos`（ZIP）、`windows`、`linux` 或 `tui`。
