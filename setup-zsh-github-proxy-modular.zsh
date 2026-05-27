#!/bin/zsh
# setup-zsh-github-proxy-modular.zsh
#
# Modular setup for GitHub remote URL switching and connectivity detection in zsh.
#
# It writes the actual functions to:
#   ${GITHUB_PROXY_MODULE_DIR:-$HOME/bin/zsh}/github-proxy.zsh
#
# It adds a compact managed source block to:
#   ${GITHUB_PROXY_ZSHRC:-$HOME/.zshrc}
#
# Usage:
#   chmod +x setup-zsh-github-proxy-modular.zsh
#   ./setup-zsh-github-proxy-modular.zsh
#
# Optional:
#   ./setup-zsh-github-proxy-modular.zsh --module-dir "$HOME/.config/zsh"
#   ./setup-zsh-github-proxy-modular.zsh --zshrc "$HOME/.zshrc"
#   ./setup-zsh-github-proxy-modular.zsh --dry-run

set -euo pipefail

DRY_RUN=0

ZSHRC="${GITHUB_PROXY_ZSHRC:-${HOME}/.zshrc}"
MODULE_DIR="${GITHUB_PROXY_MODULE_DIR:-${HOME}/bin/zsh}"
MODULE_NAME="github-proxy.zsh"

BEGIN_MARKER="# >>> managed-zsh-module-github-proxy >>>"
END_MARKER="# <<< managed-zsh-module-github-proxy <<<"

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
  --module-dir DIR   Write the zsh module to DIR/github-proxy.zsh.
  --zshrc FILE       Add/update the managed source block in FILE.
  --dry-run          Show planned actions without modifying files.
  -h, --help         Show this help.

Environment overrides:
  GITHUB_PROXY_MODULE_DIR    Default module directory.
  GITHUB_PROXY_ZSHRC         Default zsh startup file.

After installation, these functions are available in new zsh shells:
  github_proxy_detect              Test connectivity and recommend a method
  github_proxy_apply [method]      Apply method to the current repo (auto if omitted)
  github_proxy_apply_global [m]    Apply method globally via ~/.gitconfig (auto if omitted)
  github_proxy_reset_global        Remove all global GitHub proxy/rewrite settings
  github_proxy_status              Show current remote, proxy, and SSH config
  github_proxy_to_https            Force remote to HTTPS
  github_proxy_to_ssh              Force remote to SSH
  github_proxy_test                Run git fetch --dry-run to verify

Methods for apply / apply_global:
  ssh-22        Standard SSH (port 22)
  ssh-443       SSH over HTTPS port (443)
  https         Direct HTTPS
  https-proxy   HTTPS via the proxy set in HTTP_PROXY / http_proxy
  auto          Auto-detect best method (default)
EOF
}

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --module-dir)
      [[ "$#" -ge 2 ]] || fail "--module-dir requires a directory."
      MODULE_DIR="$2"
      shift 2
      ;;
    --module-dir=*)
      MODULE_DIR="${1#--module-dir=}"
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
    -h|--help)
      usage
      exit 0
      ;;
    *)
      fail "Unknown argument: $1"
      ;;
  esac
done

[[ -n "$MODULE_DIR" ]] || fail "Module directory cannot be empty."
[[ -n "$ZSHRC" ]] || fail "zshrc path cannot be empty."

MODULE_DIR="${MODULE_DIR:A}"
ZSHRC="${ZSHRC:A}"
MODULE_FILE="${MODULE_DIR}/${MODULE_NAME}"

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
  cat <<'MODULEEOF'
# github-proxy.zsh
#
# GitHub remote URL switcher and connectivity detector for zsh.
# This file is intended to be sourced by a zsh startup file.
#
# Managed by setup-zsh-github-proxy-modular.zsh.

typeset -g GITHUB_PROXY_REMOTE_NAME='origin'
typeset -g GITHUB_PROXY_TIMEOUT=10

