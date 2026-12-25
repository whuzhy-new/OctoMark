<p align="center">
  <img src="Documentation/icon.png" width="104" height="104" alt="OctoMark 折页图标">
</p>

<h1 align="center">OctoMark</h1>

<p align="center">一款为 macOS 设计的本地 Markdown 编辑器与阅读器。</p>

<p align="center">
  <a href="https://github.com/whuzhy-new/OctoMark/releases/latest">下载最新正式版</a> ·
  <a href="#让-agent-首次安装">让 Agent 安装</a> ·
  <a href="#从源码构建">从源码构建</a> ·
  <a href="Research/Markdown%20应用调研与落地.md">产品调研</a> ·
  <a href="DESIGN.md">设计规范</a> ·
  <a href="QA/复测记录.md">验证记录</a>
</p>

![OctoMark 白纸阅读模式。左侧为文件树，中间为带插图的欢迎文稿，右侧是可点击的大纲。](Documentation/reading.png)

**从 Finder 打开一篇 Markdown，先读正文。** 点击正文即可直接修改，按 `⌘B` 切换粗体，按 Esc 结束本次编辑。按 `⌘1` 可编辑源码，`⌘2` 并排核对文字和排版，`⌘3` 继续阅读。已有文件和文件夹可以直接使用，常用操作无需账号或网络。

## 安装与第一次打开

### 让 Agent 首次安装

适用于搭载 Apple 芯片、运行 macOS 26 或更高版本的 Mac。把下面这段话发给能够在这台 Mac 上执行终端命令的 Agent。

> 请在我的 Mac 上首次安装 OctoMark。请将官方仓库的安装脚本 `https://raw.githubusercontent.com/whuzhy-new/OctoMark/main/install.sh` 下载到临时目录。检查脚本来源和内容后，在该目录用普通用户身份执行 `/bin/bash install.sh`。我授权脚本在校验全部通过后，仅移除本次下载的 OctoMark.app 的隔离标记，安装到 `~/Applications` 并打开。若已安装，请保留现有版本。校验失败就停止并告诉我原因。请勿使用 sudo 或更改系统安全设置。完成后请报告版本号和安装位置。

