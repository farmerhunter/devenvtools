# devenvtools

Shell utilities for local development environment setup.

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
