#!/bin/zsh
# setup-zsh-proxy-github-modular.zsh
#
# Combined modular setup for proxy and GitHub connection helpers in zsh.

set -euo pipefail

ZSHRC="${PROXY_GITHUB_ZSHRC:-${HOME}/.zshrc}"
MODULE_FILE="${PROXY_GITHUB_MODULE_FILE:-${HOME}/bin/zsh/proxy-github.zsh}"

DEFAULT_PROXY_SERVER="http://127.0.0.1:15236"
DEFAULT_PROXY_TEST_URL="https://api.github.com"
DEFAULT_TIMEOUT=10
DEFAULT_NO_PROXY="localhost,127.0.0.1,::1"
DRY_RUN=0
NO_LAUNCHCTL=0

BEGIN_MARKER="# >>> managed-zsh-module-proxy-github >>>"
END_MARKER="# <<< managed-zsh-module-proxy-github <<<"

log() {
  print -P "%F{cyan}[info]%f $*"
}

warn() {
  print -P "%F{yellow}[warn]%f $*" >&2
}

fail() {
  print -P "%F{red}[error]%f $*" >&2
  exit 1
}

usage() {
  cat <<EOF
Usage:
  $0 [options]

Options:
  --proxy URL          Default proxy URL. Default: $DEFAULT_PROXY_SERVER
                       Common ports: 7890 (Clash), 7897, 1080, 1087, 10809
  --test-url URL       URL used to test proxy/GitHub reachability. Default: $DEFAULT_PROXY_TEST_URL
  --timeout SEC        curl/ssh timeout in seconds. Default: $DEFAULT_TIMEOUT
  --no-proxy LIST      Comma-separated no_proxy list. Default: $DEFAULT_NO_PROXY
  --zshrc FILE         zsh startup file to update. Default: $ZSHRC
  --module-file FILE   Module file to write. Default: $MODULE_FILE
  --dry-run            Show planned actions without modifying files.
  --no-launchctl       Skip macOS GUI-level proxy env vars (launchctl).
                       By default, launchctl is used on macOS so that IDEs
                       (VSCode, Codex) inherit the proxy automatically.
  -h, --help           Show this help.

Main commands installed:
  proxy_setup                 Auto-detect proxy and configure Git globally
  proxy_status                Show proxy server, shell proxy, Git proxy, and GitHub reachability
  proxy_on                   Enable shell proxy and Git proxy
  proxy_off [--git]           Disable shell proxy; --git also clears Git proxy
  proxy_switch URL            Switch to a new proxy URL after testing it
  proxy_test [URL]            Test proxy reachability
  github_route_auto           Auto-select and verify a GitHub route
  github_route_status         Show GitHub remote, route, Git proxy, and SSH config
  github_route_use METHOD     Use auto, https-proxy, https, ssh-443, or ssh-22
  github_route_reset          Clear GitHub route-related global settings
EOF
}

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --proxy)
      [[ "$#" -ge 2 ]] || fail "--proxy requires a URL."
      DEFAULT_PROXY_SERVER="$2"
      shift 2
      ;;
    --proxy=*)
      DEFAULT_PROXY_SERVER="${1#--proxy=}"
      shift
      ;;
    --test-url)
      [[ "$#" -ge 2 ]] || fail "--test-url requires a URL."
      DEFAULT_PROXY_TEST_URL="$2"
      shift 2
      ;;
    --test-url=*)
      DEFAULT_PROXY_TEST_URL="${1#--test-url=}"
      shift
      ;;
    --timeout)
      [[ "$#" -ge 2 ]] || fail "--timeout requires seconds."
      DEFAULT_TIMEOUT="$2"
      shift 2
      ;;
    --timeout=*)
      DEFAULT_TIMEOUT="${1#--timeout=}"
      shift
      ;;
    --no-proxy)
      [[ "$#" -ge 2 ]] || fail "--no-proxy requires a list."
      DEFAULT_NO_PROXY="$2"
      shift 2
      ;;
    --no-proxy=*)
      DEFAULT_NO_PROXY="${1#--no-proxy=}"
      shift
      ;;
    --zshrc)
      [[ "$#" -ge 2 ]] || fail "--zshrc requires a file."
      ZSHRC="$2"
      shift 2
      ;;
    --zshrc=*)
      ZSHRC="${1#--zshrc=}"
      shift
      ;;
    --module-file)
      [[ "$#" -ge 2 ]] || fail "--module-file requires a file."
      MODULE_FILE="$2"
      shift 2
      ;;
    --module-file=*)
      MODULE_FILE="${1#--module-file=}"
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --no-launchctl)
      NO_LAUNCHCTL=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      fail "Unknown argument: $1"
      ;;
  esac
done