__github_proxy_log_info()  { print -P "%F{cyan}[info]%f $*"; }
__github_proxy_log_ok()    { print -P "%F{green}[ok]%f   $*"; }
__github_proxy_log_warn()  { print -P "%F{yellow}[warn]%f $*"; }
__github_proxy_log_err()   { print -P "%F{red}[error]%f $*"; }

__github_proxy_git_remote_url() {
  git remote get-url "$GITHUB_PROXY_REMOTE_NAME" 2>/dev/null || true
}

__github_proxy_set_remote_url() {
  local url="$1"
  if git remote get-url "$GITHUB_PROXY_REMOTE_NAME" &>/dev/null; then
    git remote set-url "$GITHUB_PROXY_REMOTE_NAME" "$url"
  else
    __github_proxy_log_warn "Remote '$GITHUB_PROXY_REMOTE_NAME' does not exist. Add it with:"
    echo "  git remote add $GITHUB_PROXY_REMOTE_NAME $url"
    return 1
  fi
}

__github_proxy_to_https_url() {
  local url="$1"
  case "$url" in
    git@github.com:*)
      local repo_path="${url#git@github.com:}"
      echo "https://github.com/$repo_path"
      ;;
    ssh://git@github.com/*)
      local repo_path="${url#ssh://git@github.com/}"
      echo "https://github.com/$repo_path"
      ;;
    *)
      echo "$url"
      ;;
  esac
}

__github_proxy_to_ssh_url() {
  local url="$1"
  case "$url" in
    https://github.com/*)
      local repo_path="${url#https://github.com/}"
      echo "git@github.com:$repo_path"
      ;;
    ssh://git@github.com/*)
      local repo_path="${url#ssh://git@github.com/}"
      echo "git@github.com:$repo_path"
      ;;
    *)
      echo "$url"
      ;;
  esac
}

__github_proxy_test_ssh_port() {
  local host="$1" port="${2:-22}"
  timeout "$GITHUB_PROXY_TIMEOUT" bash -c "cat < /dev/null > /dev/tcp/$host/$port" 2>/dev/null
}

__github_proxy_test_ssh_handshake() {
  local host="$1" port="${2:-22}"
  if ssh -o "ConnectTimeout=$GITHUB_PROXY_TIMEOUT" -o StrictHostKeyChecking=no -p "$port" -T "git@$host" 2>&1 | grep -qi "successfully authenticated\|github.com\|git@"; then
    return 0
  fi
  return 1
}

__github_proxy_test_https() {
  local url="https://api.github.com"
  local http_code
  http_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time "$GITHUB_PROXY_TIMEOUT" "$url" 2>/dev/null || echo "000")
  [[ "$http_code" == "200" || "$http_code" == "301" || "$http_code" == "302" ]]
}

__github_proxy_test_https_with_proxy() {
  local proxy="$1"
  local url="https://api.github.com"
  local http_code
  http_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time "$GITHUB_PROXY_TIMEOUT" -x "$proxy" "$url" 2>/dev/null || echo "000")
  [[ "$http_code" == "200" || "$http_code" == "301" || "$http_code" == "302" ]]
}

__github_proxy_ensure_ssh_config_host() {
  local host_entry="$1"
  local hostname="$2"
  local port="$3"
  local ssh_config="${HOME}/.ssh/config"

  mkdir -p "$(dirname "$ssh_config")"
  touch "$ssh_config"
  chmod 600 "$ssh_config"

  if grep -q "^Host ${host_entry}$" "$ssh_config" 2>/dev/null; then
    __github_proxy_log_info "Updating existing ~/.ssh/config Host ${host_entry}"
    awk -v h="$host_entry" '
      $0 ~ "^Host " h "$" { skip=1; next }
      skip && /^$/ { skip=0; next }
      skip { next }
      { print }
    ' "$ssh_config" > "${ssh_config}.tmp" && mv "${ssh_config}.tmp" "$ssh_config"
  fi

  cat >> "$ssh_config" <<EOF

Host ${host_entry}
    Hostname ${hostname}
    Port ${port}
    User git
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
  __github_proxy_log_ok "Added Host ${host_entry} -> ${hostname}:${port} to ~/.ssh/config"
}

