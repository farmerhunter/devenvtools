# devenvtools

Shell utilities for local development environment setup.

## 安装

```sh
# 代理 + GitHub 路由（默认自动配置，macOS 含 IDE 支持）
./setup-zsh-proxy-github-modular.zsh

# ls / eza 样式美化
./setup-ls-style-modular.zsh

# ChatGPT 主题自动切换
./chatgpt-theme.sh auto

source ~/.zshrc
```

## 验证

```sh
proxy_test          # 测试代理是否可用
proxy_status        # 查看代理和 GitHub 连通状态
github_route_auto   # 自动选择 GitHub 最佳路由
```

## 更多选项

每个脚本都支持 `--help` 查看完整用法。代理端口不同时：

```sh
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:7890
```

代理 + GitHub 路由的详细用法、全部命令、IDE agent 支持和故障排查见 **[docs/proxy-github-setup.md](docs/proxy-github-setup.md)**。
