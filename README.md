# devenvtools

Shell utilities for local development environment setup.

## Terminal 一键安装与配置

统一入口的设计覆盖 Zsh、Oh My Zsh、FHCompact 和 eza，以及新环境安装、旧配置迁移、更新和回退。规划和测试矩阵集中在 [Terminal 一键安装设计](docs/terminal-setup.md)。

统一入口仍处于设计阶段。目前可以使用下方的独立 eza 命令和 FHCompact 兼容入口。

## 安装

```sh
# 代理 + GitHub 路由（默认代理 http://127.0.0.1:15236）
./setup-zsh-proxy-github-modular.zsh

# 如果你的代理端口不同，指定 --proxy：
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:你的端口

# ls / eza 样式美化
./setup-ls-style-modular.zsh

# ChatGPT 主题自动切换
./chatgpt-theme.sh auto

# Codex 本地环境备份（默认写入 ~/.codex_backup/.codex.bak.YYYYMMDD）
./codex-backup.py backup

source ~/.zshrc
```

## FHCompact 双行提示符（现有独立入口）

每台 Mac 需要已有 Git、Zsh 和 Oh My Zsh。首次使用先把仓库克隆到准备长期保留的位置，例如 `git clone https://github.com/farmerhunter/devenvtools.git ~/devenvtools`。已有克隆可以直接使用。在平时使用的 Zsh 中进入仓库目录，运行下面这条安装命令。

```zsh
ZSH_CUSTOM="${ZSH_CUSTOM:-${ZSH:-$HOME/.oh-my-zsh}/custom}" ./setup-fhcompact.zsh
```

这条命令将当前 shell 的自定义目录传给脚本，即使 `ZSH_CUSTOM` 只在 `.zshrc` 中赋值也能生效。脚本在该目录的 `themes/FHCompact.zsh-theme` 创建指向克隆的符号链接。默认位置为 `$ZSH/custom/themes`。

**启用。** 打开当前 Zsh 使用的 `${ZDOTDIR:-$HOME}/.zshrc`，记下原主题。在加载 Oh My Zsh 的语句之前，将生效的主题选择改成下面这行。保留原有加载语句和其他配置，然后打开新的终端标签页。

```zsh
ZSH_THEME="FHCompact"
```

第一行显示当前路径、Git 分支和改动标记，第二行的闪电随上一条命令的退出状态变色。

**更新。** 在同一克隆中运行 `git pull --ff-only`，打开新标签页即可加载新版。也可重跑安装命令，现有链接会继续使用。

**同名文件。** 如果安装报告冲突，先查看提示的路径。Oh My Zsh 会优先加载自定义目录根部的 `FHCompact.zsh-theme`。若要保留自己的版本，可继续使用原配置。若要迁移到仓库版，先将原文件与仓库中的 `themes/FHCompact.zsh-theme` 比对，移到尚未使用的备份路径，再运行安装命令。同名目录、指向其他位置的链接和断链也需要先由你处理。

**回退。** 在 `.zshrc` 恢复原主题选择，打开新标签页。若原先使用的是本地版 FHCompact，先用 `ls -l` 核对安装位置的链接确实指向本克隆，再用 `unlink` 移除该链接，将备份放回原路径，保留 `ZSH_THEME="FHCompact"` 并打开新标签页。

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