if [[ "$DEFAULT_PROXY_SERVER" != http://* && "$DEFAULT_PROXY_SERVER" != https://* && "$DEFAULT_PROXY_SERVER" != socks5://* && "$DEFAULT_PROXY_SERVER" != socks5h://* ]]; then
  fail "Proxy URL should start with http://, https://, socks5://, or socks5h://. Got: $DEFAULT_PROXY_SERVER"
fi

if [[ "$DEFAULT_PROXY_TEST_URL" != http://* && "$DEFAULT_PROXY_TEST_URL" != https://* ]]; then
  fail "Test URL should start with http:// or https://. Got: $DEFAULT_PROXY_TEST_URL"
fi

if ! [[ "$DEFAULT_TIMEOUT" =~ '^[1-9][0-9]*$' ]]; then
  fail "Timeout must be a positive integer. Got: $DEFAULT_TIMEOUT"
fi

ZSHRC="${ZSHRC:A}"
MODULE_FILE="${MODULE_FILE:A}"
MODULE_DIR="${MODULE_FILE:h}"

quote_zsh() {
  local value="$1"
  value="${value//'/'\''}"
  print -r -- "'${value}'"
}

SOURCE_BLOCK=$(cat <<EOF
$BEGIN_MARKER
[[ -f $(quote_zsh "$MODULE_FILE") ]] && source $(quote_zsh "$MODULE_FILE")
$END_MARKER
EOF
)

generate_module_content() {
  local quoted_proxy quoted_test_url quoted_timeout quoted_no_proxy
  quoted_proxy="${(qqq)DEFAULT_PROXY_SERVER}"
  quoted_test_url="${(qqq)DEFAULT_PROXY_TEST_URL}"
  quoted_timeout="${(qqq)DEFAULT_TIMEOUT}"
  quoted_no_proxy="${(qqq)DEFAULT_NO_PROXY}"

  cat <<MODULEEOF
# proxy-github.zsh
#
# Proxy and GitHub route helper functions for zsh.
# Managed by setup-zsh-proxy-github-modular.zsh.

typeset -g DEFAULT_PROXY_SERVER=$quoted_proxy
typeset -g DEFAULT_PROXY_TEST_URL=$quoted_test_url
typeset -g DEFAULT_PROXY_TIMEOUT=$quoted_timeout
typeset -g DEFAULT_NO_PROXY=$quoted_no_proxy
typeset -g GITHUB_PROXY_REMOTE_NAME='origin'

__pg_info() { print -P "%F{cyan}[info]%f \$*"; }
__pg_ok()   { print -P "%F{green}[ok]%f   \$*"; }
__pg_warn() { print -P "%F{yellow}[warn]%f \$*"; }
__pg_err()  { print -P "%F{red}[error]%f \$*" >&2; }

__pg_scope_flag() {
  local scope="\${1:-global}"
  [[ "\$scope" == "local" ]] && return 0
  echo "--global"
}

__pg_git_get() {
  local scope="\$1" key="\$2"
  if [[ "\$scope" == "local" ]]; then
    git config --get "\$key" 2>/dev/null || true
  else
    git config --global --get "\$key" 2>/dev/null || true
  fi
}

__pg_git_set() {
  local scope="\$1" key="\$2" value="\$3"
  if [[ "\$scope" == "local" ]]; then
    git config "\$key" "\$value"
  else
    git config --global "\$key" "\$value"
  fi
}

__pg_git_unset_all() {
  local scope="\$1" key="\$2"
  if [[ "\$scope" == "local" ]]; then
    git config --unset-all "\$key" 2>/dev/null || true
  else
    git config --global --unset-all "\$key" 2>/dev/null || true
  fi
}

__pg_git_remote_url() {
  git remote get-url "\$GITHUB_PROXY_REMOTE_NAME" 2>/dev/null || true
}

__pg_inside_git_repo() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1
}

__pg_repo_root() {
  git rev-parse --show-toplevel 2>/dev/null || true
}

__pg_set_remote_url() {
  local url="\$1"
  if git remote get-url "\$GITHUB_PROXY_REMOTE_NAME" >/dev/null 2>&1; then
    git remote set-url "\$GITHUB_PROXY_REMOTE_NAME" "\$url"
  else
    __pg_warn "Remote '\$GITHUB_PROXY_REMOTE_NAME' does not exist. Add it with:"
    echo "  git remote add \$GITHUB_PROXY_REMOTE_NAME \$url"
    return 1
  fi
}

__pg_to_https_url() {
  local url="\$1"
  case "\$url" in
    git@github.com:*) echo "https://github.com/\${url#git@github.com:}" ;;
    ssh://git@github.com/*) echo "https://github.com/\${url#ssh://git@github.com/}" ;;
    ssh://git@ssh.github.com:443/*) echo "https://github.com/\${url#ssh://git@ssh.github.com:443/}" ;;
    *) echo "\$url" ;;
  esac
}

__pg_to_ssh_url() {
  local url="\$1"
  case "\$url" in
    https://github.com/*) echo "git@github.com:\${url#https://github.com/}" ;;
    ssh://git@github.com/*) echo "git@github.com:\${url#ssh://git@github.com/}" ;;
    ssh://git@ssh.github.com:443/*) echo "git@github.com:\${url#ssh://git@ssh.github.com:443/}" ;;
    *) echo "\$url" ;;
  esac
}

__pg_unique_proxy_candidates() {
  local -a raw unique
  local local_http global_http local_https global_https item seen
  local_http="\$(git config --local --get http.proxy 2>/dev/null || true)"
  local_https="\$(git config --local --get https.proxy 2>/dev/null || true)"
  global_http="\$(git config --global --get http.proxy 2>/dev/null || true)"
  global_https="\$(git config --global --get https.proxy 2>/dev/null || true)"

  raw=(
    "\${1:-}"
    "\$local_https"
    "\$local_http"
    "\$global_https"
    "\$global_http"
    "\${HTTPS_PROXY:-}"
    "\${https_proxy:-}"
    "\${HTTP_PROXY:-}"
    "\${http_proxy:-}"
    "\${ALL_PROXY:-}"
    "\${all_proxy:-}"
    "\$DEFAULT_PROXY_SERVER"
    "http://127.0.0.1:15236"
    "http://127.0.0.1:7890"
    "http://127.0.0.1:7897"
    "http://127.0.0.1:1080"
    "http://127.0.0.1:1087"
    "http://127.0.0.1:10809"
    "socks5://127.0.0.1:7890"
    "socks5://127.0.0.1:1080"
    "socks5h://127.0.0.1:1080"
  )

  unique=()
  for item in "\${raw[@]}"; do
    [[ -n "\$item" ]] || continue
    seen=0
    local existing
    for existing in "\${unique[@]}"; do
      [[ "\$existing" == "\$item" ]] && seen=1 && break
    done
    [[ "\$seen" -eq 0 ]] && unique+=("\$item")
  done

  print -rl -- "\${unique[@]}"
}

__pg_test_url_direct() {
  local url="\${1:-\$DEFAULT_PROXY_TEST_URL}" timeout="\${2:-\$DEFAULT_PROXY_TIMEOUT}"
  local http_code
  http_code=\$(curl -s -o /dev/null -w "%{http_code}" --max-time "\$timeout" "\$url" 2>/dev/null || echo "000")
  [[ "\$http_code" == "200" || "\$http_code" == "301" || "\$http_code" == "302" ]]
}

__pg_test_url_proxy() {
  local proxy="\$1" url="\${2:-\$DEFAULT_PROXY_TEST_URL}" timeout="\${3:-\$DEFAULT_PROXY_TIMEOUT}"
  local http_code
  [[ -n "\$proxy" ]] || return 1
  http_code=\$(curl -s -o /dev/null -w "%{http_code}" --max-time "\$timeout" -x "\$proxy" "\$url" 2>/dev/null || echo "000")
  [[ "\$http_code" == "200" || "\$http_code" == "301" || "\$http_code" == "302" ]]
}

__pg_first_working_proxy() {
  local preferred="\${1:-}" candidate
  while IFS= read -r candidate; do
    [[ -n "\$candidate" ]] || continue
    if __pg_test_url_proxy "\$candidate"; then
      echo "\$candidate"
      return 0
    fi
  done < <(__pg_unique_proxy_candidates "\$preferred")
  return 1
}

__pg_export_proxy_env() {
  local proxy="\$1"
  export HTTP_PROXY="\$proxy"
  export HTTPS_PROXY="\$proxy"
  export ALL_PROXY="\$proxy"
  export http_proxy="\$proxy"
  export https_proxy="\$proxy"
  export all_proxy="\$proxy"
  if [[ -n "\${DEFAULT_NO_PROXY:-}" ]]; then
    export NO_PROXY="\$DEFAULT_NO_PROXY"
    export no_proxy="\$DEFAULT_NO_PROXY"
  fi
}

__pg_unset_proxy_env() {
  unset HTTP_PROXY HTTPS_PROXY ALL_PROXY
  unset http_proxy https_proxy all_proxy
  unset NO_PROXY no_proxy
}

__pg_set_git_proxy() {
  local scope="\$1" proxy="\$2"
  __pg_git_set "\$scope" http.proxy "\$proxy"
  __pg_git_set "\$scope" https.proxy "\$proxy"
}

__pg_clear_git_proxy() {
  local scope="\$1"
  __pg_git_unset_all "\$scope" http.proxy
  __pg_git_unset_all "\$scope" https.proxy
}

__pg_ensure_ssh_config_host() {
  local host_entry="\$1" hostname="\$2" port="\$3"
  local ssh_config="\${HOME}/.ssh/config"

  mkdir -p "\$(dirname "\$ssh_config")"
  touch "\$ssh_config"
  chmod 600 "\$ssh_config"

  if grep -q "^Host \${host_entry}\$" "\$ssh_config" 2>/dev/null; then
    awk -v h="\$host_entry" '
      \$0 ~ "^Host " h "\$" { skip=1; next }
      skip && /^Host / { skip=0 }
      !skip { print }
    ' "\$ssh_config" > "\${ssh_config}.tmp"
    mv "\${ssh_config}.tmp" "\$ssh_config"
  fi

  {
    echo ""
    echo "Host \${host_entry}"
    echo "  HostName \${hostname}"
    echo "  User git"
    echo "  Port \${port}"
  } >> "\$ssh_config"
  chmod 600 "\$ssh_config"
  __pg_ok "Configured ~/.ssh/config Host \${host_entry} -> \${hostname}:\${port}"
}

__pg_test_tcp() {
  local host="\$1" port="\$2" timeout="\${3:-\$DEFAULT_PROXY_TIMEOUT}"
  if command -v nc >/dev/null 2>&1; then
    nc -z -G "\$timeout" "\$host" "\$port" >/dev/null 2>&1
  else
    ssh -o BatchMode=yes -o ConnectTimeout="\$timeout" -p "\$port" -T "git@\$host" >/dev/null 2>&1
  fi
}

__pg_current_branch() {
  git symbolic-ref --short HEAD 2>/dev/null || echo "main"
}

__pg_push_dry_run() {
  local remote="\${1:-\$GITHUB_PROXY_REMOTE_NAME}" branch="\${2:-\$(__pg_current_branch)}"
  git push --dry-run "\$remote" "\$branch"
}

proxy_setup() {
  local scope="global" preferred="" proxy
  while [[ "\$#" -gt 0 ]]; do
    case "\$1" in
      --local) scope="local" ;;
      --global) scope="global" ;;
      *) preferred="\$1" ;;
    esac
    shift
  done

  proxy="\$(__pg_first_working_proxy "\$preferred")" || {
    __pg_err "No working proxy found. Checked configured values, \$DEFAULT_PROXY_SERVER, and common local ports."
    return 1
  }

  __pg_export_proxy_env "\$proxy"
  __pg_set_git_proxy "\$scope" "\$proxy"
  __pg_ok "Proxy ready: \$proxy"
  __pg_ok "Shell proxy enabled for current session"
  __pg_ok "Git \$scope proxy configured"
}

