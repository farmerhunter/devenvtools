#!/bin/sh
set -eu

fail() {
    printf 'build-release: %s\n' "$*" >&2
    exit 1
}

[ "$#" -eq 3 ] || fail 'usage: sh build-release.sh VERSION OMZ_COMMIT NEW_OUTPUT_DIR'
version=$1
commit=$2
output=$3
case "$version" in ''|*[!A-Za-z0-9._-]*) fail 'invalid release version' ;; esac
case "$commit" in *[!0-9a-f]*) fail 'use a full lowercase Oh My Zsh commit ID' ;; esac
[ "${#commit}" -eq 40 ] || fail 'use a full lowercase Oh My Zsh commit ID'
[ -n "$output" ] || fail 'output directory must not be empty'
case "$output" in /*) ;; *) output=$PWD/$output ;; esac
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
theme=$root/themes/FHCompact.zsh-theme
listing=$root/setup-ls-style-modular.zsh
controller=$root/tools/terminal-setup/configure.zsh
[ -s "$theme" ] && [ -s "$listing" ] && [ -s "$controller" ] || fail 'release assets are missing'
for asset in "$theme" "$listing" "$controller"; do
    if grep -qx 'DEVENVTOOLS_EMBEDDED_ASSET_EOF' "$asset"; then
        fail "asset contains the reserved release delimiter: $asset"
    fi
    if [ "$(tail -c 1 "$asset" | wc -l | tr -d ' ')" != 1 ]; then
        fail "asset must end with a newline: $asset"
    fi
done
if command -v sha256sum >/dev/null 2>&1; then
    checksum() { sha256sum "$@"; }
elif command -v shasum >/dev/null 2>&1; then
    checksum() { shasum -a 256 "$@"; }
else
    fail 'sha256sum or shasum is required'
fi

mkdir -- "$output" || fail 'release output must be a new directory'
{
    cat "$root/tools/terminal-setup/bootstrap.sh"
    printf '\nRELEASE_VERSION=%s\nOMZ_COMMIT=%s\n' "$version" "$commit"
    printf '%s\n' 'OMZ_SOURCE=https://github.com/ohmyzsh/ohmyzsh.git'
    printf 'embedded_assets() {\n'
    for path in themes/FHCompact.zsh-theme setup-ls-style-modular.zsh; do
        printf '    cat > "$1/%s" <<%s || return 1\n' "$path" "'DEVENVTOOLS_EMBEDDED_ASSET_EOF'"
        cat "$root/$path"
        printf 'DEVENVTOOLS_EMBEDDED_ASSET_EOF\n'
    done
    printf '}\nembedded_controller() {\n'
    printf '    cat > "$1" <<%s\n' "'DEVENVTOOLS_EMBEDDED_ASSET_EOF'"
    cat "$controller"
    printf 'DEVENVTOOLS_EMBEDDED_ASSET_EOF\n}\nterminal_main "$@"\n'
} > "$output/terminal-setup.sh"
(
    cd -- "$output"
    checksum terminal-setup.sh > SHA256SUMS
)