github_proxy_detect() {
  __github_proxy_log_info "Testing GitHub connectivity..."

  local best_method=""

  if __github_proxy_test_ssh_port github.com 22; then
    __github_proxy_log_ok "SSH port 22: REACHABLE"
    best_method="ssh-22"
  else
    __github_proxy_log_warn "SSH port 22: BLOCKED"
  fi

  if __github_proxy_test_ssh_port github.com 443; then
    __github_proxy_log_ok "SSH port 443: REACHABLE"
    if [[ -z "$best_method" ]]; then
      best_method="ssh-443"
    fi
  else
    __github_proxy_log_warn "SSH port 443: BLOCKED"
  fi

  if __github_proxy_test_https; then
    __github_proxy_log_ok "HTTPS: REACHABLE"
    if [[ -z "$best_method" ]]; then
      best_method="https"
    fi
  else
    __github_proxy_log_warn "HTTPS: BLOCKED"
  fi

  local proxy_candidates=(
    "${HTTP_PROXY:-}"
    "${http_proxy:-}"
    "${HTTPS_PROXY:-}"
    "${https_proxy:-}"
    "http://127.0.0.1:7890"
    "http://127.0.0.1:1080"
    "http://127.0.0.1:1087"
    "http://127.0.0.1:10809"
    "socks5://127.0.0.1:7890"
    "socks5://127.0.0.1:1080"
    "socks5h://127.0.0.1:1080"
  )
  local proxy_found=""
  for proxy in "${proxy_candidates[@]}"; do
    [[ -n "$proxy" ]] || continue
    if __github_proxy_test_https_with_proxy "$proxy"; then
      __github_proxy_log_ok "HTTPS via $proxy: REACHABLE"
      proxy_found="$proxy"
      if [[ -z "$best_method" ]]; then
        best_method="https-proxy"
      fi
      break
    fi
  done
  if [[ -z "$proxy_found" ]]; then
    __github_proxy_log_warn "No local proxy detected for HTTPS"
  fi

  echo ""
  __github_proxy_log_info "Recommended method: ${best_method:-NONE}"
  echo ""

  case "$best_method" in
    ssh-22)
      __github_proxy_log_info "Use: git@github.com:USER/REPO.git"
      ;;
    ssh-443)
      __github_proxy_log_info "Use: ssh://git@ssh.github.com:443/USER/REPO.git"
      __github_proxy_log_info "Or configure ~/.ssh/config with Host github.com Port 443"
      ;;
    https)
      __github_proxy_log_info "Use: https://github.com/USER/REPO.git"
      ;;
    https-proxy)
      __github_proxy_log_info "Use: https://github.com/USER/REPO.git"
      __github_proxy_log_info "Configure git proxy: git config --global http.proxy ${proxy_found}"
      __github_proxy_log_info "Configure git proxy: git config --global https.proxy ${proxy_found}"
      ;;
    *)
      __github_proxy_log_err "No working method found. Try a VPN or manual proxy."
      return 1
      ;;
  esac

  echo ""
  __github_proxy_log_info "Run: github_proxy_apply ${best_method:-auto}        # per-repo"
  __github_proxy_log_info "Run: github_proxy_apply_global ${best_method:-auto}  # global (~/.gitconfig)"
}