proxy_on() {
  local scope="global" preferred="" proxy
  while [[ "\$#" -gt 0 ]]; do
    case "\$1" in
      --local) scope="local" ;;
      --global) scope="global" ;;
      *) preferred="\$1" ;;
    esac
    shift
  done

  proxy="\$(__pg_first_working_proxy "\$preferred")" || {
    __pg_err "No working proxy found."
    return 1
  }
  __pg_export_proxy_env "\$proxy"
  __pg_set_git_proxy "\$scope" "\$proxy"
  __pg_ok "Proxy enabled: \$proxy"
  __pg_ok "Git \$scope proxy configured"
}

proxy_off() {
  local clear_git=0 scope="global"
  while [[ "\$#" -gt 0 ]]; do
    case "\$1" in
      --git) clear_git=1 ;;
      --local) scope="local" ;;
      --global) scope="global" ;;
      *) __pg_err "Unknown argument: \$1"; return 2 ;;
    esac
    shift
  done

  __pg_unset_proxy_env
  __pg_ok "Shell proxy disabled for current session"
  if [[ "\$clear_git" -eq 1 ]]; then
    __pg_clear_git_proxy "\$scope"
    __pg_ok "Git \$scope proxy cleared"
  else
    __pg_info "Git proxy was left unchanged. Use: proxy_off --git"
  fi
}

