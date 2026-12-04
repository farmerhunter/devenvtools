# devenvtools

本地开发环境工具集。以下工具可按需独立使用，不需要一次全部安装。

## Terminal 一键安装

安装、迁移、更新和回退 Zsh、Oh My Zsh、FHCompact 与 eza 的列表配置，不包含代理设置。

从 [Terminal v1.0.0](https://github.com/farmerhunter/devenvtools/releases/tag/terminal-v1.0.0) 下载 `terminal-setup.sh` 和 `SHA256SUMS`，无需 clone 仓库。[Terminal 安装指南](docs/terminal-setup.md)包含新 Mac 和 Ubuntu 的校验、安装与回退命令；只想单独安装主题或列表配置，见[兼容入口](docs/terminal-setup.md#现有独立安装兼容入口)。

## Proxy + GitHub 路由

为 Zsh 配置代理辅助命令和 GitHub 路由。从仓库目录运行，将下例端口改为本机正在运行的代理端口：

```sh
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:15236
```

新开一个 Zsh 会话，运行 `proxy_status` 查看状态，或运行 `proxy_test` 测试代理。`github_route_auto` 可自动选择 GitHub 路由。详见 [Proxy + GitHub 路由指南](docs/proxy-github-setup.md)。

## Codex 本地备份与恢复

从仓库目录运行。创建新备份前先完全退出 Codex，再预览并执行：

```sh
./codex-backup.py backup --dry-run
./codex-backup.py backup
```

当天默认备份目录已存在时，`backup`（含 `--dry-run`）会直接校验并报告结果，可以在 Codex 运行时执行。如果校验失败，命令会返回错误，保留已有备份。显式指定 `--target` 时，该路径必须尚不存在。

校验或隔离恢复时，将 `YYYYMMDD` 换成实际备份日期：

```sh
./codex-backup.py verify --backup ~/.codex_backup/.codex.bak.YYYYMMDD
./codex-backup.py restore --backup ~/.codex_backup/.codex.bak.YYYYMMDD
```

默认恢复到 `~/.codex_backup/.codex.restored.YYYYMMDD`，不会覆盖或移动现有 `~/.codex`。隔离恢复可在 Codex 运行时执行；当前版本不提供自动切换、覆盖或删除。若以后手动用恢复结果替换实际配置，仍须先退出 Codex。

## ChatGPT 主题

从仓库目录运行以下命令，自动切换 ChatGPT 主题：

```sh
./chatgpt-theme.sh auto
```
