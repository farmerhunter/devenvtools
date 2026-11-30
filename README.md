# devenvtools

Shell utilities for local development environment setup.

## Terminal 一键安装与配置

统一入口覆盖 Zsh、Oh My Zsh、FHCompact 和 eza，以及新环境安装、旧配置迁移、更新和回退。平台范围、构建步骤和测试矩阵见 [Terminal 一键安装设计](docs/terminal-setup.md)。

首发已在 Apple Silicon Mac 的实际用户 Terminal 中试用，并在 Ubuntu 24.04 arm64 容器的交互 Zsh 中验收。Ubuntu 图形终端、Intel macOS、WSL 及其他 Linux 未验收。

从 [Terminal v1.0.0 正式版](https://github.com/farmerhunter/devenvtools/releases/tag/terminal-v1.0.0) 下载 `terminal-setup.sh` 和 `SHA256SUMS`，不需要 clone 仓库。只想单独安装主题或列表配置时，见[兼容入口](docs/terminal-setup.md#现有独立安装兼容入口)。

### 新 Mac：从下载到回退

**1. 准备系统依赖。** 先运行 `xcode-select -p` 和 `brew --version`。缺少 Command Line Tools 时，运行 `xcode-select --install` 并完成系统安装；缺少 Homebrew 时，按 [Homebrew 官网](https://brew.sh/)安装，再按安装提示设置 `PATH`，确保当前窗口能运行 `brew --version`。本项目的脚本不安装这两项。

**2. 下载、校验并预览。** 把同一版本的两个文件放在一个目录。以下命令会下载到 `~/Downloads/devenvtools-terminal-v1.0.0`，并且只在哈希校验通过后运行预览：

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

脚本复用可用的 Git、Zsh、Oh My Zsh 和 eza，按计划补齐缺项，并在修改已有 `.zshrc` 前备份。空白配置默认启用 FHCompact，已有主题和登录 shell 保留。新开 Terminal 窗口，如果是 Bash，先运行 `/bin/zsh -il`，再运行 `ll --version` 确认 `ll` 实际调用 eza。

**4. 回退。** 保留原安装脚本和校验文件。需要时从能正常启动的 Shell 执行，例如 Bash（`/bin/bash --noprofile --norc`）：

```sh
cd "$HOME/Downloads/devenvtools-terminal-v1.0.0" &&
shasum -a 256 -c SHA256SUMS &&
sh ./terminal-setup.sh --rollback
```

回退只撤销最近一次托管配置变更，不卸载已安装的软件包。如果提示配置冲突，先备份当前文件，再按报告给出的路径比对，不要用旧备份整份覆盖 `.zshrc`。

### Ubuntu 24.04

使用系统现有可信 apt 源。在同一目录下载正式版的两个文件后，运行 `sha256sum -c SHA256SUMS && sh ./terminal-setup.sh --plan`。确认校验通过且计划无冲突后，运行 `sh ./terminal-setup.sh --apply`。若默认 Shell 是 Bash，在新终端运行安装报告给出的 Zsh 路径加 `-il`，再用 `ll --version` 检查。需要回退时，从可用的 Shell 执行 `sha256sum -c SHA256SUMS && sh ./terminal-setup.sh --rollback`。

### 装完以后怎么改

- **先看安装结果。** 预览会列出待安装的依赖、主题策略和配置目标。安装报告会给出实际使用的 `.zshrc`、托管目录、备份路径和会话入口。
- **换主题。** 在实际生效的 `.zshrc` 中、加载 `oh-my-zsh.sh` 之前设置 `ZSH_THEME`，然后正常重开终端。本机自定义主题可用独立名字放在 `ZSH_CUSTOM/themes`。切回时用 `ZSH_THEME="FHCompact"`。这个选择独立于 eza、插件和登录 shell。
- **改别名。** 在列表模块加载之后定义自己的别名。若 Zsh 启动异常，从可用的 Shell 按上面的步骤回退。
- **把满意的改动带到新机器。** 先用独立主题名或本机用户配置试改，正常重开终端确认效果。满意后，可以告诉 Codex 本机文件的位置和要带回的具体改动，先看仓库 diff，再提交 PR；也可以用 Git 手工完成。只提交选中的改动。通用改进随包含它的候选版本或发布版安装，在干净环境确认效果；个人偏好由自己管理，继续放在用户配置中。

## 安装

```sh
# 代理 + GitHub 路由（默认代理 http://127.0.0.1:15236）
./setup-zsh-proxy-github-modular.zsh

# 如果你的代理端口不同，指定 --proxy：
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:你的端口

# ChatGPT 主题自动切换
./chatgpt-theme.sh auto

# Codex 本地环境备份（默认写入 ~/.codex_backup/.codex.bak.YYYYMMDD）
./codex-backup.py backup

source ~/.zshrc
```

## 验证

```sh
proxy_test          # 测试代理是否可用
proxy_status        # 查看代理和 GitHub 连通状态
github_route_auto   # 自动选择 GitHub 最佳路由
```

## Codex 本地环境备份与恢复

备份会读取正在使用的 `~/.codex`，因此必须先完全退出 Codex：

```sh
./codex-backup.py backup --dry-run
./codex-backup.py backup
```

校验和隔离恢复：

```sh
./codex-backup.py verify --backup ~/.codex_backup/.codex.bak.YYYYMMDD
./codex-backup.py restore --backup ~/.codex_backup/.codex.bak.YYYYMMDD
```

恢复默认写入 `~/.codex_backup/.codex.restored.YYYYMMDD`，不会覆盖或移动现有
`~/.codex`，所以隔离恢复可以在 Codex 运行时执行。当前版本不提供自动切换、
覆盖或删除命令；未来如切换恢复结果到真实 `~/.codex`，仍必须先退出 Codex。

## 更多选项

每个脚本都支持 `--help` 查看完整用法。

代理 + GitHub 路由的详细用法、全部命令、IDE agent 支持和故障排查见 **[docs/proxy-github-setup.md](docs/proxy-github-setup.md)**。
