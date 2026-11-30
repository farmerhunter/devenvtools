# Terminal 一键安装与配置

首发制品见 [Terminal v1.0.0](https://github.com/farmerhunter/devenvtools/releases/tag/terminal-v1.0.0)。规划见 [Epic #23](https://github.com/farmerhunter/devenvtools/issues/23)，设计审阅见 [#24](https://github.com/farmerhunter/devenvtools/issues/24)，实际验收证据见 [#27](https://github.com/farmerhunter/devenvtools/issues/27)。

## macOS 安装与回退

首发已在 Apple Silicon Mac 的实际用户 Terminal 中试用；Intel macOS 未验收。不需要 clone 仓库。

**1. 准备系统依赖。** 先运行 `xcode-select -p` 和 `brew --version`。缺少 Command Line Tools 时，运行 `xcode-select --install` 并完成系统安装；缺少 Homebrew 时，按 [Homebrew 官网](https://brew.sh/)安装，再按安装提示设置 `PATH`，确保当前窗口能运行 `brew --version`。本项目的脚本不安装这两项。

**2. 下载、校验并预览。** 从同一版本的发布页取得 `terminal-setup.sh` 和 `SHA256SUMS`。以下命令会下载到 `~/Downloads/devenvtools-terminal-v1.0.0`，并且只在哈希校验通过后运行预览：

```sh
mkdir -p "$HOME/Downloads/devenvtools-terminal-v1.0.0" &&
cd "$HOME/Downloads/devenvtools-terminal-v1.0.0" &&
base='https://github.com/farmerhunter/devenvtools/releases/download/terminal-v1.0.0' &&
curl -fLO "$base/terminal-setup.sh" &&
curl -fLO "$base/SHA256SUMS" &&
shasum -a 256 -c SHA256SUMS &&
sh ./terminal-setup.sh --plan
```

看到 `terminal-setup.sh: OK` 再继续。`--plan` 只列出缺少的依赖、目标 `.zshrc` 和主题策略，不修改配置。

**3. 安装并试用。** 确认预览无冲突后，在同一目录运行：

```sh
sh ./terminal-setup.sh --apply
```

脚本复用可用的 Git、Zsh、Oh My Zsh 和 eza，按计划补齐缺项，并在修改已有 `.zshrc` 前备份。空白配置默认启用 FHCompact，已有主题和登录 shell 保留。安装报告会给出实际使用的 `.zshrc`、托管目录和备份路径。新开 Terminal 窗口，如果是 Bash，先运行 `/bin/zsh -il`，再运行 `ll --version` 确认 `ll` 实际调用 eza。

**4. 回退。** 保留原安装脚本和校验文件。需要时从能正常启动的 Shell 执行，例如 Bash（`/bin/bash --noprofile --norc`）：

```sh
cd "$HOME/Downloads/devenvtools-terminal-v1.0.0" &&
shasum -a 256 -c SHA256SUMS &&
sh ./terminal-setup.sh --rollback
```

回退只撤销最近一次托管配置变更，不卸载已安装的软件包。如果提示配置冲突，先备份当前文件，再按报告给出的路径比对，不要用旧备份整份覆盖 `.zshrc`。

## Ubuntu 24.04 安装与回退

使用系统现有可信 apt 源。首发只验收了 Ubuntu 24.04 arm64 容器中普通用户的交互 Zsh，未验收 Ubuntu 图形终端及其他架构。

在同一目录下载同一版本的两个发布文件后，运行 `sha256sum -c SHA256SUMS && sh ./terminal-setup.sh --plan`。确认校验通过且计划无冲突后，运行 `sh ./terminal-setup.sh --apply`。若默认 Shell 是 Bash，在新终端运行安装报告给出的 Zsh 路径加 `-il`，再用 `ll --version` 检查。需要回退时，从可用的 Shell 执行 `sha256sum -c SHA256SUMS && sh ./terminal-setup.sh --rollback`。

## 目标与适用范围

在新机器或需要重建配置时，通过一次脚本运行准备依赖、安装体验配置，并确认用户选定的新会话入口可用。已有用户可以用同一入口迁移、重跑、更新和回退。

- 安装 Zsh、Oh My Zsh、FHCompact 以及 eza 的现有配色和 `l`、`ll`、`la`、`lt`、`tree`、`ldeep` 行为。空白环境默认启用 FHCompact，已有用户主题默认保留。`ls` 原命令仍可直接使用。
- 补全沿用 Oh My Zsh，避免重复初始化。新环境给出轻量的历史与按键默认值，已有值优先。可共享的是行为设置，实际历史、凭据和机器路径留在本机。
- Nerd Font、图标及切换登录 shell 由用户显式选用。GUI 终端偏好由显示端负责，SSH 远端或 WSL 内的安装不会替用户改宿主应用配置。
- 代理、GitHub 路由、完整 dotfiles 接管和原生 PowerShell 配置各有自己的生命周期，继续独立。

## 分发与平台契约

入口使用 POSIX `sh`，按版本发布为自包含脚本，内嵌 FHCompact 和 eza 配置。新机器可用浏览器或现有 HTTPS 客户端从项目发布页下载到本地，核对发布清单中的 SHA-256 后再执行，一次执行覆盖依赖准备和配置。校验值用于确认收到指定版本的制品，来源信任仍依赖官方发布页与操作者获取校验值的渠道。

| 平台 | 首期安排 | 依赖与前置条件 |
| --- | --- | --- |
| macOS Apple Silicon | 原生 Shell 验收通过，实际用户在 Terminal 试用正常 | 使用已配置的 Homebrew 及其所需的 Command Line Tools。预检识别 Homebrew 路径和当前架构；缺失时给出前置条件，不自动引导系统级安装。 |
| macOS Intel | 未验收 | 不以 Apple Silicon 的结果代替 Intel 验收。 |
| Ubuntu 24.04 arm64 | 普通 Bash 用户的容器安装及 Zsh PTY 验收通过；未验证图形终端 | 使用系统现有可信 apt 源。先查明包可用性，再请求所需权限。 |
| Debian、其他 Linux | 后续验证 | 即便有 apt 路径，支持范围仍以对应发行版、架构及软件包验收为准。 |
| Windows + WSL | 后续验证 | 复用通过验证的 Linux 发行版路径；Windows Terminal 的 profile 和字体在 Windows 端配置。 |

优先复用满足所需功能的 Git、Zsh、Oh My Zsh 和 eza。新安装只调用计划中明示的包管理器；现有包源无法提供依赖时停止或由用户主动选择系统 `ls` 降级。降级必须注明为「基础列表可用」，完整 eza 功能和测试通过后才记作体验就绪。新装 Oh My Zsh 使用其官方仓库的明确提交，先完整取得资源，再接入启动配置；复用外部安装时保留其更新策略。自动新增第三方软件源、隐式升级和后台下载不属于本流程。

参考：[eza 安装说明](https://github.com/eza-community/eza/blob/main/INSTALL.md)、[Oh My Zsh 安装器](https://github.com/ohmyzsh/ohmyzsh/blob/master/tools/install.sh)、[Zsh 启动文件顺序](https://zsh.sourceforge.io/Doc/Release/Files.html)、[Microsoft WSL 安装文档](https://learn.microsoft.com/en-us/windows/wsl/install)。

## 用户路径和加载顺序

1. **预览。** 普通入口先列出缺项、包源、权限、目标文件、修改摘要、冲突与生效方式。独立预览模式不联网、不提权、不写文件，不为推断变量而执行任意用户启动文件。
2. **安装或迁移。** 用户确认后准备缺失依赖。资源安装至稳定的用户目录，建议默认配置根为 `${XDG_CONFIG_HOME:-$HOME/.config}/devenvtools/terminal`。托管内容使用版本目录，暂存与备份留在本机。移动制品或开发 checkout 后，当前配置仍可加载。
3. **启用。** 安装器统一写入启动配置。根据实际的 `ZDOTDIR`、`ZSH` 和 `ZSH_CUSTOM` 解析路径。对在启动脚本内动态计算且无法可靠识别的路径，要求显式指定并验证。新环境生成最小 `.zshrc`。已有环境只调整能明确归属的加载点，并复用已有 Oh My Zsh 初始化。主题选择置于初始化之前，列表别名在插件之后加载，用户可以在列表模块之后定义自己的别名。
4. **进入新会话。** 已经使用 Zsh 的用户按平时方式重开终端。选择切换登录 shell 的用户，在独立确认后执行平台允许的切换，并验证其实际生效。保留 Bash 的用户可在新终端重复运行 `zsh -il`，或选用以报告中的 Zsh 路径和 `-il` 参数启动的终端 profile。安装结果列明新增、复用和保留的内容、实际生效的 `.zshrc`、托管目录、已选终端入口、备份位置和恢复入口，并区分「配置已写入」「新会话已验证」与「仍需登录生效或打开指定 profile」。
5. **更新与回退。** 重跑相同版本应无重复修改。更新以显式选择的目标版本为输入，只替换托管内容，保留用户的主题选择和自定义主题。回退撤回可确认的托管变更并保留用户后续编辑；若用户已改动托管范围，提示冲突并提供备份路径。Zsh 无法启动时，可从 Bash 等可用会话执行报告中的恢复步骤，或按备份比对并手动恢复相关段落。已安装的系统软件和已有 Oh My Zsh 保留。

### 主题由用户选择

v1 沿用 Oh My Zsh 的 `ZSH_THEME`。安装器提供 FHCompact，空白环境将其写为初始值，已有主题只有在用户明确选择 FHCompact 后才切换。用户长期使用的 `ZSH_THEME` 赋值留在实际生效的 `.zshrc` 中，与生成的托管资源分开。安装器只在首次配置或一次明确接管时写入该选择。后续重跑和更新不得重置它或覆盖用户自己的主题文件。

用户可以在 `oh-my-zsh.sh` 加载前更改 `ZSH_THEME`，正常重开终端即可生效。自定义主题可用独立名字放在本机 `ZSH_CUSTOM/themes`，切回时将值改为 `FHCompact`。这一操作不改变 eza、插件或登录 shell。主题调整沿用普通启动配置的冲突检查、备份和恢复流程。

### 本机试改、提交与复现

1. 在实际 `ZSH_CUSTOM/themes` 中用独立名字保存 FHCompact 的本机副本，并在 Oh My Zsh 初始化前选择该主题。别名在列表模块之后定义，其他交互偏好写在用户配置处。正常重开终端试用，确认所见的主题和列表命令行为。
2. 满意后可告诉 Codex 本机文件路径和需要带回的具体改动，请它将选中的片段映射到对应仓库源码，给出 diff 供确认，再走 Git/PR 流程。也可直接用 Git 手工提交 PR。当前主题源码是 [FHCompact.zsh-theme](../themes/FHCompact.zsh-theme)，列表配置当前由 [setup-ls-style-modular.zsh](../setup-ls-style-modular.zsh) 生成；后续以候选提交中的源码布局为准。正式记录是仓库 diff 和 PR。只带回选中片段，整份 `.zshrc`、历史记录、凭据及机器路径留在本机。
3. 适用于大家的改动由 PR 审阅决定是否进入默认配置。个人偏好保存在用户自己的配置或自行维护的版本中。复现通用改动时，从包含该改动的候选提交或其发布版安装，再于干净环境重开终端。现有版本使用对应提交的独立安装入口；统一入口交付后使用该版本的发行制品。个人配置由用户通过自己选定的方式带到新机器。v1 使用已有 Git/PR 流程，设计不包含导出命令或自动同步。

旧版迁移只识别有来源证据的 `#21` checkout 链接和 eza 管理块。身份不明的同名文件、损坏的标记、覆盖托管别名的手写定义、无法确定的条件加载及提前 `return` 都进入冲突结果。已有不同主题本身是应保留的用户选择。迁移预览说明旧入口、修改位置及接管影响。若同名文件会遮蔽拟启用的 FHCompact，先处理冲突。配置语法通过后仍需验证实际加载的主题。

## 配置提交和失败恢复

- **单一提交点。** 按用户加锁，先准备并验证新的版本目录和候选启动配置，再将同文件系统的候选 `.zshrc` 原子替换为生效配置。候选文件须能完整引用新资源，原配置所需资源留到历史版本可安全清理时再处理。识别为 dotfiles 管理器的链接、只读配置或不明共享目录时，默认停止并说明归属。
- **最小恢复记录。** 保存工具版本、变更范围、原文件的备份及元数据、预期变更前后摘要、已完成的依赖安装与当前阶段。备份使用受限权限；报告仅列位置、动作与结果，避免输出启动配置原文和凭据。替换前重新核对内容、链接目标和权限，检测到漂移就停止。
- **部分失败可区分。** 包安装中途失败时保留已有配置，如实列出已装依赖。写入前中断继续使用旧配置。切换后但记录尚未完成时，对照摘要确定当前处于旧版、新版或人工改动，再恢复记录或提示冲突。无法确定时保留现场。回退以托管区块和原设置为单位，用户编辑过的整份文件不得用旧备份覆盖。
- **并发边界。** 锁负责串行化本工具。普通编辑器可能在最后一次核对与替换之间写入；实现验收要验证漂移检查、冲突报告和可用备份。全局包管理器事务和登录 shell 切换分别报告；配置回退的成功不能替代两者的状态说明。

## 验证矩阵

隔离 HOME 与包管理器替身覆盖计划、故障和权限场景。真实交互 Zsh 的 PTY 覆盖加载顺序与输出，但不替代桌面终端的视觉验收。下表保留完整验证目标；此次发布接受 macOS 实际用户试用和 Ubuntu 容器 PTY 的证据，Ubuntu 图形终端及未实测平台不计作通过。实际启动方式、版本和结论见 #27。

| 场景 | 必须观察到的结果 |
| --- | --- |
| Ubuntu 只有 Bash，缺 Zsh 和 Git；macOS 有可用 Homebrew | 已核对的发行制品由 `sh` 启动，确认后补齐缺项。关闭再开真实终端，看到 FHCompact 渲染，`ll` 实际执行 eza。移动下载文件或原 checkout 后依然可用。 |
| 缺 Homebrew/CLT、apt 无候选包、不支持架构、拒绝提权 | 清楚显示具体缺项和来源；启动文件及生效版本保持原状。明确选用系统列表时，应报告降级程度，并测试别名是否可用。 |
| 纯预览；制品哈希不匹配；下载截断或网络失败 | 预览没有网络、写入或提权；错误制品未到达执行步骤；安装期间网络失败没有启用残缺配置。 |
| 已有 Oh My Zsh、插件、旧 checkout 链接和 eza 管理块；路径含空格、自定义 `ZDOTDIR`/`ZSH_CUSTOM` | 已有插件和用户行保留，只加载一次主题 hook 和列表模块；第二次执行不产生重复块。确实启用本机托管版本。 |
| 已有其他主题，或用户从 FHCompact 改用本机自定义主题 | 正常重开终端，确认 FHCompact 生效且 `ll` 可用；改为本机独立名字的主题后再重开，确认实际主题和 `ll`。重跑和更新后各重开一次，确认选择与主题文件保留。改回 `FHCompact` 后再次重开，确认主题切回且 `ll` 仍可用。另以既有其他主题全新接入安装器，未选接管时仍加载原主题。 |
| 用户在本机试改后，选取一个通用改动提交 PR | 从正常新会话观察本机改动。PR 的 diff 只包含选中的源码改动，检查其他个人设置、历史、凭据和机器路径未进入 PR。再从包含该改动的候选提交或发布版在干净环境走对应安装路径，重开终端观察到选中的行为。 |
| 主题同名遮蔽、提前 `return`、后置别名覆盖、断链、半个管理块、只读或未知符号链接 | 给出可定位的问题与处理方式；拒绝不明接管。测试故意让 `zsh -n` 通过但主题或 `ll` 未生效，判定仍为失败。 |
| 包管理器部分成功、磁盘不足、配置提交前后中断 | 记录已装或未知的依赖状态。旧或新配置仍可启动，且可辨认当前生效代。重试不产生重复配置。 |
| 双实例同时运行、预览后用户编辑、更新后回退、回退前手改托管区 | 本工具只有一个提交者；检测到文件漂移停止覆盖；回退能保留非托管区的后续编辑，托管区冲突则报告并保全备份。 |
| 主题行为、图标与终端宽度 | 普通与嵌套 Git 目录、脏工作树、命令失败退出码均有可观察输出；验证窄窗口/缩放和无 Nerd Font 时的可读表现。 |
| SSH、WSL、用户保留原登录 shell | SSH 交互入口可用，非交互远程命令的输出与退出码不被主题污染。WSL 在 Windows Terminal 真实入口验证后才标注支持；保留登录 shell 的用户走已选的 Zsh 启动方式。 |

## 交付依赖与文档迁移

1. 审阅设计 [#24](https://github.com/farmerhunter/devenvtools/issues/24)，定稿首发平台与分发前置条件。
2. 打通无 Git/Zsh 的 bootstrap，交付可预览的跨平台依赖准备。
3. 接入配置所有权、旧版迁移、更新恢复和正常新会话验证。
4. 完成跨平台验收后，根 README 将已验证的一键入口作为默认路径。旧入口移入兼容说明，并保留从现有安装迁移和回退的方法。

统一入口取代 [#21 的独立主题安装方案](https://github.com/farmerhunter/devenvtools/issues/21) 成为 Terminal 的默认安装路径。根 README 作为各工具的索引，完整 Terminal 安装步骤集中在本页。其 [PR #22](https://github.com/farmerhunter/devenvtools/pull/22) 是原有能力的历史记录，旧入口保留在兼容章节。[#27](https://github.com/farmerhunter/devenvtools/issues/27) 记录各平台的实际验收证据。

## 构建候选制品

维护者在对应提交的仓库根目录运行以下命令。最后一个参数必须是尚不存在的绝对目录；同一提交、主题 pin 和版本文字生成同样的制品文件及校验值。正式发布使用经审阅的版本号，临时验收可使用独立候选号。

```sh
sh tools/terminal-setup/build-release.sh terminal-v1-candidate \
  "$(cat tools/terminal-setup/oh-my-zsh.commit)" /tmp/devenvtools-terminal-release
```

产物是 `terminal-setup.sh` 和 `SHA256SUMS`。验收时记录源码提交、制品校验值、Oh My Zsh 提交、平台和实际启动方式。运行 `--plan` 只预览，`--apply` 明确授权准备依赖并启用配置，`--rollback` 回退最近一次托管变更。可用 `--omz-dir` 或 `--custom-dir` 显式提供现有目录。仅在主动接管当前主题时用 `--use-fhcompact`。可选择 `--icons`，字体仍由终端显示端负责；主动降级时使用 `--use-system-ls`。

如果环境已经导出空的 `ZDOTDIR`，安装器会停止并提示取消设置或填写正确目录。它不为推断动态 shell 配置而执行用户启动脚本。对不能自动接受的源语句、符号链接和用户编辑，报告具体冲突及备份路径。

## 现有独立安装（兼容入口）

独立的 eza 配置入口仍是 `./setup-ls-style-modular.zsh`。默认只生成配置，按需运行 `--install` 安装 eza，或用 `--no-icons` 使用无图标配置。

已有 Git、Zsh 和 Oh My Zsh 的用户，可从一个长期保留的仓库克隆中独立安装 FHCompact：

```zsh
ZSH_CUSTOM="${ZSH_CUSTOM:-${ZSH:-$HOME/.oh-my-zsh}/custom}" ./setup-fhcompact.zsh
```

安装器在 `ZSH_CUSTOM/themes/FHCompact.zsh-theme` 创建指向克隆的符号链接。在实际 `.zshrc` 中记下原主题，改成 `ZSH_THEME="FHCompact"`，位置在加载 Oh My Zsh 之前；打开新终端生效。日后可在同一克隆中 `git pull --ff-only`，再打开新标签页。若安装提示同名目录、文件、其他链接或断链冲突，先核对实际路径和现有主题内容，再决定是否迁移。

回退独立入口时，在 `.zshrc` 恢复原主题并重开终端。若此前有本地 FHCompact，请先核对被替换的位置确实是指向本克隆的链接，再按自己的备份恢复原文件。