proxy_switch() {
  local proxy="\${1:-}" scope="global"
  [[ -n "\$proxy" ]] || { __pg_err "Usage: proxy_switch URL [--local|--global]"; return 2; }
  shift
  while [[ "\$#" -gt 0 ]]; do
    case "\$1" in
      --local) scope="local" ;;
      --global) scope="global" ;;
      *) __pg_err "Unknown argument: \$1"; return 2 ;;
    esac
    shift
  done

  __pg_test_url_proxy "\$proxy" || {
    __pg_err "Proxy test failed: \$proxy"
    return 1
  }
  DEFAULT_PROXY_SERVER="\$proxy"
  __pg_export_proxy_env "\$proxy"
  __pg_set_git_proxy "\$scope" "\$proxy"
  __pg_ok "Switched proxy to \$proxy"
  __pg_info "To make this the generated default, rerun the installer with --proxy \$proxy"
}

proxy_test() {
  local proxy="\${1:-}" candidate
  if [[ -n "\$proxy" ]]; then
    if __pg_test_url_proxy "\$proxy"; then
      __pg_ok "Proxy works: \$proxy"
      return 0
    fi
    __pg_err "Proxy failed: \$proxy"
    return 1
  fi

  while IFS= read -r candidate; do
    [[ -n "\$candidate" ]] || continue
    if __pg_test_url_proxy "\$candidate"; then
      __pg_ok "Proxy works: \$candidate"
      return 0
    fi
  done < <(__pg_unique_proxy_candidates)

  __pg_err "No working proxy found"
  return 1
}

