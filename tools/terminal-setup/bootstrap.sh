#!/bin/sh
set -eu

fail() {
    printf 'terminal-setup: %s\n' "$*" >&2
    exit 1
}

usage() {
    printf '%s\n' 'Usage: sh terminal-setup.sh [--plan | --prepare NEW_DIR | --apply | --rollback]' \
        '                           [--omz-dir ABSOLUTE_DIR] [--custom-dir ABSOLUTE_DIR]' \
        '                           [--use-system-ls] [--use-fhcompact] [--icons]' \
        'Verify the downloaded release against its published SHA-256 before running it.' \
        '--plan is the default and does not write files or contact package sources.' \
        '--prepare may install packages from existing sources and stages assets in NEW_DIR.' \
        '--apply prepares dependencies and configures the selected Zsh startup file.' \
        '--rollback undoes the most recent managed configuration change.'
}

resolve_platform() {
    machine=$(uname -m)
    case "$(uname -s):$machine" in
        Darwin:arm64|Darwin:x86_64) platform=macos ;;
        Linux:aarch64|Linux:x86_64)
            platform=linux
            ubuntu=$(awk -F= '
                $1 == "ID" || $1 == "VERSION_ID" {
                    gsub(/"/, "", $2)
                    values[$1] = $2
                }
                END { print values["ID"] ":" values["VERSION_ID"] }
            ' /etc/os-release) || fail "cannot identify Linux distribution"
            [ "$ubuntu" = ubuntu:24.04 ] || fail "unsupported Linux distribution: $ubuntu"
            ;;
        *) fail "unsupported platform or architecture: $(uname -s)/$machine" ;;
    esac
}

