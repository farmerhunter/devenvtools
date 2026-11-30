# devenvtools

Shell utilities for local development environment setup.

## Terminal 一键安装与配置

统一入口覆盖 Zsh、Oh My Zsh、FHCompact 和 eza，以及新环境安装、旧配置迁移、更新和回退。平台范围、构建步骤和测试矩阵见 [Terminal 一键安装设计](docs/terminal-setup.md)。

从 [Terminal v1.0.0](https://github.com/farmerhunter/devenvtools/releases/tag/terminal-v1.0.0) 下载同一版本的 `terminal-setup.sh` 和 `SHA256SUMS`。保留下载的脚本，需要时可用它回退。只想单独安装主题或列表配置时，见[兼容入口](docs/terminal-setup.md#现有独立安装兼容入口)。

首发已在 Apple Silicon Mac 的实际用户 Terminal 中试用，并在 Ubuntu 24.04 arm64 容器的交互 Zsh 中验收。Ubuntu 图形终端、Intel macOS、WSL 及其他 Linux 未验收。

macOS 需要预先准备好 Homebrew 和 Command Line Tools。Ubuntu 24.04 使用现有可信 apt 源。脚本复用可用的 Git、Zsh、Oh My Zsh 和 eza，按计划补齐缺项。空白环境默认启用 FHCompact；已有环境保留用户主题。

```sh
# macOS
shasum -a 256 -c SHA256SUMS
# Ubuntu
sha256sum -c SHA256SUMS
```

使用与你的平台对应的校验命令，确认通过后查看计划并安装：

```sh
sh terminal-setup.sh --plan
sh terminal-setup.sh --apply
```

默认保留登录 shell。若它是 Bash，在新的终端标签页运行 `zsh -il`，或在终端 profile 中将启动命令设为安装报告中的 Zsh 路径加 `-il`。输入 `ll` 检查列表风格。

### 装完以后怎么改

- **先看安装结果。** 预览会列出待安装的依赖、主题策略和配置目标。安装报告会给出实际使用的 `.zshrc`、托管目录、备份路径和会话入口。
- **换主题。** 在实际生效的 `.zshrc` 中、加载 `oh-my-zsh.sh` 之前设置 `ZSH_THEME`，然后正常重开终端。本机自定义主题可用独立名字放在 `ZSH_CUSTOM/themes`。切回时用 `ZSH_THEME="FHCompact"`。这个选择独立于 eza、插件和登录 shell。
- **改别名或恢复。** 在列表模块加载之后定义自己的别名。若 Zsh 启动异常，从可用的 Bash 会话（必要时用 `bash --noprofile --norc`）执行 `sh terminal-setup.sh --rollback`。若回退提示冲突，先备份当前文件，再按报告中的备份路径比对和恢复相关段落。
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
