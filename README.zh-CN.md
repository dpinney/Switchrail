[English](README.md) | **简体中文**

<h1 align="center"><img src="assets/AppIcon.png" alt="Switchrail 图标" width="48" height="48" align="absbottom"> Switchrail — 免费开源的 Mac 窗口切换器</h1>

Switchrail 是一款免费开源的 macOS 窗口管理工具。**Switch Bar** 在屏幕边缘显示窗口列表，**Switch Rail** 通过 `⌘Tab` 打开同一份列表。两个视图共用分组、固定位置和已保存的顺序，可以分别设置显示方式。

[下载 Mac 安装包](https://github.com/dpinney/Switchrail/releases/latest/download/Switchrail-Installer.zip) · [上游项目 Open Contexts](https://github.com/zshnb/open-contexts)

## 本分支的改动

按 **⌘Tab** 后继续按住 ⌘，用 Tab 选择窗口，松开 ⌘ 即可切换。也可直接按 **P** 固定、**M** 最小化、**H / L** 左右分屏或 **?** 查看快捷键。操作后松开 ⌘ 会收起列表，再按 Tab 则继续切换。**搜索前请先按 S 或 /**，然后松开 ⌘ 输入文字，按回车打开。切换时 **⌘W 会关闭高亮窗口**。

在应用中直接按 **⌃⌥⌘−**（Control、Option、Command 和减号键）即可**缩小当前窗口**。每按一次，宽度和高度各缩小约 10%，尽量保持窗口中心不变。例如，1,000 × 800 的窗口会缩小到 900 × 720，再按一次则变为 810 × 648。窗口会遵守应用的最小尺寸限制，并保留在占用面积最大的显示器的可用区域内。全屏、最小化和固定大小的窗口不受影响。

### 设置

| 页面 | 选项 |
| --- | --- |
| 通用 | 登录时自动打开、菜单栏图标、Mission Control 标签、语言、权限和快捷键状态。可通过 GitHub 报告问题。 |
| Switch Bar | 始终显示、悬浮显示或关闭。选择「单一列表」或「按组显示」，可隐藏「未分组」和「新建分组」按钮。 |
| Switch Rail | 调整 `⌘Tab` 的宽度、缩放、居中、显示器、桌面和分组模式。 |
| 布局 | 预览左侧、右侧或底部位置、垂直对齐方式及图标和标题。左右两侧显示标题时可调节宽度。 |
| 快捷键 | 录制切换所有窗口、当前应用窗口、分组模式和缩小当前窗口的快捷键。 |
| 按键指南 | 查看当前布局的按键操作，方向键随所选位置更新。 |
| 更新 | 手动检查更新，或设置是否自动安装。 |

**Mission Control。** 在「设置 → 通用」中开启「显示窗口标题、应用名称和图标」。无论是否按应用分组，点击标签都可直接选择下方的窗口。离开 Mission Control 时标签会消失。若堆叠窗口的可见区域太小或无法准确匹配，标签会隐藏。此功能默认关闭，仅使用已有的辅助功能权限，不需要录屏。

在「设置 → Switch Rail → 宽度」中可选择每台显示器可用宽度的 20% 到 80%。点击重置箭头恢复默认的 35%。默认居中并缩放到 125%。关闭「在屏幕上居中」后，Switch Rail 将显示在「布局」中选择的屏幕边缘。

在 Switch Bar 和 Switch Rail 各自的设置中选择窗口顺序、预览、应用名称和固定图标。Switch Bar 默认使用已保存的顺序，Switch Rail 默认按最近使用时间排序。关闭应用的最后一个窗口后，该应用不再显示在列表中。

- **显示应用名称。** 在相应的设置页面开启后，应用名会显示在窗口标题后。较窄的列表、带预览的窗口行和底部布局会把应用名放在标题下方。此选项仅在底部默认开启，无需录屏权限。若只显示图标，请先在「布局」中选择「图标和标题」。

- **报告问题。** 点击「通用 → 在 GitHub 上报告问题」时，Switchrail 会检查此项目是否已启用 GitHub Issues。若已启用，浏览器会打开问题表单，由你决定提交的内容。应用不会上传窗口标题、截图或诊断信息。若暂时无法提交，可通过提示下方的链接查看项目。
- **屏幕边缘。** Switch Bar 位于两侧时整行均可点击，位于底部时整块区域均可点击。「＋」与「未分组」共用标题行。没有未分组窗口时，按钮单独出现在列表开头。左右两侧默认底部对齐。要让最后一个窗口紧贴可用区域底边，请避免在末尾保留空分组。可见的程序坞仍占用屏幕空间。
- **固定位置。** 右键单击窗口可将其固定。打开 `⌘Tab` 后，可在同一桌面和分组内拖动窗口调整顺序。请先清空搜索框。跨组移动请使用右键菜单中的「移到分组」。固定或拖动时，当前视图自动切换为已保存的顺序。编辑时松开 Command 键，Switch Rail 会保持打开。按回车键切换或按 Escape 键关闭。
- **预览。** macOS 14 及以上系统支持「快照」和「实时」预览，默认关闭。在「设置 → Switch Rail」或「设置 → Switch Bar」中选择「预览」，并授予 Switchrail 屏幕录制权限。如果仍只显示图标，请退出并重新打开 Switchrail。实时模式会定期刷新。图片仅保存在本机内存中，面板隐藏后清除。预览右下角显示小号应用图标。无法预览时只显示应用图标。
- **外观。** 使用最新 SDK 构建时，macOS 26 上的 Switch Bar采用系统 Liquid Glass 效果，早期系统使用原生模糊材质。

## 在 Mac 上切换与整理窗口

- **直接选择窗口。** macOS 原生 `⌘Tab` 在应用之间切换；Switchrail 按最近使用顺序列出单个窗口，包括同一应用的多个窗口。
- **随时访问窗口。** 将 Switch Bar 放在屏幕左侧、右侧或底部，选择始终显示或鼠标到达边缘时显示。
- **按任务整理窗口。** 为代码、研究或聊天创建分组，拖动窗口归组、固定排列顺序，并在重启应用后保留分组。

## 浅色与深色模式

<p>
  <img src="docs/screenshots/switchrail-sidebar-light.png" width="228" alt="浅色 Switch Bar 中窗口标题后的应用名称和已固定的终端窗口">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/switchrail-switcher-dark.png" width="320" alt="深色 Switch Rail 中带应用图标的预览和选中的备忘录窗口">
</p>

当前窗口是 Safari 的「Grid flexibility」。松开 ⌘ 会打开备忘录的「Field notes」，按 M 则最小化该窗口并继续使用 Safari。

![底部的 Switch Bar 显示分组、新建按钮和当前窗口标记](docs/screenshots/switchrail-bottom-light.png)

以上图片由 AppKit 使用示例窗口标题、模拟窗口内容和纯色背景生成。实际的半透明效果取决于桌面背景。

## Mac 窗口切换器功能

| 功能 | 使用方式 |
| --- | --- |
| 窗口级切换 | 以窗口而不是应用为单位展示和切换，并跟踪最近使用顺序（MRU） |
| Switch Bar | 支持左侧、右侧或底部，始终显示、移到屏幕边缘时唤出或关闭；左右侧可上方、居中或下方对齐，可选择仅显示图标或同时显示标题 |
| Switch Rail | 默认 `⌘Tab` 切换所有窗口，`Command + 反引号` 切换当前应用窗口，可在设置中自定义；支持 Shift 反向切换、方向键、`Esc` 与松开快捷键修饰键确认 |
| 所有桌面窗口 | 在「设置 → Switch Rail」中开启“显示所有桌面的窗口”，按桌面显示标签和分割线；当前桌面置顶并按最近使用排序，其他桌面按桌面顺序排列，组内按应用名和窗口标题稳定排序 |
| 显示位置 | 在「设置 → Switch Rail」中选择显示在所有显示器、仅主显示器，或焦点窗口所在的显示器，默认显示在所有显示器 |
| 菜单栏图标 | 在设置 → 通用中隐藏图标；隐藏时从“应用程序”文件夹或聚焦搜索再次打开 Switchrail 即可显示设置 |
| 登录时自动打开 | 在设置 → 通用中开启“登录时自动打开”。勾选标记表示 macOS 已确认启用。如需批准，点击“打开登录项”并在系统设置中允许 Switchrail。 |
| 窗口命令 | 按 `⌘Tab` 后继续按住 ⌘，直接按字母执行命令。按 `?` 查看快捷键，按 `Esc` 退出。 |
| 窗口搜索 | 先按 S 或 /，再输入应用名或窗口标题，按回车打开。 |
| 当前窗口高亮 | 浅色底纹和短线标记当前窗口，朱红色高亮表示键盘选中的窗口 |
| 窗口激活 | 激活最小化或隐藏的窗口时尝试恢复显示 |
| 窗口信息 | 显示应用图标、窗口标题与系统可读取的 Dock 通知角标 |
| macOS 原生应用 | 使用 Swift、AppKit 和 SwiftUI 构建。可从菜单栏查看本分支构建 |

### 保存自定义窗口分组

在 Switch Bar 中将相关窗口放在一起，即使它们来自不同应用：

- 创建、重命名和删除分组，拖动窗口或分组调整顺序。
- 右键窗口选择“固定”，可将窗口固定在当前分组的位置，自动更新不会改变其位置；手动拖动仍可调整。
- 重启后恢复分组名称和顺序，以及可匹配窗口的分组、顺序和显示位置。

保存分组用于整理窗口列表，不会重新打开应用，也不会恢复桌面窗口的尺寸和位置。

### 寻找 Contexts 或 AltTab 的替代工具？

Switchrail 复刻了 [Contexts](https://contexts.co/) 的应用栏和窗口切换体验，并加入可保存的自定义窗口分组。如果你需要免费开源的工具、紧凑的窗口标题列表和常驻的 Switch Bar，可以考虑使用它。

Switchrail 目前不支持触控板切换手势。全屏行为仍需在更多真实环境中验证。可阅读 [Mac 窗口切换器对比](https://opencontexts.app/zh/compare/)，按自己的工作方式选择工具。

## 安装 Switchrail

需要 macOS 13 或更高版本，支持 Intel 和 Apple 芯片。也可从源代码构建。

1. 退出 Switchrail，解压 [Switchrail-Installer.zip](https://github.com/dpinney/Switchrail/releases/latest/download/Switchrail-Installer.zip)。保留内部的 **Switchrail.zip**，请勿单独解压。
2. 双击 **Install-Switchrail.command**。若已用安装程序安装过 0.10 版，按回车沿用原密钥。首次安装时输入 `create` 在本机生成专用签名身份，或输入现有签名身份的编号。专用私钥保存在登录钥匙串中。
3. 从「应用程序」中启动 Switchrail，在「设置 → 通用」中检查授权和快捷键。更换旧版临时签名时可能需要再次授权。

自 0.11 版起，安装在 `/Applications/Switchrail.app` 的应用会在启动时及每天检查 [稳定版本](updates/stable.json)。可在「设置 → 更新」中关闭自动更新或手动检查。若已有更新在等待，可点击「安装并重新启动」。自动更新会等待空闲时间，在关闭设置窗口、结束切换操作并保存分组后重启。Switchrail 信任 GitHub 和 dpinney/Switchrail 的维护者。更新程序核对成功构建的提交、版本、大小和 SHA-256，在本机使用已保存的签名身份签名。若密钥丢失或签名要求改变，安装将停止。最近一次自动更新的备份保存在 `~/Library/Application Support/Switchrail/Local Signing/Previous-Update.zip`。本地签名未经 Apple 公证，系统仍有可能阻止打开。请只运行可信来源的安装程序。

请按照系统提示在「隐私与安全性」中操作。macOS 26 及更早版本使用「辅助功能」，27.0–27.2 使用 Device Control and Data Access，27.3 及以后版本使用 System & App Protection Override。若可选择应用，优先选择需要切换的应用。受限访问可能会影响全局快捷键。Switchrail 无需完全磁盘访问权限。详见 [Apple 权限说明](https://support.apple.com/en-us/149699)。

从菜单栏选择「查看本分支构建…」即可打开本分支的 GitHub Actions 页面。本版本不启动上游 Sparkle 更新器。

## 用键盘操作 Switch Bar

按 **⌘Tab** 后按住 ⌘ 并按回车，再松开 ⌘，即可保持列表打开并编辑分组。也可从菜单栏选择「聚焦 Switch Bar」。即使平时隐藏 Switch Bar，也会临时显示分组标题、固定标记和新建按钮。按 `Esc` 恢复之前的显示方式。

| 操作 | 左侧或右侧 | 底部 |
| --- | --- | --- |
| 选择项目 | ↑ ↓ | ← → |
| 跳转到其他分组 | ← → | ↑ ↓ |
| 调整窗口或分组的顺序 | ⌥↑ ⌥↓ | ⌥← ⌥→ |
| 将窗口移到其他分组 | ⌥← ⌥→ | ⌥↑ ⌥↓ |

- **J / K** 选择下一项或上一项。按 **S** 搜索。
- **H / L** 将所选窗口移至左半屏或右半屏，**C** 使其居中。
- **M / U** 最小化或还原，**Z / F** 切换缩放或全屏。部分应用不支持这些命令。
- 在 Switch Rail 中，**N**、**G**、**R** 也可单独使用。关闭窗口仍需 **⌘W**。
- 切换时 **Tab** 和 **Shift–Tab** 选择窗口，按回车保持列表打开后可切换分组。**Home** 和 **End** 选择第一项或最后一项。
- **空格** 打开所选项目。保持列表打开后也可按 **回车**。选中分组时，切换到该组在当前桌面最近使用的窗口。
- **P** 固定或取消固定窗口。移动或固定窗口会让当前视图使用保存的顺序。
- **⌘N** 调用所选应用的「新建窗口」命令（如支持）。**⌘W** 请求应用关闭所选窗口，应用仍可提示保存更改。
- **⌘G** 新建分组。**⇧⌘G** 新建分组并移入所选窗口。选中分组标题后，按 **⌘R** 重命名，或按 **⌘⌫** 或 **⌘W** 删除。确认删除后，窗口移到「未分组」，保持打开。
- **?** 显示当前布局的快捷键。

## 如果按 Command–Tab 没有显示 Switch Rail

1. 打开两个窗口，按住 **Command** 并轻按 **Tab**。保持按住 **Command** 查看列表，松开即可切换。
2. 从菜单栏选择「显示 Switch Rail」。列表会保持打开，直到选择窗口或取消。如果能看到列表，请检查「设置 → 快捷键 → 所有窗口」，并退出其他占用该快捷键的应用。
3. 在「设置 → 通用」中查看权限与快捷键状态。若仍出现系统应用切换器，点击「在访达中显示」确认当前运行的副本，按上述步骤授权 Switchrail 并点击「重新启动快捷键」。必要时退出并重新启动。只有窗口预览需要录屏权限。

## 使用

- `⌘Tab`：打开 Switch Rail，显示所有窗口；继续按 `Tab` 或按 `↓` 向前选择，按 `⇧Tab` 或 `↑` 向后选择。
- `Command + 反引号`：在 Switch Rail 中显示当前应用的窗口。
- 分组模式：打开 Switch Rail 后，按 `←` 或 `→` 进入高亮窗口所属的分组。继续按住打开 Switch Rail 时的修饰键，用 `Tab` 和 `⇧Tab` 在组内循环，用 `←` 和 `→` 切组，用 `⇧←` 或 `⇧→` 返回全局列表。在「设置 → Switch Rail」选择默认视图，或在「设置 → 快捷键」录入一个用于进出分组模式的快捷键。
  关闭「设置 → Switch Rail → 启用分组」会隐藏分组标签和入口，并停用分组模式快捷键。Switch Bar 仍可使用分组。
- 搜索：打开 Switch Rail，按 S，松开修饰键，输入应用名或窗口标题，按回车即可切换。忽略大小写，匹配连续文本，支持空格组合搜索，如 `chr context`。`Backspace` 删除字符，删空后恢复窗口列表；无匹配时只关闭 Switch Rail。可搜索键盘直接输入的 Unicode 文本（包括重音字符）。中文应用名和标题可用不带声调的全拼匹配，如 `weixin` 或 `weix` 匹配“微信”；暂不支持首字母缩写（如 `wx`）和输入法组合窗口。
- `Esc`：取消切换；松开快捷键中的任一修饰键，激活选中的窗口（默认松开 `⌘`）。
- 自定义快捷键：在设置中点击相应快捷键，再按下 Command、Option 或 Control 与按键的组合。Shift 保留用于反向切换，Esc 取消录入。点击「恢复默认」可恢复 `⌘Tab`、`Command + 反引号`、分组方向键和 `⌃⌥⌘−`。
- 在「设置 → 快捷键 → 缩小当前窗口」中点击快捷键可重新录制，点击旁边的 × 可关闭。升级时若默认组合与已设置的快捷键冲突，原快捷键优先，缩小功能默认关闭。
- Switch Bar 中的 `＋`：新建分组。
- 分组显示：可在设置中隐藏「未分组」及其窗口，或隐藏「新建分组」按钮；未分组没有窗口时自动隐藏，自定义空分组保留。隐藏不会删除分组或窗口。
- 右键分组标题：重命名或删除分组。
- 拖动窗口：移入分组或调整顺序；拖动分组标题：调整分组顺序。
- 在「设置 → 布局」选择位置和对齐方式。关闭 Switch Bar 后仍可使用 Switch Rail。
- 显示内容：选择仅显示应用图标，或显示图标和窗口标题。底部栏空间不足时显示紧凑图标，并支持水平滚动。
- Switch Bar 宽度：左右两侧显示图标和标题时，可在「设置 → 布局」中拖动滑块调整为 94–376 点，默认 188 点；即时生效，重启后保留。底部栏和仅图标模式保持原有宽度。

测试时请先退出其他接管 `⌘Tab` 的工具，避免全局快捷键冲突。

## 从源码构建

需要 macOS 13 或更高版本，以及支持 Swift 5.9 的 Xcode Command Line Tools。

没有 Apple 开发证书时，使用 ad-hoc 签名构建：

```sh
git clone https://github.com/dpinney/Switchrail.git
cd Switchrail
swift test
SIGNING_MODE=adhoc ./scripts/build-app.sh
dist/Switchrail.app/Contents/MacOS/Switchrail --self-check
dist/Switchrail.app/Contents/MacOS/Switchrail --ui-self-check
open dist/Switchrail.app
```

构建脚本会验证签名标识符为 `com.dpinney.Switchrail`，并确认应用名称与可执行文件名称均为 `Switchrail`。若要从 SVG 重新生成图标，请在可通过命令行运行 Inkscape 的 Mac 上执行 `bash scripts/render-icons.sh`。

`--ui-self-check` 需要已登录的图形会话。它会短暂显示 Switch Bar 和 Switch Rail，并检查设置页面，不会请求辅助功能权限或安装全局快捷键。

默认运行 `./scripts/build-app.sh` 会使用钥匙串中唯一的 Apple Development 证书。存在多个证书时，通过 `CODE_SIGN_IDENTITY` 指定证书 SHA-1 或完整名称。稳定的开发签名可减少重建后辅助功能授权失效；Apple Development 签名仍不等于面向公众分发所需的 Developer ID 签名与 Apple 公证。

## 数据

Switchrail 0.9.1 使用独立的应用标识 `com.dpinney.Switchrail`。首次启动时会从 `local.opencontexts.app` 导入视图和快捷键偏好。如果没有现有布局，还会验证并复制 `~/Library/Application Support/OpenContexts/groups.json`，保留分组顺序和固定位置。原始数据保持不变。

分组与可恢复窗口的期望位置保存在：

```text
~/Library/Application Support/Switchrail/groups.json
```

应用优先使用应用标识和文档 URL 匹配窗口，没有文档 URL 时使用标题。无标题且无文档地址的窗口，以及“未分组”中存在匹配歧义的记录，仍可在本次运行中显示和拖动，但不会写入历史记录。自定义分组中可匹配的历史位置会保留。运行中修改窗口标题不会重新分组，已关闭且无法恢复的旧记录会自动清理。

读取分组文件失败时，仍可切换窗口。分组为只读状态，以免覆盖原文件。恢复文件或修复权限后，在设置中点击「重试」。写入失败时，更改暂时保留在内存中。点击「保存副本…」并选择新的文件名，即可导出更改或备份仍可读取的损坏文件。退出时会重试保存，若仍然失败，应用会提示你确认是否放弃更改。

## 开发与贡献

[开发计划](README.md#development-plan)中记录了 1.0.4 的窗口缩小功能、实机测试项目以及与 macOS 自带窗口布局功能的分工。

<details>
<summary>发布与签名</summary>

推送 `v*` 标签后，GitHub Actions 会构建 Universal DMG，并将 DMG、`SHA256SUMS.txt`、含有 DMG EdDSA 签名的 `appcast.xml` 和与 DMG 同名的 Markdown 更新说明发布到 GitHub Releases。说明从 `CHANGELOG.md` 的当前版本提取，本分支不启动 Sparkle 更新器。流水线校验说明链接、上传全部产物后，再公开发布。

Developer ID 模式默认启用签名与 Apple 公证，需要配置 `APPLE_CERTIFICATE_P12_BASE64`、`APPLE_CERTIFICATE_PASSWORD`、`APPLE_ID`、`APPLE_TEAM_ID` 和 `APPLE_APP_SPECIFIC_PASSWORD`。固定自签名模式使用同一份名为 `OpenContexts Release Signing` 的证书签署所有版本：将包含私钥的 P12 文件以 Base64 编码存入 GitHub Actions Secret `OPENCONTEXTS_CERTIFICATE_P12_BASE64`，将导出密码存入 `OPENCONTEXTS_CERTIFICATE_PASSWORD`，并将仓库变量 `RELEASE_SIGNING_MODE` 设为 `self-signed`。本地可用 `SIGNING_MODE=self-signed CODE_SIGN_IDENTITY=<证书 SHA-1> ./scripts/build-app.sh release` 构建。请安全备份这份证书与私钥；更换证书会改变应用代码身份，可能再次要求辅助功能授权。

三种模式都必须配置 GitHub Actions Secret `SPARKLE_ED_PRIVATE_KEY`，其私钥须与 `config/sparkle-public-key.txt` 中的公钥配对。当前发布校验只支持 Sparkle `generate_keys` 新格式导出的 Base64 编码 32 字节 seed，不支持旧版 96 字节密钥。缺少所需凭据时流水线会停止，不会自动降级签名。发布前需递增 `VERSION`。

没有 Apple 发布凭据时，可将仓库变量 `RELEASE_SIGNING_MODE` 设为 `self-signed`。此模式仍生成 EdDSA 签名更新，但未经 Apple 公证，Gatekeeper 可能阻止打开；从旧版 ad-hoc 签名切换到固定证书时，辅助功能权限可能需要重新授予一次。后续版本只要继续使用同一证书、应用标识和安装路径，代码身份即可保持稳定。Apple 不建议用自签名证书公开分发应用。设为 `adhoc` 可用于内部测试，但每次更新都可能重新授权；删除变量或设为 `developer-id` 可恢复 Developer ID 发布流程。

</details>

## 许可证

本项目采用 [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0)。允许在遵守许可证条款的前提下商业使用、修改和分发。