github_proxy_apply() {
  local method="${1:-auto}"
  local current_url
  current_url=$(__github_proxy_git_remote_url)

  if [[ "$method" == "auto" ]]; then
    __github_proxy_log_info "Auto-detecting best method..."
    local best=""
    if __github_proxy_test_ssh_port github.com 22; then
      best="ssh-22"
    elif __github_proxy_test_https; then
      best="https"
    elif __github_proxy_test_ssh_port github.com 443; then
      best="ssh-443"
    fi
    if [[ -z "$best" ]]; then
      local proxy_candidates=(
        "${HTTP_PROXY:-}"
        "${http_proxy:-}"
        "${HTTPS_PROXY:-}"
        "${https_proxy:-}"
        "http://127.0.0.1:7890"
        "http://127.0.0.1:1080"
        "http://127.0.0.1:1087"
        "socks5://127.0.0.1:1080"
      )
      for proxy in "${proxy_candidates[@]}"; do
        [[ -n "$proxy" ]] || continue
        if __github_proxy_test_https_with_proxy "$proxy"; then
          best="https-proxy"
          break
        fi
      done
    fi
    if [[ -z "$best" ]]; then
      __github_proxy_log_err "Auto-detect failed. Run 'github_proxy_detect' for details."
      return 1
    fi
    method="$best"
    __github_proxy_log_info "Auto-selected: $method"
  fi

  if [[ -z "$current_url" ]]; then
    __github_proxy_log_err "No remote '$GITHUB_PROXY_REMOTE_NAME' configured in this repo."
    return 1
  fi

  case "$method" in
    ssh-22)
      local new_url
      new_url=$(__github_proxy_to_ssh_url "$current_url")
      __github_proxy_set_remote_url "$new_url"
      __github_proxy_log_ok "Switched to SSH (port 22): $new_url"
      ;;
    ssh-443)
      __github_proxy_ensure_ssh_config_host "github.com" "ssh.github.com" "443"
      local new_url
      new_url=$(__github_proxy_to_ssh_url "$current_url")
      __github_proxy_set_remote_url "$new_url"
      __github_proxy_log_ok "Switched to SSH over 443: $new_url"
      __github_proxy_log_info "Note: ~/.ssh/config now maps github.com -> ssh.github.com:443"
      ;;
    https)
      local new_url
      new_url=$(__github_proxy_to_https_url "$current_url")
      __github_proxy_set_remote_url "$new_url"
      git config --unset-all http.proxy 2>/dev/null || true
      git config --unset-all https.proxy 2>/dev/null || true
      __github_proxy_log_ok "Switched to HTTPS: $new_url"
      ;;
    https-proxy)
      local proxy="${HTTP_PROXY:-${http_proxy:-${HTTPS_PROXY:-${https_proxy:-}}}}}"
      if [[ -z "$proxy" ]]; then
        __github_proxy_log_err "https-proxy requested but no proxy is set in HTTP_PROXY/http_proxy/HTTPS_PROXY/https_proxy."
        return 1
      fi
      local new_url
      new_url=$(__github_proxy_to_https_url "$current_url")
      __github_proxy_set_remote_url "$new_url"
      git config http.proxy "$proxy"
      git config https.proxy "$proxy"
      __github_proxy_log_ok "Switched to HTTPS via proxy $proxy: $new_url"
      ;;
    *)
      __github_proxy_log_err "Unknown method: $method"
      echo "Supported: ssh-22, ssh-443, https, https-proxy, auto"
      return 1
      ;;
  esac
}

github_proxy_status() {
  local url
  url=$(__github_proxy_git_remote_url)
  if [[ -n "$url" ]]; then
    __github_proxy_log_info "Current remote ($GITHUB_PROXY_REMOTE_NAME): $url"
  else
    __github_proxy_log_warn "No remote '$GITHUB_PROXY_REMOTE_NAME' configured."
  fi

  local http_proxy https_proxy
  http_proxy=$(git config --get http.proxy 2>/dev/null || true)
  https_proxy=$(git config --get https.proxy 2>/dev/null || true)
  if [[ -n "$http_proxy" ]]; then
    __github_proxy_log_info "Git HTTP proxy:  $http_proxy"
  fi
  if [[ -n "$https_proxy" ]]; then
    __github_proxy_log_info "Git HTTPS proxy: $https_proxy"
  fi

  local global_rules
  global_rules=$(git config --global --get-regexp '^url\.' 2>/dev/null || true)
  if [[ -n "$global_rules" ]]; then
    __github_proxy_log_info "Global git URL rewrites:"
    echo "$global_rules" | sed 's/^/  /'
  fi

  if [[ -f "${HOME}/.ssh/config" ]]; then
    if grep -q "Host github.com" "${HOME}/.ssh/config" 2>/dev/null; then
      __github_proxy_log_info "~/.ssh/config has github.com entry:"
      grep -A5 "^Host github.com" "${HOME}/.ssh/config" | sed 's/^/  /'
    fi
  fi
}