proxy_status() {
  local local_http global_http env_proxy working_proxy
  local_http="\$(git config --local --get http.proxy 2>/dev/null || true)"
  global_http="\$(git config --global --get http.proxy 2>/dev/null || true)"
  env_proxy="\${HTTPS_PROXY:-\${https_proxy:-\${HTTP_PROXY:-\${http_proxy:-}}}}"

  __pg_info "Proxy server default: \$DEFAULT_PROXY_SERVER"
  if [[ -n "\$env_proxy" ]]; then
    __pg_info "Shell proxy: \$env_proxy"
  else
    __pg_warn "Shell proxy: off"
  fi
  [[ -n "\$local_http" ]] && __pg_info "Git local proxy: \$local_http"
  [[ -n "\$global_http" ]] && __pg_info "Git global proxy: \$global_http"
  [[ -z "\$local_http\$global_http" ]] && __pg_warn "Git proxy: not configured"

  if working_proxy="\$(__pg_first_working_proxy)"; then
    __pg_ok "GitHub via proxy: reachable (\$working_proxy)"
  else
    __pg_warn "GitHub via proxy: no working proxy found"
  fi

  if __pg_test_url_direct; then
    __pg_ok "GitHub direct HTTPS: reachable"
  else
    __pg_warn "GitHub direct HTTPS: blocked or timed out"
  fi
}

github_route_use() {
  local method="\${1:-auto}" scope="global" preferred="" proxy current_url new_url
  [[ "\$#" -gt 0 ]] && shift
  while [[ "\$#" -gt 0 ]]; do
    case "\$1" in
      --local) scope="local" ;;
      --global) scope="global" ;;
      --proxy)
        [[ "\$#" -ge 2 ]] || { __pg_err "--proxy requires URL"; return 2; }
        preferred="\$2"
        shift
        ;;
      --proxy=*) preferred="\${1#--proxy=}" ;;
      *) preferred="\$1" ;;
    esac
    shift
  done

  if [[ "\$method" == "auto" ]]; then
    if proxy="\$(__pg_first_working_proxy "\$preferred")"; then
      method="https-proxy"
      preferred="\$proxy"
    elif __pg_test_url_direct; then
      method="https"
    elif __pg_test_tcp ssh.github.com 443; then
      method="ssh-443"
    elif __pg_test_tcp github.com 22; then
      method="ssh-22"
    else
      __pg_err "No working GitHub route found."
      return 1
    fi
    __pg_info "Auto-selected GitHub route: \$method"
  fi

  if __pg_inside_git_repo; then
    current_url="\$(__pg_git_remote_url)"
  else
    current_url=""
  fi

  case "\$method" in
    https-proxy)
      proxy="\$(__pg_first_working_proxy "\$preferred")" || {
        __pg_err "https-proxy requested but no working proxy was found."
        return 1
      }
      if [[ -n "\$current_url" ]]; then
        new_url="\$(__pg_to_https_url "\$current_url")"
        __pg_set_remote_url "\$new_url" || return 1
        __pg_ok "GitHub remote uses HTTPS: \$new_url"
      elif ! __pg_inside_git_repo; then
        __pg_warn "Not inside a git repository. Remote URL update skipped."
      else
        __pg_warn "No remote '\$GITHUB_PROXY_REMOTE_NAME' configured in this repo."
      fi
      __pg_set_git_proxy "\$scope" "\$proxy"
      if [[ "\$scope" == "global" ]]; then
        git config --global --unset-all url."git@github.com:".insteadOf 2>/dev/null || true
        git config --global url."https://github.com/".insteadOf "git@github.com:"
      fi
      __pg_ok "Git \$scope proxy configured: \$proxy"
      ;;
    https)
      if [[ -n "\$current_url" ]]; then
        new_url="\$(__pg_to_https_url "\$current_url")"
        __pg_set_remote_url "\$new_url" || return 1
        __pg_ok "GitHub remote uses HTTPS: \$new_url"
      elif ! __pg_inside_git_repo; then
        __pg_warn "Not inside a git repository. Remote URL update skipped."
      else
        __pg_warn "No remote '\$GITHUB_PROXY_REMOTE_NAME' configured in this repo."
      fi
      __pg_clear_git_proxy "\$scope"
      if [[ "\$scope" == "global" ]]; then
        git config --global --unset-all url."git@github.com:".insteadOf 2>/dev/null || true
        git config --global url."https://github.com/".insteadOf "git@github.com:"
      fi
      __pg_ok "Git \$scope proxy cleared for direct HTTPS"
      ;;
    ssh-443)
      __pg_ensure_ssh_config_host "github.com" "ssh.github.com" "443"
      if [[ -n "\$current_url" ]]; then
        new_url="\$(__pg_to_ssh_url "\$current_url")"
        __pg_set_remote_url "\$new_url" || return 1
        __pg_ok "GitHub remote uses SSH over 443: \$new_url"
      elif ! __pg_inside_git_repo; then
        __pg_warn "Not inside a git repository. Remote URL update skipped."
      else
        __pg_warn "No remote '\$GITHUB_PROXY_REMOTE_NAME' configured in this repo."
      fi
      if [[ "\$scope" == "global" ]]; then
        git config --global --unset-all url."https://github.com/".insteadOf 2>/dev/null || true
        git config --global url."git@github.com:".insteadOf "https://github.com/"
      fi
      ;;
    ssh-22)
      if [[ -n "\$current_url" ]]; then
        new_url="\$(__pg_to_ssh_url "\$current_url")"
        __pg_set_remote_url "\$new_url" || return 1
        __pg_ok "GitHub remote uses SSH: \$new_url"
      elif ! __pg_inside_git_repo; then
        __pg_warn "Not inside a git repository. Remote URL update skipped."
      else
        __pg_warn "No remote '\$GITHUB_PROXY_REMOTE_NAME' configured in this repo."
      fi
      if [[ "\$scope" == "global" ]]; then
        git config --global --unset-all url."https://github.com/".insteadOf 2>/dev/null || true
        git config --global url."git@github.com:".insteadOf "https://github.com/"
      fi
      ;;
    *)
      __pg_err "Unknown GitHub route: \$method"
      echo "Supported: auto, https-proxy, https, ssh-443, ssh-22"
      return 2
      ;;
  esac
}