missing_packages() {
    missing=
    for package in git zsh eza; do
        if [ "$package" = eza ] && [ "$listing" = system-ls ]; then
            continue
        fi
        if ! command -v "$package" >/dev/null 2>&1; then
            missing="${missing}${missing:+ }$package"
        fi
    done
    if [ "$platform" = linux ] && [ "$omz_state" = needs-download ] &&
        [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then
        missing="${missing}${missing:+ }ca-certificates"
    fi
}

resolve_omz() {
    if [ -z "$omz_dir" ]; then
        omz_dir=${ZSH:-}
        if [ -z "$omz_dir" ] && [ -n "${ZDOTDIR:-}" ] && [ "${ZDOTDIR}" != "$HOME" ]; then
            if [ -e "$ZDOTDIR/ohmyzsh" ] && [ -e "$HOME/.oh-my-zsh" ]; then
                fail 'multiple Oh My Zsh directories; specify --omz-dir'
            fi
            if [ -e "$ZDOTDIR/ohmyzsh" ] || [ -L "$ZDOTDIR/ohmyzsh" ]; then
                omz_dir=$ZDOTDIR/ohmyzsh
            fi
        fi
        omz_dir=${omz_dir:-"$HOME/.oh-my-zsh"}
        managed_omz=${XDG_CONFIG_HOME:-"$HOME/.config"}/devenvtools/terminal/oh-my-zsh
        if [ ! -e "$omz_dir" ] && [ ! -L "$omz_dir" ] &&
            [ -f "$managed_omz/oh-my-zsh.sh" ]; then
            omz_dir=$managed_omz
        fi
    fi
    case "$omz_dir" in /*) ;; *) fail '--omz-dir must be absolute' ;; esac
    if [ -f "$omz_dir/oh-my-zsh.sh" ] && [ -r "$omz_dir/oh-my-zsh.sh" ]; then
        omz_state=reused
    elif [ -e "$omz_dir" ] || [ -L "$omz_dir" ]; then
        fail "existing Oh My Zsh path cannot be reused: $omz_dir"
    else
        omz_state=needs-download
    fi
}

resolve_package_manager() {
    manager=none
    elevation=none
    [ -n "$missing" ] || return 0
    case "$platform" in
        macos)
            command -v brew >/dev/null 2>&1 || fail "Homebrew is required to install: $missing"
            xcode-select -p >/dev/null 2>&1 || fail "Command Line Tools are required to install: $missing"
            manager=brew
            ;;
        linux)
            command -v apt-get >/dev/null 2>&1 && command -v apt-cache >/dev/null 2>&1 ||
                fail 'apt-get and apt-cache are required to install missing packages'
            manager=apt
            if [ "$(id -u)" -ne 0 ]; then
                command -v sudo >/dev/null 2>&1 || fail 'sudo is required to install missing packages'
                elevation=sudo
            fi
            ;;
    esac
}

physical_target() (
    case "$1" in
        /) printf '/\n'; exit ;;
        /*) ;;
        *) exit 1 ;;
    esac
    if [ -d "$1" ]; then
        CDPATH='' cd -P -- "$1" && pwd -P
        exit
    fi
    # A dangling or non-directory link cannot be treated as a missing path component.
    [ ! -L "$1" ] || exit 1
    name=${1##*/}
    case "$name" in ''|.|..) exit 1 ;; esac
    parent=${1%/*}
    physical_parent=$(physical_target "${parent:-/}") || exit
    printf '%s/%s\n' "${physical_parent%/}" "$name"
)

protected_target() (
    path=$1
    limit=0
    while [ -L "$path" ]; do
        [ "$limit" -lt 32 ] || exit 1
        limit=$((limit + 1))
        referent=$(readlink "$path") || exit
        case "$referent" in
            /*) path=$referent ;;
            *) path=${path%/*}/$referent ;;
        esac
    done
    physical_target "$path"
)

reject_overlap() {
    target=$(protected_target "$1") || fail "cannot resolve protected path: $1"
    case "$destination/" in
        "$target/"*) fail "preparation directory conflicts with $1" ;;
    esac
    case "$target/" in
        "$destination/"*) fail "preparation directory conflicts with $1" ;;
    esac
}

validate_destination() {
    if [ -e "$destination" ] || [ -L "$destination" ]; then
        fail "preparation requires a new directory: $destination"
    fi
    [ -d "${destination%/*}/" ] || fail 'preparation directory parent must exist'
    destination=$(physical_target "$destination") || fail 'cannot resolve preparation directory'
    shell_dir=${ZDOTDIR:-"$HOME"}
    case "$shell_dir" in /*) ;; *) fail 'ZDOTDIR must be resolved before preparation' ;; esac
    reject_overlap "$omz_dir"
    for dot_dir in "$HOME" "$shell_dir"; do
        for config in .zshenv .zprofile .zshrc .zlogin .zlogout; do
            reject_overlap "$dot_dir/$config"
            reject_overlap "$dot_dir/$config.zwc"
        done
    done
}

apt_candidate() {
    apt_policy=$(LC_ALL=C apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy "$1") ||
        return 1
    printf '%s\n' "$apt_policy" | awk '$1 == "Candidate:" { print $2; exit }'
}

show_plan() {
    printf 'Release: %s\nPlatform: %s/%s\nMissing packages: %s\n' \
        "$RELEASE_VERSION" "$platform" "$machine" "${missing:-none}"
    printf 'Package manager: %s\nElevation: %s\nListing: %s\n' "$manager" "$elevation" "$listing"
    if [ "$manager" = apt ]; then
        for package in $missing; do
            candidate=$(apt_candidate "$package") || candidate=
            case "$candidate" in
                '') printf 'apt %s: unknown until cache refresh\n' "$package" ;;
                '(none)') printf 'apt %s: no candidate in current cache\n' "$package" ;;
                *) printf 'apt %s: cached candidate %s\n' "$package" "$candidate" ;;
            esac
        done
    fi
    printf 'Oh My Zsh: %s (%s)\n' "$omz_dir" "$omz_state"
    printf 'Zsh startup: %s/.zshrc\nLocal state: %s/devenvtools/terminal\n' \
        "${ZDOTDIR:-$HOME}" "${XDG_CONFIG_HOME:-"$HOME/.config"}"
    if [ "$omz_state" = needs-download ]; then
        printf 'Oh My Zsh source: %s at %s\n' "$OMZ_SOURCE" "$OMZ_COMMIT"
    fi
    if [ -n "$destination" ]; then
        printf 'Preparation directory: %s\n' "$destination"
    fi
}

preview_configuration() {
    shell_dir=${ZDOTDIR:-"$HOME"}
    state_dir=${XDG_CONFIG_HOME:-"$HOME/.config"}/devenvtools/terminal
    case "$shell_dir:$state_dir" in /*:/*) ;; *) fail 'configuration directories must be absolute' ;; esac
    [ -d "$shell_dir" ] || fail "ZDOTDIR is not a directory: $shell_dir"
    startup=$shell_dir/.zshrc
    [ ! -e "$startup.zwc" ] && [ ! -L "$startup.zwc" ] ||
        fail "compiled startup file requires manual handling: $startup.zwc"
    if [ -L "$startup" ] || { [ -e "$startup" ] && [ ! -f "$startup" ]; }; then
        fail "startup file is not a regular editable file: $startup"
    fi
    theme_status=default
    if [ -f "$startup" ]; then
        theme_status=$(awk '
            /^[[:space:]]*#/ {
                if ($0 == "# >>> managed-zsh-module-ls-style >>>") legacy_open++
                if ($0 == "# <<< managed-zsh-module-ls-style <<<") legacy_close++
                next
            }
            /(^|[ ;])return([ ;]|$)/ {
                print "terminal-setup: startup contains an early return at line " NR > "/dev/stderr"
                error = 1
            }
            /oh-my-zsh[.]sh/ {
                if ($0 != "source \"$ZSH/oh-my-zsh.sh\"" &&
                    $0 != "source $ZSH/oh-my-zsh.sh" && $0 != ". \"$ZSH/oh-my-zsh.sh\"") {
                    print "terminal-setup: unrecognized Oh My Zsh load at line " NR > "/dev/stderr"
                    error = 1
                }
                loads++
            }
            /(^|[[:space:]])ZSH_THEME=/ { selected = 1 }
            END {
                if (legacy_open != legacy_close || legacy_open > 1) {
                    print "terminal-setup: incomplete or duplicate legacy listing blocks" > "/dev/stderr"
                    error = 1
                } else if (legacy_open == 1) {
                    print "Legacy listing: candidate for migration, identity checked on apply" > "/dev/stderr"
                }
                if (loads > 1) {
                    print "terminal-setup: multiple Oh My Zsh load statements" > "/dev/stderr"
                    error = 1
                }
                if (error) exit 1
                print selected ? "preserve" : "default"
            }
        ' "$startup") || fail 'resolve startup conflicts before applying'
    fi
    planned_custom=$custom_dir
    if [ -z "$planned_custom" ]; then
        if [ "$omz_state" = reused ]; then
            planned_custom=$omz_dir/custom
        else
            planned_custom=$state_dir/oh-my-zsh/custom
        fi
    fi
    case "$planned_custom" in /*) ;; *) fail 'custom theme location must be absolute' ;; esac
    if [ "$theme_selection" = FHCompact ]; then
        theme_status=adopt
    fi
    shadow=$planned_custom/FHCompact.zsh-theme
    if [ -e "$shadow" ] || [ -L "$shadow" ]; then
        if [ ! -L "$shadow" ] && [ -f "$shadow" ] &&
            grep -Fxq '# Managed by devenvtools terminal setup.' "$shadow"; then
            printf 'FHCompact: installed theme bridge, checked on apply\n'
        elif [ "$theme_status" != preserve ]; then
            fail "an existing custom-root theme shadows FHCompact: $shadow"
        else
            printf 'FHCompact: preserving existing custom-root theme at %s\n' "$shadow"
        fi
    elif [ -L "$planned_custom/themes/FHCompact.zsh-theme" ]; then
        printf 'FHCompact: existing theme link, identity checked before migration\n'
    fi
    printf 'Configuration preview: %s (theme: %s; custom directory: %s)\n' \
        "$startup" "$theme_status" "$planned_custom"
}

apt_command() {
    if [ "$elevation" = sudo ]; then
        sudo apt-get "$@"
    else
        apt-get "$@"
    fi
}

install_packages() {
    case "$manager" in
        none) return 0 ;;
        brew)
            for package in $missing; do
                printf 'Installing with Homebrew: %s\n' "$package"
                HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 \
                    brew install "$package" || fail "Homebrew install failed: $package"
            done
            ;;
        apt)
            apt_command update -o APT::Update::Error-Mode=any ||
                fail 'apt update failed or elevation was denied'
            for package in $missing; do
                candidate=$(apt_candidate "$package") || fail "cannot read configured apt sources: $package"
                case "$candidate" in
                    ''|'(none)') fail "no candidate in configured apt sources: $package" ;;
                esac
            done
            for package in $missing; do
                printf 'Installing with apt: %s\n' "$package"
                apt_command install -y --no-install-recommends "$package" ||
                    fail "apt install failed or elevation was denied: $package"
            done
            ;;
    esac
}

save_dependency() {
    dep_path=$(command -v "$1") || fail "dependency unavailable after preparation: $1"
    case "$dep_path" in /*) ;; *) fail "dependency resolved to a non-absolute path: $1" ;; esac
    dep_version=$("$dep_path" --version) || fail "cannot get dependency version: $1"
    [ -n "$dep_version" ] || fail "empty dependency version: $1"
    printf '%s\n' "$dep_path" > "$destination/result/$1.path"
    printf '%s\n' "$dep_version" > "$destination/result/$1.version"
}

prepare_omz() {
    if [ "$omz_state" = reused ]; then
        printf '%s\n' "$omz_dir" > "$destination/result/omz.path"
        return 0
    fi
    omz_stage=$destination/assets/oh-my-zsh
    git init -q "$omz_stage" || fail 'cannot prepare Oh My Zsh repository'
    GIT_TERMINAL_PROMPT=0 git -C "$omz_stage" fetch -q --depth=1 "$OMZ_SOURCE" "$OMZ_COMMIT" ||
        fail 'cannot download pinned Oh My Zsh revision'
    git -C "$omz_stage" -c advice.detachedHead=false checkout -q --detach FETCH_HEAD ||
        fail 'cannot check out pinned Oh My Zsh revision'
    [ "$(git -C "$omz_stage" rev-parse HEAD)" = "$OMZ_COMMIT" ] &&
        [ -f "$omz_stage/oh-my-zsh.sh" ] || fail 'downloaded Oh My Zsh does not match the release'
    printf '%s\n' "$omz_stage" > "$destination/result/omz.path"
    printf '%s\n' "$OMZ_COMMIT" > "$destination/result/omz.commit"
    omz_state=staged
}

report_failure() {
    code=$?
    trap - 0
    if [ "$code" -ne 0 ]; then
        printf 'Preparation incomplete: %s\n' "$destination" >&2
        for package in git zsh eza; do
            resolved=$(command -v "$package" 2>/dev/null) || resolved=missing
            printf '%s currently resolves to: %s\n' "$package" "$resolved" >&2
        done
    fi
    exit "$code"
}

prepare() {
    umask 077
    mkdir -- "$destination" || fail "preparation requires a new directory: $destination"
    trap report_failure 0
    mkdir "$destination/assets" "$destination/result"
    printf 'terminal-setup-preparation-v1\n' > "$destination/result/format"
    printf '%s\n' "$RELEASE_VERSION" > "$destination/result/release"
    printf '%s/%s\n' "$platform" "$machine" > "$destination/result/platform"
    printf '%s\n' "$listing" > "$destination/result/listing"
    printf '%s\n' "$manager" > "$destination/result/package-manager"
    printf '%s\n' "$missing" > "$destination/result/requested-packages"
    install_packages
    save_dependency git
    save_dependency zsh
    if [ "$listing" = eza ]; then
        save_dependency eza
        eza_help=$(eza --help) || fail 'cannot inspect eza capabilities'
        for option in --group-directories-first --icons --git --time-style --sort --tree --level; do
            case "$eza_help" in
                *"$option"*) ;;
                *) fail "eza lacks $option; select --use-system-ls or make a compatible eza available" ;;
            esac
        done
    else
        command -v ls >/dev/null 2>&1 || fail 'system ls is missing'
        command -v ls > "$destination/result/ls.path"
    fi
    mkdir "$destination/assets/themes"
    embedded_assets "$destination/assets" || fail 'could not write embedded release assets'
    prepare_omz
    printf '%s\n' "$omz_state" > "$destination/result/omz.state"
    printf '%s\n' "$omz_dir" > "$destination/result/omz.destination"
    printf 'ready\n' > "$destination/result/.status"
    mv "$destination/result/.status" "$destination/result/status"
    printf 'Dependencies and assets prepared: %s\n' "$destination"
}

configuration_run() {
    umask 077
    run_dir=$(mktemp -d "${TMPDIR:-/tmp}/devenvtools-terminal.XXXXXXXX") ||
        fail 'cannot allocate a private preparation directory'
    trap 'exit_code=$?; trap - 0; if [ "$exit_code" -eq 0 ]; then rm -rf -- "$run_dir"; else printf "Temporary data preserved: %s\n" "$run_dir" >&2; fi; exit "$exit_code"' 0
    embedded_controller "$run_dir/configure.zsh"
    if [ "$mode" = apply ]; then
        destination=$run_dir/prepared
        validate_destination
        (prepare)
    fi
    configuration_zsh=$(command -v zsh) || fail 'zsh is required to configure or roll back'
    case "$configuration_zsh" in /*) ;; *) fail 'zsh must resolve to an absolute path' ;; esac
    "$configuration_zsh" -f "$run_dir/configure.zsh" "$mode" "$destination" \
        "$RELEASE_VERSION" "$custom_dir" "$theme_selection" "$icons"
}

terminal_main() {
    destination=
    omz_dir=
    listing=eza
    mode=
    custom_dir=${ZSH_CUSTOM:-}
    theme_selection=preserve
    icons=plain
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --help|-h) usage; return 0 ;;
            --plan|--dry-run)
                [ -z "$mode" ] || fail 'choose exactly one mode'
                mode=plan ;;
            --prepare)
                [ -z "$mode" ] && [ "$#" -gt 1 ] || fail 'choose one mode and supply NEW_DIR'
                mode=prepare
                shift
                destination=$1
                case "$destination" in ''|-*) fail '--prepare requires a directory path' ;; esac
                case "$destination" in /*) ;; *) destination=$PWD/$destination ;; esac
                ;;
            --apply|--rollback)
                [ -z "$mode" ] || fail 'choose exactly one mode'
                mode=${1#--} ;;
            --omz-dir)
                [ "$#" -gt 1 ] || fail '--omz-dir requires a path'
                shift
                omz_dir=$1 ;;
            --use-system-ls) listing=system-ls ;;
            --custom-dir)
                [ "$#" -gt 1 ] || fail '--custom-dir requires a path'
                shift
                custom_dir=$1 ;;
            --use-fhcompact) theme_selection=FHCompact ;;
            --icons) icons=icons ;;
            *) fail "unknown option: $1" ;;
        esac
        shift
    done
    [ -n "${HOME:-}" ] || fail 'HOME is unset'
    if [ "$mode" != prepare ] && [ "${ZDOTDIR+x}" = x ] && [ -z "$ZDOTDIR" ]; then
        fail 'ZDOTDIR is set but empty; unset it or set it to the actual startup directory'
    fi
    if [ "$mode" = rollback ]; then
        configuration_run
        return
    fi
    resolve_platform
    resolve_omz
    if [ "${mode:-plan}" = prepare ]; then
        validate_destination
    fi
    missing_packages
    resolve_package_manager
    show_plan
    if [ "${mode:-plan}" != prepare ]; then
        preview_configuration
    fi
    case "$mode" in
        prepare) prepare ;;
        apply) configuration_run ;;
    esac
}