github_proxy_to_https() {
  local url
  url=$(__github_proxy_git_remote_url)
  if [[ -z "$url" ]]; then
    __github_proxy_log_err "No remote to convert."
    return 1
  fi
  local new_url
  new_url=$(__github_proxy_to_https_url "$url")
  __github_proxy_set_remote_url "$new_url"
  __github_proxy_log_ok "Converted to HTTPS: $new_url"
}

github_proxy_to_ssh() {
  local url
  url=$(__github_proxy_git_remote_url)
  if [[ -z "$url" ]]; then
    __github_proxy_log_err "No remote to convert."
    return 1
  fi
  local new_url
  new_url=$(__github_proxy_to_ssh_url "$url")
  __github_proxy_set_remote_url "$new_url"
  __github_proxy_log_ok "Converted to SSH: $new_url"
}

github_proxy_test() {
  __github_proxy_log_info "Testing actual git fetch..."
  if git fetch --dry-run "$GITHUB_PROXY_REMOTE_NAME" 2>&1 | head -5; then
    __github_proxy_log_ok "git fetch works"
  else
    __github_proxy_log_err "git fetch failed"
    return 1
  fi
}

github_proxy_apply_global() {
  local method="${1:-auto}"

  if [[ "$method" == "auto" ]]; then
    __github_proxy_log_info "Auto-detecting best method for global config..."
    local best=""
    if __github_proxy_test_ssh_port github.com 22; then
      best="ssh-22"
    elif __github_proxy_test_https; then
      best="https"
    elif __github_proxy_test_ssh_port github.com 443; then
      best="ssh-443"
    fi
    if [[ -z "$best" ]]; then
      local proxy_candidates=(
        "${HTTP_PROXY:-}"
        "${http_proxy:-}"
        "${HTTPS_PROXY:-}"
        "${https_proxy:-}"
        "http://127.0.0.1:7890"
        "http://127.0.0.1:1080"
        "http://127.0.0.1:1087"
        "socks5://127.0.0.1:1080"
      )
      for proxy in "${proxy_candidates[@]}"; do
        [[ -n "$proxy" ]] || continue
        if __github_proxy_test_https_with_proxy "$proxy"; then
          best="https-proxy"
          break
        fi
      done
    fi
    if [[ -z "$best" ]]; then
      __github_proxy_log_err "Auto-detect failed. Run 'github_proxy_detect' for details."
      return 1
    fi
    method="$best"
    __github_proxy_log_info "Auto-selected: $method"
  fi

  case "$method" in
    ssh-22|ssh-443)
      git config --global --unset-all url."https://github.com/".insteadOf 2>/dev/null || true
      git config --global url."git@github.com:".insteadOf "https://github.com/"
      if [[ "$method" == "ssh-443" ]]; then
        __github_proxy_ensure_ssh_config_host "github.com" "ssh.github.com" "443"
        __github_proxy_log_ok "Global rewrite: all https://github.com/ -> git@github.com: (SSH over port 443)"
      else
        __github_proxy_log_ok "Global rewrite: all https://github.com/ -> git@github.com: (SSH port 22)"
      fi
      ;;
    https|https-proxy)
      git config --global --unset-all url."git@github.com:".insteadOf 2>/dev/null || true
      git config --global url."https://github.com/".insteadOf "git@github.com:"
      if [[ "$method" == "https-proxy" ]]; then
        local proxy="${HTTP_PROXY:-${http_proxy:-${HTTPS_PROXY:-${https_proxy:-}}}}}"
        if [[ -z "$proxy" ]]; then
          __github_proxy_log_err "https-proxy requested but no proxy is set in HTTP_PROXY/http_proxy/HTTPS_PROXY/https_proxy."
          return 1
        fi
        git config --global http.proxy "$proxy"
        git config --global https.proxy "$proxy"
        __github_proxy_log_ok "Global rewrite: all git@github.com: -> https://github.com/ (via proxy $proxy)"
      else
        git config --global --unset-all http.proxy 2>/dev/null || true
        git config --global --unset-all https.proxy 2>/dev/null || true
        __github_proxy_log_ok "Global rewrite: all git@github.com: -> https://github.com/"
      fi
      ;;
    *)
      __github_proxy_log_err "Unknown method: $method"
      echo "Supported: ssh-22, ssh-443, https, https-proxy, auto"
      return 1
      ;;
  esac
}