github_route_auto() {
  local scope="global" test_only=0 preferred="" remote branch repo_root current_url
  while [[ "\$#" -gt 0 ]]; do
    case "\$1" in
      --local) scope="local" ;;
      --global) scope="global" ;;
      --test-only) test_only=1 ;;
      --proxy)
        [[ "\$#" -ge 2 ]] || { __pg_err "--proxy requires URL"; return 2; }
        preferred="\$2"
        shift
        ;;
      --proxy=*) preferred="\${1#--proxy=}" ;;
      *) preferred="\$1" ;;
    esac
    shift
  done

  if [[ "\$test_only" -eq 0 ]]; then
    github_route_use auto "--\$scope" \${preferred:+--proxy "\$preferred"} || return 1
  fi

  if ! __pg_inside_git_repo; then
    __pg_warn "Not inside a git repository."
    __pg_ok "GitHub route/proxy setup completed; push dry-run skipped."
    __pg_info "To test a repository, cd into it and run github_route_auto again."
    return 0
  fi

  remote="\$GITHUB_PROXY_REMOTE_NAME"
  repo_root="\$(__pg_repo_root)"
  current_url="\$(__pg_git_remote_url)"
  __pg_info "Git repo: \${repo_root:-unknown}"

  if [[ -z "\$current_url" ]]; then
    __pg_warn "No remote '\$remote' configured in this repo."
    __pg_ok "GitHub route/proxy setup completed; push dry-run skipped."
    __pg_info "Add a remote first, for example:"
    __pg_info "  git remote add \$remote https://github.com/USER/REPO.git"
    return 0
  fi

  branch="\$(__pg_current_branch)"
  __pg_info "Testing: git push --dry-run \$remote \$branch"
  if __pg_push_dry_run "\$remote" "\$branch"; then
    __pg_ok "GitHub push dry-run passed"
  else
    __pg_err "GitHub push dry-run failed"
    return 1
  fi
}

github_route_status() {
  local url local_http global_http rewrite
  url="\$(__pg_git_remote_url)"
  if [[ -n "\$url" ]]; then
    __pg_info "GitHub remote (\$GITHUB_PROXY_REMOTE_NAME): \$url"
  else
    __pg_warn "No remote '\$GITHUB_PROXY_REMOTE_NAME' configured."
  fi

  local_http="\$(git config --local --get http.proxy 2>/dev/null || true)"
  global_http="\$(git config --global --get http.proxy 2>/dev/null || true)"
  [[ -n "\$local_http" ]] && __pg_info "Git local proxy: \$local_http"
  [[ -n "\$global_http" ]] && __pg_info "Git global proxy: \$global_http"
  [[ -z "\$local_http\$global_http" ]] && __pg_warn "Git proxy: not configured"

  rewrite="\$(git config --global --get-regexp '^url\\..*\\.insteadOf$' 2>/dev/null || true)"
  if [[ -n "\$rewrite" ]]; then
    __pg_info "Global GitHub URL rewrites:"
    echo "\$rewrite" | sed 's/^/  /'
  fi

  if [[ -f "\${HOME}/.ssh/config" ]] && grep -q "^Host github.com\$" "\${HOME}/.ssh/config"; then
    __pg_info "~/.ssh/config Host github.com:"
    grep -A5 "^Host github.com\$" "\${HOME}/.ssh/config" | sed 's/^/  /'
  fi

  proxy_status
}