[查看安装脚本](install.sh) · [下载原始脚本](https://raw.githubusercontent.com/whuzhy-new/OctoMark/main/install.sh)

脚本会从最新正式版下载文件，核对 SHA-256、应用标识、版本和代码签名。有 Swift 工具链时，还会用内置公钥验证更新清单和压缩包的 Ed25519 签名。没有工具链时，校验文件须与脚本中预置的发布指纹完全匹配。签名验证失败会直接停止。

当前版本未经过 Apple 公证。只有在信任本仓库时才使用此安装方式。脚本只处理临时目录中通过验证的应用包，保留其他扩展属性。想先检查文件，可以运行 `bash install.sh --verify-only`。如果希望安装后暂不启动，使用 `bash install.sh --no-open`。

### 手动安装

1. 在 [GitHub Releases](https://github.com/whuzhy-new/OctoMark/releases/latest) 下载文件名以 `-macos-arm64.zip` 结尾的安装包。
2. 解压后把 `OctoMark.app` 放到个人应用程序目录 `~/Applications`。升级前请保存文稿并退出旧版。当前构建使用本机临时签名，未经过 Apple 公证。如果系统拦截下载的副本，可在自己的 Mac 上[从源码构建](#从源码构建)。
3. 首次启动会打开一篇可编辑的示例文稿。试着勾选第二项任务，按 `⌘2` 看左边的 `- [ ]` 变成 `- [x]`，再按 `⌘Z` 撤销。
4. 要让 Finder 默认用 OctoMark 打开 Markdown，按 `⌘,` 进入「通用」，在「Markdown 默认应用」点「设为 OctoMark」，按系统提示确认。应用只请求 Markdown 文件类型，覆盖 `.md` 与 `.markdown`，普通 `.txt` 保持原设置。

以后要换回其他应用，在 Finder 中选中任意 `.md`，按 `⌘I`，在「打开方式」选择应用并点「全部更改」。

## 应用内更新

从 1.2.0 开始，OctoMark 默认每天自动检查一次 GitHub 上的最新正式版。也可以点菜单栏的「OctoMark → 检查更新…」。在「设置 → 关于」中可以关闭自动检查、查看上次检查时间或手动检查。

发现新版本时，确认安装后即可继续工作。下载完成并通过签名验证后，OctoMark 会保存草稿、原位替换应用并重新启动。遇到保存失败时，请处理提示后再试。更新沿用文稿原有的保存规则，外部文件的草稿不会因此自动写回原件。

1.1.0 及更早版本需要先从 [GitHub Releases](https://github.com/whuzhy-new/OctoMark/releases/latest) 手动安装一次。请先解压并移到可写的应用程序目录，然后打开应用。

## 写作和阅读

![分屏模式下，左侧是可编辑的 Markdown，右侧同步显示正文、图片和任务。](Documentation/split.png)

| 操作 | 在 OctoMark 中的效果 |
| --- | --- |
| 打开项目文件夹 | 沿原始目录浏览。`⌘K` 同时搜索文件名和正文，搜索包含当前未写回的编辑内容。 |
| 同时处理多份文稿 | 当前标签与正文连成一页，关闭后按 `⇧⌘T` 恢复。同名文件会附上目录名或扩展名，窄窗口可从下拉菜单切换。 |
| 整理标签页 | 拖动标签调整顺序。右键选择“将标签页添加到分组”下的“新建分组…”。把标签拖到组名上即可加入，拖到组外可以移出。点击组名收起或展开，拖动组名移动整组，右键可以改名、换色或取消分组。 |
| 编辑源码 | 支持语法高亮、选区格式化、列表和引用续写、任务列表、表格、代码块、查找及替换。每篇文稿独立保留撤销记录。 |
| 核对预览 | 两侧按源行同步滚动。双击预览定位源码，拖动分隔线调宽度，双击分隔线恢复等宽。可在设置中关闭同步。 |
| 组织长文 | 点击大纲标题跳转，点箭头折叠分支。右键选择“复制本节 Markdown”可同时复制子章节。任务面板汇总待办。内部链接支持 `[[文稿]]`、`[[文稿#标题\|别名]]` 及 `[[#本页标题]]`。 |
| 阅读时修改 | 点击正文、标题、列表文字或表格中的文字即可输入。粗体末尾默认延续加粗。在正文里按 `Enter` 另起一段，按 `Shift+Enter` 在段内换行。在段尾连续按回车可以留下多个空段。空段允许点击输入，保存并重新打开后仍留在原处。段首退格可以合并相邻正文。详见[阅读编辑用例](QA/阅读编辑用例.md)。 |
| 阅读时输入 Markdown | 在段首输入 `##` 再按空格，接着写二级标题。列表、任务和引用也可以直接输入。输入 `**重点**` 会加粗文字，输入三个反引号和语言名再按回车会建立代码块。在空段粘贴完整的 Markdown 段落可以直接排版。代码块内保留原文。 |
| 选择和排版 | 按 `⌘A` 选中当前段落，包含链接和末尾标点。再按一次选中全文。选中同一段内的可编辑文字，阅读页会在选区旁显示与源码页共用的格式栏。窄窗口下可在“更多格式”中找到收起的操作。在空段输入 `/` 选择块类型，也可使用段落左侧的格式菜单。 |
| 修改代码块 | 点击代码即可输入。按 `Enter` 在块内另起一行，按 `Tab` 缩进两个空格，按 `Shift+Tab` 减少缩进。右上角可以开启自动换行。修改链接地址、行内代码、公式、已渲染的图表或跨段结构时，按 `⌘1` 编辑源码。 |
| 专心阅读 | 从白纸、暖纸、夜读或跟随系统中选择纸色。正文可用系统字体、宋体或等宽字体，支持调整字号、行距与行宽。`⇧⌘F` 收起辅助面板，Esc 返回。 |
| 分享文稿 | 另存 Markdown 时可同时复制相对引用的本地图片。HTML 内嵌已加载的本地图片、样式和数学字体。PDF 按 A4 分页，保留可检索文字。还可复制富文本或打印。 |
| 转换为飞书文档 | 点击右上角「排版」与「导出」之间的飞书图标，或按 `⇧⌘P` 搜索「飞书」。创建成功后点「打开」查看文档。在当前标签页的「导出」菜单里还能重新打开文档或复制链接。 |

常见扩展包括表格、删除线、高亮、脚注、任务列表、提示块、围栏代码高亮、KaTeX 数学公式，以及 Mermaid 的常用流程图和时序图。可在 [Markdown 速查](Resources/Examples/入门指南/Markdown%20速查.md) 和 [公式与图表](Resources/Examples/入门指南/公式与图表.md) 中查看实际写法。

<details>
<summary>夜读和窄窗口实图</summary>

![夜读模式下的 Markdown 速查](Documentation/night.png)

![窄窗口保留当前标签和标签菜单](Documentation/narrow.png)

</details>

## Markdown 渲染风格

**在工具栏打开「排版 → 渲染风格」，或进入「设置 → 外观 → 渲染风格」。** 1.2.1 在 OctoMark 原版之外增加了 20 种风格。点击缩略图即可查看当前文稿的效果。用方向键浏览，按回车或空格应用，按 Esc 返回。

![同一段 Markdown 在 OpenAI、GitHub、Stripe、手札、典藏和终端风格下的实际渲染结果](Documentation/styles.png)

| 适用场景 | 可选风格 |
| --- | --- |
| 开发文档 | OctoMark（默认）、OpenAI、GitHub、Apple、Stripe、Vercel |
| 笔记与协作 | Notion、Linear、飞书、Obsidian、备忘录、手札 |
| 长文与出版 | Medium、报刊、典藏、诗集、论文、研报 |
| 专业工具 | 讲义、蓝图、终端 |

**风格适用于所有文稿的阅读和分屏预览，切换时保留 Markdown 原文。** 每种风格都能搭配白纸、暖纸和夜读。正文字体可跟随风格，也可固定为系统字体、宋体或等宽字体。应用在本机记住选择，点击「恢复默认排版」会一并重置风格、纸色、字体、字号、行距和行宽。

HTML 和 PDF 导出时使用白纸，保留选中的排版风格。各款风格均在本地渲染，产品名称用于标明设计参考。可[查看 21 种风格的排版对照图](Documentation/styles-overview.png)。

## 保存、草稿与恢复

**「我的文稿」默认自动保存，外部文件默认只存本地草稿。** 打开已有文件夹不会把它复制进文稿库。用 `⌘S` 明确写回外部文件。拖入或粘贴图片时会立即把附件写到文稿同级的 `assets/` 目录，图片链接跟随正文的保存规则。

| 当前状态 | 接下来可以做什么 |
| --- | --- |
| 标签上有小圆点 | 查看底部保存状态。外部草稿可以先关掉，重新打开时恢复，或按 `⌘S` 写回原件。 |
| 标签上有警告三角 | 回到该页查看具体原因。草稿失败时重试仅保存本机草稿，原件失败时单独重试写回。保存不了草稿时，关闭会被阻止。 |
| 另一款编辑器改了原件 | 没有本地修改时会在重新激活或检查文件时载入变化。有本地修改则提示冲突，可稍后处理、另存副本，或保留历史后载入磁盘版。 |
| 想找回旧内容 | 打开「文件 → 版本历史」，选择快照并恢复。每篇最多保留 40 份，自动保存的快照会合并，仍建议自行备份重要文件。 |

正式版的数据目录是 `~/Library/Application Support/OctoMark/`。`文稿/` 存放普通文件，`草稿/` 保存待写回内容和原始版本，`版本/` 存放历史快照，`workspace.json` 记录标签、位置、偏好和文件夹路径。备份时请一并保留这些目录以及原来存放在其他位置的外部文稿。

## 键盘操作

| 用途 | 快捷键 | 用途 | 快捷键 |
| --- | --- | --- | --- |
| 新建文稿、打开文件 | `⌘N`、`⌘O` | 打开文件夹 | `⇧⌘O` |
| 新建、关闭、恢复标签 | `⌘T`、`⌘W`、`⇧⌘T` | 上一页、下一页 | `⇧⌘[`、`⇧⌘]` |
| 编辑、分屏、阅读 | `⌘1`、`⌘2`、`⌘3` | 专注、大纲 | `⇧⌘F`、`⌥⌘O` |
| 文稿搜索、命令面板 | `⌘K`、`⇧⌘P` | 查找、替换 | `⌘F`、`⌥⌘F` |
| 加粗、斜体、行内代码 | `⌘B`、`⌘I`、`⌘E` | 任务列表、插入链接 | `⇧⌘L`、`⇧⌘K` |
| 保存、另存为 | `⌘S`、`⇧⌘S` | 设置、快捷键列表 | `⌘,`、`⌘/` |

## 格式与隐私边界

- **正文**支持 UTF-8 和带 BOM 的 UTF-16。原件写回沿用原编码和识别出的换行格式。另存 Markdown 使用 UTF-8。单篇上限为 24 MiB，按编码后的字节数计算。
- **飞书转换**需要在本机安装并登录 [飞书 CLI](https://github.com/larksuite/cli)。每次主动转换都会以当前用户身份新建一份可编辑的云文档，标题取自文件名。OctoMark 将点击时的 Markdown 正文（含未保存的修改）交给 CLI，由飞书解析。转换不会写回原文件，也不会持续同步后续修改。
- **转换时的图片**支持文稿目录及子目录内的相对路径，例如 `![架构](assets/map.png)` 和 `![架构](@./assets/map.png)`。OctoMark 只把引用的本地图片放进临时目录，由 CLI 上传。正文中的网络图片链接也会交给 CLI 处理，与本地预览的网络图片开关相互独立。
- **软件更新**由 [Sparkle](https://sparkle-project.org/documentation/) 通过 HTTPS 获取签名的更新清单和安装包。检查时不发送正文、文件路径或系统配置报告。关闭自动检查后，仍可手动检查。
- **图片**默认只读取文稿目录或已打开工作区内的相对路径。另存时只复制文稿所在目录及其子目录中的合规引用。网络图片默认关闭，开启后 HTTPS 图片会向相应网站发起请求。
- **兼容性**以源码和独立预览为主。文稿中嵌入的原始 HTML 按文字处理，MDX 不执行组件。Mermaid 支持范围由内置排版引擎决定，复杂图表可能回退到源码。包含跨文件链接的内容应连同目标文件一起分享。
- **工作范围**以本地单人使用为主。暂未内置云同步、协作编辑或在线图床。重命名文件后，其他文稿里的链接需自行检查。

## 从源码构建

原生窗口使用 SwiftUI 和 Liquid Glass。源码编辑区基于 AppKit `NSTextView`，阅读区使用非持久化的 `WKWebView` 加载应用包里的离线资源。仓库附有已构建的排版包，只编译 Mac 应用时无需 Node.js。

建议使用包含 macOS 26.2 SDK 和 Swift 6.2 或更高版本编译器的 Xcode。已验证的组合为 Apple Silicon、macOS 26、Swift 6.2.3 和 macOS 26.2 SDK。构建脚本按当前 Mac 的架构编译。

```bash
git clone https://github.com/whuzhy-new/OctoMark.git
cd OctoMark
bash Tools/build.sh
open dist/1.2.1/OctoMark.app
```

首次构建时需要下载 Sparkle 框架。脚本会核对指定版本的 SHA-256 和代码签名，后续构建复用本机缓存。已有应用包会被保留。再次构建时可指定新的输出目录，例如 `bash Tools/build.sh dist/local-2 1.2.1`。可通过 `SWIFTC` 和 `SDKROOT` 指定本机编译器及 SDK 路径。

若已具备匹配的 macOS SDK，但命令行默认 Swift 版本过低，可先运行 `bash Tools/prepare-toolchain.sh`。脚本从 [Swift 官方下载站](https://www.swift.org/install/macos/package_installer/)获取 6.2.3 安装包，核对签名后解到 `.build/SwiftToolchain`，约需 8 GB 临时空间，不改系统工具链。

### 调整排版引擎

使用 Node.js 22 或更新版本，在项目根目录执行以下命令。更新 `Renderer/` 后需要重新生成资源，再编译应用。

```bash
npm ci
npm run build
npx playwright install chromium webkit
node Tools/style-previews.mjs
npm test
```

### 运行隔离测试

```bash
bash Tools/test.sh core
bash Tools/test.sh
TEST_RUN=review1 bash Tools/test.sh tour
node Tools/check-preview.mjs review1-tour
node Tools/settings.mjs review1-settings
```

第一条只运行核心测试。第二条增加原生集成检查。第三条还会采集隔离窗口和 WebKit 快照，需在已登录的 macOS 图形会话下执行。每次指定新的批次名，结果位于 `.build/checks/`。截图工具只截取走查版自己的窗口。最后两条需要先安装 npm 依赖。

走查版位于 `QA/OctoMark QA.app`，使用独立的 Bundle ID 和文稿库，未声明 Markdown 文件关联。测试数据只写入专用目录。正式版和走查版可以同时运行。

如需复测首次安装，把同一正式版的 ZIP、`appcast.xml` 和 `SHA256SUMS` 放在同一个目录，运行 `python3 Tools/test-install.py dist/1.2.1/release`，将末尾路径换成该目录。测试使用临时用户目录，模拟下载和启动请求，实际执行签名校验、隔离标记处理和安装。

在有桌面会话的 Mac 上运行 `python3 Tools/test-update.py`，可以用一次性测试密钥和临时应用验证升级。测试只通过本机回环地址传输数据，涵盖已经是最新版本、清单被修改、安装包被修改，以及下载后替换和重启。测试不会改动已安装的 OctoMark。

### 发布维护

运行 `bash Tools/release.sh 1.2.1` 生成 Apple 芯片版 ZIP、签名的 `appcast.xml` 和 `SHA256SUMS`。发布需要使用与应用内公钥匹配的 Sparkle 密钥。发布脚本也会刷新 `install.sh` 中的预置指纹。请将该变更一并提交，将三份文件一起上传到同一个 GitHub Release 草稿，核对后再设为最新正式版。版本标签使用 `v1.2.1` 这样的格式，并与应用版本一致。独立分支发布自己的应用时，应同时替换 `Tools/sparkle.sh` 中的发布地址、签名公钥和钥匙串账号，并设置自己的应用标识符。

## 代码与文档

| 位置 | 内容 |
| --- | --- |
| [Sources](Sources) | 窗口、文稿及草稿管理、编辑器、阅读桥接、导出与系统关联 |
| [Renderer](Renderer) · [Resources](Resources) | 排版脚本、离线资源、图标、品牌色和示例文稿 |
| [Tests](Tests) · [Tools](Tools) | 核心和原生测试、浏览器测试、签名打包及实图核对 |
| [调研与落地](Research/Markdown%20应用调研与落地.md) | 15 款产品在文稿组织、编辑、同步定位、扩展语法和导出上的异同 |
| [设计规范](DESIGN.md) · [折页品牌手册](Brand/octomark/kit/B/octomark-guidelines.pdf) | 标志、字标、色彩、字号、动效、交互状态和无障碍 |
| [文档交互调研与验收](QA/文档交互调研与验收.md) | 飞书文档、Notion、Google 文档、Word 和 Typora 的交互对照，以及阅读模式的操作示例和测试范围 |
| [验证记录](QA/复测记录.md) | 设计、交互、功能三项独立走查的发现、修复与验证边界 |

第三方组件与数据的授权信息见 [软件许可](Resources/Licenses.txt)、[Unicode 许可](Resources/Unicode-License.txt) 和 [品牌字体说明](Brand/octomark/kit/B/fonts.md)。