github_proxy_reset_global() {
  git config --global --unset-all url."https://github.com/".insteadOf 2>/dev/null || true
  git config --global --unset-all url."git@github.com:".insteadOf 2>/dev/null || true
  git config --global --unset-all http.proxy 2>/dev/null || true
  git config --global --unset-all https.proxy 2>/dev/null || true
  __github_proxy_log_ok "Cleared all global GitHub proxy/rewrite settings"
}
MODULEEOF
}

MODULE_CONTENT="$(generate_module_content)"

backup_file_if_exists() {
  local file="$1"
  local backup

  if [[ -f "$file" && "$DRY_RUN" -eq 0 ]]; then
    backup="$(mktemp "${file}.bak.XXXXXXXXXX")"
    cp -p "$file" "$backup"
    log "Backed up $file to $backup"
  fi
}

validate_module_content() {
  local tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/github-proxy-module.XXXXXXXXXX")"
  print -r -- "$MODULE_CONTENT" > "$tmp"
  if ! zsh -n "$tmp"; then
    rm -f "$tmp"
    fail "Generated module content failed zsh syntax validation."
  fi
  rm -f "$tmp"
}

write_file_atomically() {
  local target="$1"
  local content="$2"
  local dir
  local tmp

  dir="${target:h}"
  mkdir -p "$dir"
  tmp="$(mktemp "${dir}/.${target:t}.tmp.XXXXXXXXXX")"
  print -r -- "$content" > "$tmp"
  mv "$tmp" "$target"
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

existing_source_regex() {
  local escaped
  escaped="${MODULE_FILE//\\/\\\\}"
  escaped="${escaped//./\.}"
  escaped="${escaped//\//\/}"
  print -r -- "^[[:space:]]*(source|\\.)[[:space:]]+['\"]?(${escaped}|\\\$HOME/${MODULE_FILE#${HOME}/}|~/${MODULE_FILE#${HOME}/})['\"]?[[:space:]]*$"
}

ensure_source_block() {
  local zshrc_dir
  local tmp

  zshrc_dir="${ZSHRC:h}"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ -f "$ZSHRC" ]]; then
      if grep -qF "$BEGIN_MARKER" "$ZSHRC" && grep -qF "$END_MARKER" "$ZSHRC"; then
        echo "[dry-run] would replace block between markers in $ZSHRC"
      else
        echo "[dry-run] would append managed source block to $ZSHRC"
      fi
    else
      echo "[dry-run] would create $ZSHRC and append managed source block"
    fi
    return 0
  fi

  mkdir -p "$zshrc_dir"
  if [[ ! -f "$ZSHRC" ]]; then
    log "$ZSHRC does not exist; it will be created."
    touch "$ZSHRC"
  fi

  tmp="$(mktemp "${zshrc_dir}/.${ZSHRC:t}.tmp.XXXXXXXXXX")"

  if grep -qF "$BEGIN_MARKER" "$ZSHRC" && grep -qF "$END_MARKER" "$ZSHRC"; then
    log "Updating existing github-proxy source block in $ZSHRC"

    {
      local in_block=0
      local line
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
        if [[ "$in_block" -eq 0 ]]; then
          print -r -- "$line"
        fi
      done < "$ZSHRC"
    } > "$tmp"
  elif grep -qF "$BEGIN_MARKER" "$ZSHRC" || grep -qF "$END_MARKER" "$ZSHRC"; then
    rm -f "$tmp"
    fail "$ZSHRC contains only one github-proxy managed marker. Fix the broken block manually."
  else
    if grep -Eq "$(existing_source_regex)" "$ZSHRC"; then
      rm -f "$tmp"
      fail "$ZSHRC already appears to source $MODULE_FILE outside the managed block. Remove that line first."
    fi

    log "Appending compact github-proxy source block to $ZSHRC"
    {
      cat "$ZSHRC"
      echo ""
      print -r -- "$SOURCE_BLOCK"
    } > "$tmp"
  fi

  zsh -n "$tmp" || {
    rm -f "$tmp"
    fail "Updated $ZSHRC content failed zsh syntax validation. No changes were written."
  }

  backup_file_if_exists "$ZSHRC"
  mv "$tmp" "$ZSHRC"
}