github_route_reset() {
  local scope="global"
  while [[ "\$#" -gt 0 ]]; do
    case "\$1" in
      --local) scope="local" ;;
      --global) scope="global" ;;
      *) __pg_err "Unknown argument: \$1"; return 2 ;;
    esac
    shift
  done

  __pg_clear_git_proxy "\$scope"
  if [[ "\$scope" == "global" ]]; then
    git config --global --unset-all url."https://github.com/".insteadOf 2>/dev/null || true
    git config --global --unset-all url."git@github.com:".insteadOf 2>/dev/null || true
  fi
  __pg_ok "Cleared GitHub route settings for \$scope scope"
}


# Auto-export default proxy env vars when this module is sourced.
# Ensures gh, curl, and IDE agents (VSCode, Codex) can reach GitHub
# without manually running proxy_setup in every shell session.
# Opt out per session: proxy_off
# Opt out permanently: export PROXY_GITHUB_NO_AUTO_ENV=1 before sourcing this file.
__pg_auto_export_env() {
  if [[ -n "\${PROXY_GITHUB_NO_AUTO_ENV:-}" ]]; then
    return 0
  fi
  if [[ -z "\${HTTPS_PROXY:-}" && -z "\${https_proxy:-}" ]]; then
    export HTTP_PROXY=$quoted_proxy
    export HTTPS_PROXY=$quoted_proxy
    export ALL_PROXY=$quoted_proxy
    export http_proxy=$quoted_proxy
    export https_proxy=$quoted_proxy
    export all_proxy=$quoted_proxy
    if [[ -n "\${DEFAULT_NO_PROXY:-}" ]]; then
      export NO_PROXY=$quoted_no_proxy
      export no_proxy=$quoted_no_proxy
    fi
  fi
}
__pg_auto_export_env

MODULEEOF
}

MODULE_CONTENT="$(generate_module_content)"

backup_file_if_exists() {
  local file="$1" backup
  if [[ -f "$file" && "$DRY_RUN" -eq 0 ]]; then
    backup="$(mktemp "${file}.bak.XXXXXXXXXX")"
    cp -p "$file" "$backup"
    log "Backed up $file to $backup"
  fi
}

write_file_atomically() {
  local target="$1" content="$2" dir tmp
  dir="${target:h}"
  mkdir -p "$dir"
  tmp="$(mktemp "${dir}/.${target:t}.tmp.XXXXXXXXXX")"
  print -r -- "$content" > "$tmp"
  chmod 644 "$tmp"
  mv "$tmp" "$target"
}

validate_module_content() {
  local tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/proxy-github-module.XXXXXXXXXX")"
  print -r -- "$MODULE_CONTENT" > "$tmp"
  if ! zsh -n "$tmp"; then
    rm -f "$tmp"
    fail "Generated module content failed zsh syntax validation."
  fi
  rm -f "$tmp"
}

write_module() {
  log "Writing module file: $MODULE_FILE"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] mkdir -p $MODULE_DIR"
    echo "[dry-run] write $MODULE_FILE"
    return 0
  fi
  backup_file_if_exists "$MODULE_FILE"
  write_file_atomically "$MODULE_FILE" "$MODULE_CONTENT"
}

ensure_source_block() {
  local zshrc_dir tmp
  zshrc_dir="${ZSHRC:h}"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ -f "$ZSHRC" ]] && grep -qF "$BEGIN_MARKER" "$ZSHRC" && grep -qF "$END_MARKER" "$ZSHRC"; then
      echo "[dry-run] would replace block between markers in $ZSHRC"
    else
      echo "[dry-run] would append managed source block to $ZSHRC"
    fi
    return 0
  fi

  mkdir -p "$zshrc_dir"
  [[ -f "$ZSHRC" ]] || touch "$ZSHRC"
  tmp="$(mktemp "${zshrc_dir}/.${ZSHRC:t}.tmp.XXXXXXXXXX")"

  if grep -qF "$BEGIN_MARKER" "$ZSHRC" && grep -qF "$END_MARKER" "$ZSHRC"; then
    log "Updating existing proxy-github source block in $ZSHRC"
    {
      local in_block=0 line
      while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == "$BEGIN_MARKER" ]]; then
          print -r -- "$SOURCE_BLOCK"
          in_block=1
          continue
        fi
        if [[ "$line" == "$END_MARKER" ]]; then
          in_block=0
          continue
        fi
        [[ "$in_block" -eq 0 ]] && print -r -- "$line"
      done < "$ZSHRC"
    } > "$tmp"
  elif grep -qF "$BEGIN_MARKER" "$ZSHRC" || grep -qF "$END_MARKER" "$ZSHRC"; then
    rm -f "$tmp"
    fail "$ZSHRC contains only one proxy-github managed marker. Fix the broken block manually."
  else
    log "Appending compact proxy-github source block to $ZSHRC"
    {
      cat "$ZSHRC"
      echo ""
      print -r -- "$SOURCE_BLOCK"
    } > "$tmp"
  fi

  zsh -n "$tmp" || {
    rm -f "$tmp"
    fail "Updated $ZSHRC content failed zsh syntax validation."
  }
  backup_file_if_exists "$ZSHRC"
  mv "$tmp" "$ZSHRC"
}

