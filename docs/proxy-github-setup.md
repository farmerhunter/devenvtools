# Proxy + GitHub 路由设置详解

`setup-zsh-proxy-github-modular.zsh` 在 zsh 中安装代理和 GitHub 路由辅助功能。它生成一个模块文件并注入到 `~/.zshrc`，提供一键代理检测、Git 代理配置、GitHub 路由切换等命令。

## 安装

```sh
# 把端口改成你自己的代理端口。常见端口：7890 (Clash), 7897, 1080, 1087, 10809
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:你的端口
source ~/.zshrc
```

安装完后会显示当前配置的代理地址及如何修改。也可以随时查看和切换：

```sh
proxy_status                      # 查看当前代理状态
proxy_switch http://127.0.0.1:7890  # 切换到其他端口
```

如果不确定代理端口，运行 `proxy_setup` 让它自动检测：

```sh
proxy_setup
```

### 安装选项

| 选项 | 说明 |
|------|------|
| `--proxy URL` | **默认代理地址**，默认 `http://127.0.0.1:15236`。这是你最可能需要改的选项 |
| `--test-url URL` | 代理连通性测试地址，默认 `https://api.github.com` |
| `--timeout SEC` | curl/ssh 超时秒数，默认 10 |
| `--no-proxy LIST` | 逗号分隔的 no_proxy 列表 |
| `--no-launchctl` | 跳过 macOS launchctl（默认在 macOS 上自动执行） |
| `--dry-run` | 预览操作，不修改文件 |

## 自动代理环境变量

安装后，每次 zsh 启动（新终端、IDE 终端、agent 进程）都会自动设置以下环境变量：

```
HTTPS_PROXY  HTTP_PROXY  ALL_PROXY
https_proxy  http_proxy  all_proxy
NO_PROXY     no_proxy
```

这意味着 `gh`、`curl`、`wget` 及所有识别这些标准变量的工具都会自动走代理，无需在每个 session 中手动执行 `proxy_setup`。

### 退出自动导出

```sh
# 当前 session 关闭代理
proxy_off

# 永久退出（在 ~/.zshrc 的 managed block 之前添加）
export PROXY_GITHUB_NO_AUTO_ENV=1
```

## 命令参考

### proxy_setup

自动检测可用代理，配置 Git 全局代理并设置当前 shell 代理环境变量。默认使用 `--global`（写入 `~/.gitconfig`），对所有 Git 操作生效。

```sh
proxy_setup                  # 自动检测
proxy_setup http://127.0.0.1:7890  # 指定代理
proxy_setup --local          # 仅当前仓库
```

### proxy_status

查看代理服务器、shell 代理、Git 代理及 GitHub 连通性。

```sh
proxy_status
```

### proxy_on / proxy_off

```sh
proxy_on                     # 开启代理
proxy_on http://127.0.0.1:7890  # 指定代理
proxy_off                    # 关闭 shell 代理（保留 Git 代理）
proxy_off --git              # 同时清除 Git 代理
```

### proxy_switch

切换到新的代理地址，测试通过后立即生效。

```sh
proxy_switch http://127.0.0.1:7890
```

### proxy_test

测试代理是否可用。

```sh
proxy_test                           # 测试所有已知候选代理
proxy_test http://127.0.0.1:7890     # 测试指定代理
```

### github_route_auto

自动选择并验证 GitHub 路由。优先级：HTTPS+代理 > HTTPS 直连 > SSH 443 > SSH 22。配置完成后执行 `git push --dry-run` 验证。

```sh
github_route_auto                     # 全局配置
github_route_auto --local             # 仅当前仓库
github_route_auto --test-only         # 仅测试，不改配置
```

### github_route_use

手动选择 GitHub 路由方式。

```sh
github_route_use auto                 # 自动选择
github_route_use https-proxy          # HTTPS + 代理
github_route_use https                # HTTPS 直连
github_route_use ssh-443              # SSH over 443
github_route_use ssh-22               # SSH over 22
github_route_use auto --local         # 仅当前仓库
```

### github_route_status

查看 GitHub remote、路由方式、Git 代理和 SSH 配置。

```sh
github_route_status
```

### github_route_reset

清除 GitHub 路由相关的 Git 全局设置。

```sh
github_route_reset
```

## 典型工作流

### 首次设置

```sh
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:你的端口
source ~/.zshrc
proxy_setup          # 配置 Git 全局代理
github_route_auto    # 配置 GitHub 路由
```

### 更换代理端口

```sh
proxy_switch http://127.0.0.1:7890
```

如需永久生效（重新生成模块时使用新端口）：

```sh
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:7890
source ~/.zshrc
```

### 临时直连 GitHub

```sh
proxy_off
github_route_use https
```

### 在特定仓库中测试

```sh
cd /path/to/repo
github_route_auto --local --test-only
```

## IDE 和 Coding Agent 支持

模块 source 时自动导出代理环境变量，因此 VSCode、Codex、Cursor 等 IDE 中启动的 zsh 终端和 agent 进程都能自动获取代理。

macOS 上安装器默认调用 `launchctl setenv` 设置 GUI 级环境变量。**重启 IDE** 后生效。如不需要：

```sh
./setup-zsh-proxy-github-modular.zsh --no-launchctl
```

三层代理覆盖：

| 层级 | 机制 | 影响范围 |
|------|------|----------|
| Git 全局 | `git config --global http.proxy` | 所有 git 操作 |
| Shell 环境 | `~/.zshrc` source 时自动 export | 所有 zsh 子进程 |
| GUI 环境 | `launchctl setenv` | macOS GUI 应用及其子进程 |

## 故障排查

```sh
# 全面状态检查
proxy_status
github_route_status

# 检查 Git 是否在使用代理
git config --show-origin --get-regexp '^(http|https)\.proxy$'

# 测试代理连通性
proxy_test

# 测试 GitHub API 连通性
curl -s -o /dev/null -w "%{http_code}" --max-time 5 https://api.github.com
```

如果 `curl https://github.com` 返回 200 但 `git push` 卡住，说明 Git 自身没走代理。用 `proxy_setup` 配置 Git 全局代理即可（IDE、agent、脚本发起的 git 命令都通过 `~/.gitconfig` 共享该代理）。

如果 IDE agent 仍无法访问 GitHub，确认 IDE 已重启（launchctl 需要重启 GUI 应用才能生效），并检查 `proxy_status` 输出。