verify_functions() {
  local verify_out
  local verify_err

  log "Verifying generated functions are loadable..."
  verify_out="$(mktemp "${TMPDIR:-/tmp}/github-proxy-verify-out.XXXXXXXXXX")"
  verify_err="$(mktemp "${TMPDIR:-/tmp}/github-proxy-verify-err.XXXXXXXXXX")"

  if zsh -f -c "source $(quote_zsh "$MODULE_FILE"); whence -w github_proxy_detect github_proxy_apply github_proxy_apply_global github_proxy_reset_global github_proxy_status github_proxy_to_https github_proxy_to_ssh github_proxy_test" >"$verify_out" 2>"$verify_err"; then
    if grep -q "github_proxy_detect: function" "$verify_out" && \
       grep -q "github_proxy_apply: function" "$verify_out" && \
       grep -q "github_proxy_apply_global: function" "$verify_out" && \
       grep -q "github_proxy_reset_global: function" "$verify_out" && \
       grep -q "github_proxy_status: function" "$verify_out" && \
       grep -q "github_proxy_to_https: function" "$verify_out" && \
       grep -q "github_proxy_to_ssh: function" "$verify_out" && \
       grep -q "github_proxy_test: function" "$verify_out"; then
      log "Function verification passed."
    else
      cat "$verify_out" >&2 || true
      rm -f "$verify_out" "$verify_err"
      fail "Function verification did not find expected functions."
    fi
  else
    cat "$verify_err" >&2 || true
    rm -f "$verify_out" "$verify_err"
    fail "Failed to load github-proxy functions from module."
  fi

  rm -f "$verify_out" "$verify_err"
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

if [[ "$DRY_RUN" -eq 1 ]]; then
  RESULT="Dry run complete. No files were changed."
else
  RESULT="Installed modular github-proxy setup."
fi

cat <<EOF

$RESULT

Module:
  $MODULE_FILE

Startup file:
  $ZSHRC

Managed source block:
  $SOURCE_BLOCK

Available functions:
  github_proxy_detect              Test connectivity and recommend a method
  github_proxy_apply [method]      Apply method to current repo (auto if omitted)
  github_proxy_apply_global [m]    Apply method globally via ~/.gitconfig (auto if omitted)
  github_proxy_reset_global        Remove all global GitHub proxy/rewrite settings
  github_proxy_status              Show current remote, proxy, and SSH config
  github_proxy_to_https            Force remote to HTTPS
  github_proxy_to_ssh              Force remote to SSH
  github_proxy_test                Run git fetch --dry-run to verify

Methods for apply / apply_global:
  ssh-22        Standard SSH (port 22)
  ssh-443       SSH over HTTPS port (443)
  https         Direct HTTPS
  https-proxy   HTTPS via the proxy set in HTTP_PROXY / http_proxy
  auto          Auto-detect best method (default)

Apply now:
  source $(quote_zsh "$ZSHRC")

EOF

log "Done."