verify_functions() {
  local out err
  out="$(mktemp "${TMPDIR:-/tmp}/proxy-github-verify-out.XXXXXXXXXX")"
  err="$(mktemp "${TMPDIR:-/tmp}/proxy-github-verify-err.XXXXXXXXXX")"
  if zsh -f -c "source $(quote_zsh "$MODULE_FILE"); whence -w proxy_setup proxy_status proxy_on proxy_off proxy_switch proxy_test github_route_auto github_route_status github_route_use github_route_reset" >"$out" 2>"$err"; then
    if grep -q "proxy_setup: function" "$out" && \
       grep -q "proxy_status: function" "$out" && \
       grep -q "proxy_test: function" "$out" && \
       grep -q "github_route_auto: function" "$out" && \
       grep -q "github_route_use: function" "$out"; then
      log "Function verification passed."
    else
      cat "$out" >&2 || true
      rm -f "$out" "$err"
      fail "Function verification did not find expected functions."
    fi
  else
    cat "$err" >&2 || true
    rm -f "$out" "$err"
    fail "Failed to load proxy-github functions from module."
  fi
  rm -f "$out" "$err"
}

log "Validating generated module syntax..."
validate_module_content
write_module
ensure_source_block

if [[ "$DRY_RUN" -eq 0 ]]; then
  log "Validating written module syntax..."
  zsh -n "$MODULE_FILE" || fail "zsh syntax validation failed for $MODULE_FILE."
  log "Validating zsh startup file syntax..."
  zsh -n "$ZSHRC" || fail "zsh syntax validation failed for $ZSHRC."
  verify_functions
fi

# --- macOS launchctl setup ---
if [[ "$NO_LAUNCHCTL" -eq 0 && "$DRY_RUN" -eq 0 && "$(uname -s)" == "Darwin" ]]; then
  log "Setting macOS GUI-level proxy env vars via launchctl..."
  launchctl setenv HTTP_PROXY "$DEFAULT_PROXY_SERVER"
  launchctl setenv HTTPS_PROXY "$DEFAULT_PROXY_SERVER"
  launchctl setenv ALL_PROXY "$DEFAULT_PROXY_SERVER"
  launchctl setenv http_proxy "$DEFAULT_PROXY_SERVER"
  launchctl setenv https_proxy "$DEFAULT_PROXY_SERVER"
  launchctl setenv all_proxy "$DEFAULT_PROXY_SERVER"
  launchctl setenv NO_PROXY "$DEFAULT_NO_PROXY"
  launchctl setenv no_proxy "$DEFAULT_NO_PROXY"
  log "launchctl proxy env vars set. Restart GUI apps (VSCode, Codex) for them to take effect."
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  RESULT="Dry run complete. No files were changed."
else
  RESULT="Installed modular proxy-github setup."
fi

cat <<EOF

$RESULT

Module:
  $MODULE_FILE

Startup file:
  $ZSHRC

Managed source block:
  $SOURCE_BLOCK

Main commands:
  proxy_setup
  proxy_status
  proxy_on / proxy_off
  proxy_switch URL
  proxy_test
  github_route_auto
  github_route_status
  github_route_use [auto|https-proxy|https|ssh-443|ssh-22]
  github_route_reset

Proxy:
  Default: $DEFAULT_PROXY_SERVER
  Change now:       proxy_switch http://127.0.0.1:<你的端口>
  Change permanent:  $0 --proxy http://127.0.0.1:<你的端口>

Auto-env:
  Proxy env vars (HTTPS_PROXY, HTTP_PROXY, …) are auto-exported on
  every shell startup. gh, curl, and IDE agents get them automatically.
  macOS launchctl: $(if [[ "$(uname -s)" == "Darwin" && "$NO_LAUNCHCTL" -eq 0 ]]; then echo "set (restart GUI apps to apply)"; else echo "skipped"; fi)
  Opt out per session: proxy_off
  Opt out permanently: export PROXY_GITHUB_NO_AUTO_ENV=1 in ~/.zshrc

Apply now:
  source $(quote_zsh "$ZSHRC")

EOF

log "Done."
