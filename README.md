# devenvtools

Small shell utilities for local development environment setup.

## Scripts

- `chatgpt-theme.sh` controls ChatGPT for macOS appearance behavior.
- `setup-ls-style-modular.zsh` installs a modular zsh `ls`/`eza` style setup for macOS and Linux.
- `setup-macos-ls-style-modular.zsh` is a compatibility wrapper for the old filename.
- `setup-zsh-proxy-github-modular.zsh` installs the combined proxy and GitHub route setup for zsh. It configures proxy helpers, Git proxy, and GitHub route helpers from one module.

## Usage

Run each script with `--help` to see its options:

```sh
./chatgpt-theme.sh --help
./setup-ls-style-modular.zsh --help
./setup-zsh-proxy-github-modular.zsh --help
```

## Recommended proxy + GitHub setup

Install the combined module:

```sh
./setup-zsh-proxy-github-modular.zsh
source ~/.zshrc
```

Configure and verify the default proxy. The default proxy is `http://127.0.0.1:15236`.

```sh
proxy_setup
github_route_auto
```

Common status checks:

```sh
proxy_status
github_route_status
```

`proxy_setup` defaults to global Git proxy configuration, so `git` commands launched by IDEs, agents, scripts, and interactive shells can share the same proxy through `~/.gitconfig`. This is different from shell environment variables such as `HTTP_PROXY`, which only affect processes started from that shell session.

`proxy_setup` can run from any directory. `github_route_auto` can also run outside a Git repository to configure the global route/proxy, but repository verification is skipped unless the current directory is inside a Git repo with a remote.

If the local VPN/proxy port changes:

```sh
proxy_switch http://127.0.0.1:7890
```

To keep the new default in future generated modules, rerun the installer with the new proxy:

```sh
./setup-zsh-proxy-github-modular.zsh --proxy http://127.0.0.1:7890
source ~/.zshrc
```

To disable only the current shell proxy:

```sh
proxy_off
```

To also clear Git proxy configuration:

```sh
proxy_off --git
```

## GitHub route commands

`github_route_auto` keeps the user-facing workflow simple: it auto-selects a route, prefers HTTPS via a working proxy when available, and verifies with `git push --dry-run` for the current branch.

When run outside a Git repository, `github_route_auto` reports that route/proxy setup completed and skips the push dry-run. To verify a specific repository, first `cd` into that repository:

```sh
cd /path/to/repo
github_route_auto
```

If the repository has no `origin` remote, the dry-run is also skipped and the command prints the `git remote add origin ...` shape to use.

Manual route switching is still available:

```sh
github_route_use https-proxy
github_route_use https
github_route_use ssh-443
github_route_use ssh-22
```

For a current-repository-only test:

```sh
github_route_use auto --local
github_route_auto --local --test-only
```

To clear global GitHub route settings managed by the combined module:

```sh
github_route_reset
```

## Troubleshooting

If `curl https://github.com` returns `200` but `git push origin main` hangs, check whether Git itself is using the proxy:

```sh
git config --show-origin --get-regexp '^(http|https)\.proxy$'
proxy_status
github_route_status
```

A system VPN running on a local port does not automatically mean Git is using it. For Git commands launched by tools outside the current shell, prefer global Git proxy configuration via `proxy_setup` or `github_route_auto`.
