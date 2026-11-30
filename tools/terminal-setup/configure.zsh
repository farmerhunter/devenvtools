#!/usr/bin/env zsh
emulate -R zsh
setopt ERR_EXIT PIPE_FAIL NO_UNSET
umask 077

die() {
    print -ru2 -- "terminal-setup: $*"
    exit 1
}

(( $# == 6 )) || die 'invalid configuration invocation'
operation=$1
prepared=$2
release=$3
custom_dir=$4
theme_selection=$5
icons=$6
state=${XDG_CONFIG_HOME:-$HOME/.config}/devenvtools/terminal
zdotdir=${ZDOTDIR:-$HOME}
[[ $state == /* && $zdotdir == /* ]] || die 'configuration locations must be absolute'
[[ -d $zdotdir ]] || die "ZDOTDIR is not a directory: $zdotdir"
rc=${zdotdir:A}/.zshrc
[[ ! -L $rc && ( ! -e $rc || ( -f $rc && -O $rc && -w $rc ) ) ]] ||
    die "startup file must be a writable user-owned regular file: $rc"
[[ ! -e $rc.zwc && ! -L $rc.zwc ]] || die "compiled startup file requires manual handling: $rc.zwc"

mkdir -p -- "$state"
[[ -d $state && -O $state && ! -L $state ]] || die "unsafe state directory: $state"
state=${state:A}
zmodload zsh/system || die 'zsh/system is required for configuration locking'
zmodload zsh/stat || die 'zsh/stat is required for configuration change detection'
[[ ! -L $state/lock && ( ! -e $state/lock || ( -f $state/lock && -O $state/lock ) ) ]] ||
    die 'unsafe configuration lock file'
: >> "$state/lock"
zsystem flock -t 0 -f lock_fd "$state/lock" || die 'another terminal configuration operation is running'

candidate_file=
pointer_file=
asset_file=
trap '[[ -z $candidate_file ]] || rm -f -- "$candidate_file"; [[ -z $pointer_file ]] || rm -f -- "$pointer_file"; [[ -z $asset_file ]] || rm -f -- "$asset_file"' EXIT

set_pointer() {
    local name=$1 value=$2
    pointer_file=$(mktemp "$state/.pointer.XXXXXXXX")
    print -r -- "$value" > "$pointer_file"
    mv -f -- "$pointer_file" "$state/$name"
    pointer_file=
}

get_pointer() {
    local name=$1 value
    [[ -f $state/$name && ! -L $state/$name ]] || return 0
    value=$(< "$state/$name")
    [[ -n $value ]] || return 0
    [[ $value == generation.[a-zA-Z0-9]## && -d $state/$value && ! -L $state/$value ]] ||
        die "invalid $name configuration record"
    print -r -- "$value"
}

setopt EXTENDED_GLOB

startup_identity() {
    local -A stat_fields
    zstat -LH stat_fields -- "$rc" || return 1
    print -r -- "$stat_fields[device] $stat_fields[inode] $stat_fields[mode] $stat_fields[uid] $stat_fields[gid] $stat_fields[mtime] $stat_fields[ctime]"
}

same_before() {
    local record=$1
    if [[ $(< "$record/existed") == yes ]]; then
        [[ -f $rc && ! -L $rc &&
           $(startup_identity) == "$(< "$record/identity")" ]] &&
            cmp -s -- "$rc" "$record/before"
    else
        [[ ! -e $rc && ! -L $rc ]]
    fi
}

reconcile() {
    local pending
    pending=$(get_pointer pending) || die 'cannot read pending configuration record'
    [[ -n $pending ]] || return 0
    local record=$state/$pending
    [[ $(< "$record/target") == "$rc" ]] || die "pending record belongs to a different startup file: $record"
    if [[ -f $rc && ! -L $rc ]] && cmp -s -- "$rc" "$record/after"; then
        set_pointer current "$(< "$record/next")"
    elif ! same_before "$record"; then
        die "startup file changed during an interrupted operation; compare it with backups in $record"
    fi
    set_pointer pending ''
}

begin_record() {
    record=$(mktemp -d "$state/generation.XXXXXXXX")
    print -r -- "$rc" > "$record/target"
    if [[ -f $rc && ! -L $rc ]]; then
        startup_identity > "$record/identity" || die 'cannot inspect startup file metadata'
        cp -p -- "$rc" "$record/before"
        print -r -- yes > "$record/existed"
    elif [[ ! -e $rc && ! -L $rc ]]; then
        : > "$record/before"
        print -r -- no > "$record/existed"
    else
        die "startup file changed before recording: $rc"
    fi
    print -r -- "$current" > "$record/previous"
}

read_prepared() {
    local name=$1 file=$prepared/result/$1 value
    [[ -f $file && ! -L $file ]] || die "missing preparation result: $name"
    value=$(< "$file")
    [[ -n $value && $value != *$'\n'* ]] || die "invalid preparation result: $name"
    print -r -- "$value"
}

publish() {
    local next=$1
    candidate_file=$(mktemp "${rc:h}/.devenvtools-zshrc.XXXXXXXX")
    if [[ $(< "$record/existed") == yes ]]; then
        cp -p -- "$record/before" "$candidate_file"
    fi
    cat "$record/after" > "$candidate_file"
    "$zsh_bin" -f -n "$candidate_file" || die 'candidate startup file does not parse'
    print -r -- "$next" > "$record/next"
    same_before "$record" || die "startup file changed; backup: $record/before"
    set_pointer pending "${record:t}"
    if ! same_before "$record"; then
        set_pointer pending ''
        die "startup file changed; backup: $record/before"
    fi
    mv -f -- "$candidate_file" "$rc"
    candidate_file=
    set_pointer current "$next"
    set_pointer pending ''
}

rollback() {
    [[ -n $current ]] || die 'no managed configuration to roll back'
    local last=$state/$current outcome original_size
    [[ $(< "$last/target") == "$rc" && -f $rc && ! -L $rc ]] ||
        die "the active startup file does not match the recorded target: $last"
    command -v diff3 >/dev/null || die "diff3 is required for safe rollback; backup: $last/before"
    begin_record
    strip_blocks "$record/before" "$record/unmanaged" "$record/actual"
    strip_blocks "$last/after" "$record/last.unmanaged" "$record/expected"
    strip_blocks "$last/before" "$record/old.unmanaged" "$record/restore"
    local part
    for part in boot listing; do
        cmp -s -- "$record/actual.$part" "$record/expected.$part" ||
            die "managed $part block changed; current file preserved; backup: $last/before"
    done
    original_size=$(wc -c < "$last/after")
    head -c "$original_size" "$record/before" > "$record/rollback-prefix"
    if cmp -s -- "$record/rollback-prefix" "$last/after"; then
        tail -c "+$((original_size + 1))" "$record/before" > "$record/rollback-append"
        {
            cat "$last/before"
            if [[ -s $last/before && -s $record/rollback-append ]] &&
                (( $(tail -c 1 "$last/before" | wc -l) == 0 )); then
                printf '\n'
            fi
            cat "$record/rollback-append"
        } > "$record/after"
    elif cmp -s -- "$record/last.unmanaged" "$record/old.unmanaged"; then
        restore_blocks "$record/actual.template" "$record/restore" > "$record/after"
    else
        diff3 -m "$record/before" "$last/after" "$last/before" > "$record/after" || {
            outcome=$?
            die "rollback needs manual reconciliation (diff3 exit $outcome); current file preserved; backup: $last/before"
        }
    fi
    publish "$(< "$last/previous")"
    print -r -- "Rolled back managed configuration: $rc"
    print -r -- "Backup before rollback: $record/before"
}

strip_blocks() {
    local input=$1 output=$2 prefix=$3 line part= end=
    local boot_seen=0 listing_seen=0
    : > "$output"
    : > "$prefix.boot"
    : > "$prefix.listing"
    : > "$prefix.template"
    while IFS= read -r line || [[ -n $line ]]; do
        case "$line" in
            '# >>> devenvtools terminal boot >>>')
                [[ -z $part && $boot_seen == 0 ]] || die 'duplicate or nested boot block'
                part=boot
                end='# <<< devenvtools terminal boot <<<'
                print -r -- '# devenvtools slot: boot' >> "$prefix.template"
                boot_seen=1 ;;
            '# >>> devenvtools terminal listing >>>'|'# >>> managed-zsh-module-ls-style >>>')
                [[ -z $part && $listing_seen == 0 ]] || die 'duplicate or nested listing block'
                part=listing
                if [[ $line == '# >>> managed-zsh-module-ls-style >>>' ]]; then
                    end='# <<< managed-zsh-module-ls-style <<<'
                else
                    end='# <<< devenvtools terminal listing <<<'
                fi
                print -r -- '# devenvtools slot: listing' >> "$prefix.template"
                listing_seen=1 ;;
            '# <<< devenvtools terminal boot <<<'|'# <<< devenvtools terminal listing <<<'|'# <<< managed-zsh-module-ls-style <<<')
                [[ -n $part && $line == "$end" ]] ||
                    die 'unmatched managed block marker'
                print -r -- "$line" >> "$prefix.$part"
                part=
                continue ;;
            '# devenvtools slot: boot'|'# devenvtools slot: listing')
                die 'startup file contains a reserved configuration marker' ;;
        esac
        if [[ -n $part ]]; then
            print -r -- "$line" >> "$prefix.$part"
        else
            print -r -- "$line" >> "$output"
            print -r -- "$line" >> "$prefix.template"
        fi
    done < "$input"
    [[ -z $part ]] || die 'unterminated managed block'
}

recognize_legacy_listing() {
    local open source_line close extra module_path quoted
    local -a words
    {
        IFS= read -r open && IFS= read -r source_line && IFS= read -r close ||
            die 'old listing block is incomplete'
        if IFS= read -r extra; then die 'old listing block has additional edits'; fi
    } < "$record/actual.listing"
    words=(${(z)source_line})
    (( ${#words} == 7 )) || die 'old listing block does not match the standalone installer'
    module_path=${(Q)words[3]}
    quoted=${module_path//\'/\'\\\'\'}
    [[ $open == '# >>> managed-zsh-module-ls-style >>>' &&
       $close == '# <<< managed-zsh-module-ls-style <<<' &&
       $source_line == "[[ -f '$quoted' ]] && source '$quoted'" &&
       $module_path == /* && -f $module_path && ! -L $module_path && -O $module_path ]] ||
        die 'old listing block does not match the standalone installer'
    grep -Fxq '# Managed by setup-ls-style-modular.zsh.' "$module_path" ||
        die "old listing module could not be identified: $module_path"
    print -r -- "Migrating standalone listing module: $module_path"
}

restore_blocks() {
    local input=$1 prefix=$2 line
    while IFS= read -r line; do
        case "$line" in
            '# devenvtools slot: boot') cat "$prefix.boot" ;;
            '# devenvtools slot: listing') cat "$prefix.listing" ;;
            *) print -r -- "$line" ;;
        esac
    done < "$input"
}

scan_unmanaged() {
    local line line_number=0 declared
    omz_source_line=0
    theme_line=0
    listing_line=0
    while IFS= read -r line; do
        (( ++line_number ))
        if [[ $line == '# devenvtools slot: listing' ]]; then
            listing_line=$line_number
            continue
        fi
        if [[ $line == *'managed-zsh-module-ls-style '* ]]; then
            die 'existing standalone listing block requires explicit migration'
        fi
        [[ ${line##[[:space:]]#} == '#'* ]] && continue
        if [[ $line =~ '(^|[ ;])return([ ;]|$)' ]]; then
            die "early return in startup file requires manual review (line $line_number)"
        fi
        if [[ $line == *oh-my-zsh.sh* ]]; then
            case "$line" in
                'source "$ZSH/oh-my-zsh.sh"'|'source $ZSH/oh-my-zsh.sh'|'. "$ZSH/oh-my-zsh.sh"') ;;
                *) die "unknown Oh My Zsh load statement at line $line_number" ;;
            esac
            (( omz_source_line == 0 )) || die 'multiple Oh My Zsh load statements'
            omz_source_line=$line_number
        fi
        if [[ $line == ZSH_THEME=* || $line == 'export ZSH_THEME='* ]]; then
            if [[ $theme_selection == FHCompact ]]; then
                declared=${line#*=}
                (( theme_line == 0 )) &&
                    [[ $declared == [a-zA-Z0-9/_-]# || $declared == \"[a-zA-Z0-9/_-]#\" ||
                       $declared == \'[a-zA-Z0-9/_-]#\' ]] ||
                    die 'existing theme selection is not a single literal assignment'
            fi
            theme_line=$line_number
        elif [[ $theme_selection == FHCompact && $line == *ZSH_THEME=* ]]; then
            die 'dynamic theme assignment requires manual review'
        fi
        if [[ $line == ZSH_CUSTOM=* || $line == 'export ZSH_CUSTOM='* ]]; then
            declared=${line#*=}
            case "$declared" in
                "$custom_dir"|"${(qq)custom_dir}"|\""$custom_dir"\") ;;
                *) die 'existing ZSH_CUSTOM is not the resolved directory; pass --custom-dir or resolve the assignment' ;;
            esac
        fi
        if [[ $line == ZSH=* || $line == 'export ZSH='* ]]; then
            declared=${line#*=}
            case "$declared" in
                "$omz_dir"|"${(qq)omz_dir}"|\""$omz_dir"\"|'$HOME/.oh-my-zsh'|'"$HOME/.oh-my-zsh"')
                    if [[ $declared == *'HOME/'* && $omz_dir != "$HOME/.oh-my-zsh" ]]; then
                        die 'existing ZSH path is different from the prepared installation'
                    fi ;;
                *) die 'existing ZSH path is ambiguous; pass --omz-dir or resolve the assignment' ;;
            esac
        fi
    done < "$record/actual.template"
    if (( theme_line != 0 && omz_source_line != 0 && theme_line > omz_source_line )); then
        die 'theme is assigned after Oh My Zsh initialization'
    fi
    if (( listing_line != 0 && omz_source_line != 0 && listing_line < omz_source_line )); then
        die 'existing listing block precedes Oh My Zsh; move the old block after initialization before migrating'
    fi
}

emit_boot() {
    print -r -- '# >>> devenvtools terminal boot >>>'
    print -r -- "export ZSH=${(qq)omz_dir}"
    print -r -- "export ZSH_CUSTOM=${(qq)custom_dir}"
    print -r -- "DEVENVTOOLS_FHCOMPACT=${(qq)theme}"
    print -r -- '# <<< devenvtools terminal boot <<<'
}

emit_listing() {
    print -r -- '# >>> devenvtools terminal listing >>>'
    print -r -- "source ${(qq)list_module}"
    print -r -- '# <<< devenvtools terminal listing <<<'
}

emit_candidate() {
    local line n=0 listing_written=no
    while IFS= read -r line; do
        (( ++n ))
        case "$line" in
            '# devenvtools slot: boot') continue ;;
            '# devenvtools slot: listing')
                if (( omz_source_line == 0 )); then
                    continue
                fi
                emit_listing
                listing_written=yes
                continue ;;
        esac
        if (( n == omz_source_line )); then
            if (( theme_line == 0 && has_theme == yes )); then
                print -r -- 'ZSH_THEME="FHCompact"'
            fi
            emit_boot
        fi
        if (( n == theme_line )) && [[ $theme_selection == FHCompact ]]; then
            print -r -- 'ZSH_THEME="FHCompact"'
        else
            print -r -- "$line"
        fi
    done < "$record/actual.template"
    if (( omz_source_line == 0 )); then
        if (( theme_line == 0 )) && [[ $has_theme == yes ]]; then
            print -r -- 'ZSH_THEME="FHCompact"'
        fi
        emit_boot
        print -r -- 'source "$ZSH/oh-my-zsh.sh"'
    fi
    if [[ $listing_written == no ]]; then
        emit_listing
    fi
    return 0
}

legacy_theme_target() {
    local slot=$1 expected=$2 resolved checkout origin checksum
    [[ -L $slot && -f $slot ]] || return 1
    resolved=${slot:A}
    [[ $resolved == */themes/FHCompact.zsh-theme ]] || return 1
    if ! cmp -s -- "$resolved" "$expected"; then
        if command -v sha256sum >/dev/null; then
            checksum=$(sha256sum < "$resolved") || return 1
        elif command -v shasum >/dev/null; then
            checksum=$(shasum -a 256 < "$resolved") || return 1
        else
            return 1
        fi
        [[ ${checksum%% *} == 4847a6526396ad601bf42a408f4d071865c5acbaac87a6eff96b302e4cd54185 ]] || return 1
    fi
    checkout=${resolved:h:h}
    origin=$(git -C "$checkout" config --get remote.origin.url) || return 1
    case "$origin" in
        https://github.com/farmerhunter/devenvtools|https://github.com/farmerhunter/devenvtools.git|git@github.com:farmerhunter/devenvtools.git|ssh://git@github.com/farmerhunter/devenvtools.git)
            print -r -- "$resolved" ;;
        *) return 1 ;;
    esac
}

publish_theme_file() {
    local source_file=$1 destination_file=$2
    command -v link >/dev/null || die 'link is required for atomic theme installation'
    asset_file=$(mktemp "${destination_file:h}/.devenvtools-theme.XXXXXXXX")
    cat "$source_file" > "$asset_file" && cmp -s -- "$source_file" "$asset_file" &&
        "$zsh_bin" -f -n "$asset_file" || die "cannot stage theme file: $destination_file"
    link "$asset_file" "$destination_file" || die "cannot publish theme file without replacing: $destination_file"
    rm -f -- "$asset_file"
    asset_file=
}

install_theme_bridge() {
    local slot=$1 shim=$2 legacy_source=$3 previous_link=$4 legacy_slot=$5
    local legacy_archive=$state/legacy-FHCompact.zsh-theme
    mkdir -p -- "${slot:h}"
    if [[ -z $legacy_source ]]; then
        publish_theme_file "$shim" "$slot"
        return
    fi
    if [[ -e $legacy_archive || -L $legacy_archive ]]; then
        [[ -f $legacy_archive && ! -L $legacy_archive ]] &&
            cmp -s -- "$legacy_source" "$legacy_archive" ||
            die 'existing legacy theme archive does not match'
    else
        publish_theme_file "$legacy_source" "$legacy_archive"
    fi
    [[ -L $legacy_slot && $(readlink "$legacy_slot") == "$previous_link" && -f $legacy_slot ]] &&
        cmp -s -- "$legacy_slot" "$legacy_archive" || die 'legacy theme changed during migration'
    publish_theme_file "$shim" "$slot"
    print -r -- "Migrated the checkout theme without replacing its link; archived content in $legacy_archive"
}

apply_configuration() {
    local listing prepared_zsh staged_omz renderer theme list_module has_theme=no
    local theme_slot theme_shim shadow mode staged_location
    local legacy_source='' previous_link=''
    local -a render_flags
    [[ $(read_prepared format) == terminal-setup-preparation-v1 &&
       $(read_prepared status) == ready && $(read_prepared release) == "$release" ]] ||
        die 'preparation did not produce a ready result for this release'
    prepared_zsh=$(read_prepared zsh.path) || die 'cannot read prepared zsh path'
    [[ $prepared_zsh == /* && ${prepared_zsh:A} == ${zsh_bin:A} ]] ||
        die 'preparation selected a different zsh'
    listing=$(read_prepared listing) || die 'cannot read listing mode'
    case "$listing" in
        eza) [[ $(read_prepared eza.path) == "$(command -v eza)" ]] || die 'prepared eza is unavailable' ;;
        system-ls) render_flags+=(--use-system-ls) ;;
        *) die 'unknown listing mode' ;;
    esac
    if [[ $icons != icons ]]; then render_flags+=(--no-icons); fi
    mode=$(read_prepared omz.state) || die 'cannot read Oh My Zsh preparation state'
    staged_omz=$(read_prepared omz.path) || die 'cannot read prepared Oh My Zsh path'
    [[ $staged_omz == /* && -f $staged_omz/oh-my-zsh.sh ]] || die 'missing prepared Oh My Zsh assets'
    case "$mode" in
        reused) omz_dir=$staged_omz ;;
        staged)
            [[ $staged_omz == "$prepared/assets/oh-my-zsh" ]] || die 'unexpected staged Oh My Zsh location'
            omz_dir=$state/oh-my-zsh ;;
        *) die 'unknown Oh My Zsh preparation state' ;;
    esac
    custom_dir=${custom_dir:-"$omz_dir/custom"}
    [[ $custom_dir == /* ]] || die 'custom theme location must be absolute'
    renderer=$prepared/assets/setup-ls-style-modular.zsh
    [[ -f $renderer && -s $renderer && ! -L $renderer &&
      -f $prepared/assets/themes/FHCompact.zsh-theme && -s $prepared/assets/themes/FHCompact.zsh-theme &&
      ! -L $prepared/assets/themes/FHCompact.zsh-theme ]] || die 'prepared release assets are missing'
    begin_record
    strip_blocks "$record/before" "$record/unmanaged" "$record/actual"
    if [[ -n $current ]]; then
        local previous=$state/$current
        [[ $(< "$previous/target") == "$rc" ]] || die 'the previous transaction used a different startup file'
        strip_blocks "$previous/after" "$record/expected.unmanaged" "$record/expected"
        for part in boot listing; do
            cmp -s -- "$record/actual.$part" "$record/expected.$part" ||
                die "managed $part block changed; inspect backup: $previous/before"
        done
    else
        [[ ! -s $record/actual.boot ]] || die 'found a managed boot block without its transaction record'
        if [[ -s $record/actual.listing ]]; then
            recognize_legacy_listing
        fi
    fi
    scan_unmanaged
    if [[ $mode == reused && $omz_source_line == 0 && -e $rc && -s $rc && -z $current ]]; then
        die 'existing startup file has no recognized Oh My Zsh load statement'
    fi
    theme=$record/FHCompact.zsh-theme
    list_module=$record/ls-style.zsh
    cp -- "$prepared/assets/themes/FHCompact.zsh-theme" "$theme"
    "$zsh_bin" -f "$renderer" --render-module "${render_flags[@]}" > "$list_module"
    [[ -s $list_module ]] && "$zsh_bin" -f -n "$list_module" || die 'invalid rendered listing module'
    print -r -- "$release" > "$record/release"
    if [[ -n $current && -f $previous/release && $(< "$previous/release") == "$release" ]]; then
        local old_theme old_listing
        old_theme=$(< "$previous/theme.path")
        old_listing=$(< "$previous/listing.path")
        if [[ $old_theme == "$state"/generation.*/FHCompact.zsh-theme &&
              $old_listing == "$state"/generation.*/ls-style.zsh ]] &&
            cmp -s -- "$theme" "$old_theme" && cmp -s -- "$list_module" "$old_listing"; then
            theme=$old_theme
            list_module=$old_listing
        fi
    fi
    print -r -- "$theme" > "$record/theme.path"
    print -r -- "$list_module" > "$record/listing.path"
    theme_slot=$custom_dir/themes/FHCompact.zsh-theme
    local legacy_slot=$theme_slot
    shadow=$custom_dir/FHCompact.zsh-theme
    theme_shim=$record/theme-loader
    cat > "$theme_shim" <<'DEVENVTOOLS_THEME'
# Managed by devenvtools terminal setup.
if [[ -n ${DEVENVTOOLS_FHCOMPACT-} && -f $DEVENVTOOLS_FHCOMPACT ]]; then
    source "$DEVENVTOOLS_FHCOMPACT"
DEVENVTOOLS_THEME
    local legacy_archive=$state/legacy-FHCompact.zsh-theme
    print -r -- "elif [[ -f ${(qq)legacy_slot} && -L ${(qq)legacy_slot} ]]; then" >> "$theme_shim"
    print -r -- "    source ${(qq)legacy_slot}" >> "$theme_shim"
    print -r -- "elif [[ -f ${(qq)legacy_archive} ]]; then" >> "$theme_shim"
    print -r -- "    source ${(qq)legacy_archive}" >> "$theme_shim"
    print -r -- 'fi' >> "$theme_shim"
    if [[ ! -e $shadow && ! -L $shadow && -L $theme_slot ]]; then
        legacy_source=$(legacy_theme_target "$theme_slot" "$theme") || legacy_source=''
        if [[ -n $legacy_source ]]; then previous_link=$(readlink "$theme_slot"); fi
    fi
    if [[ -f $shadow && ! -L $shadow ]] && cmp -s -- "$shadow" "$theme_shim"; then
        theme_slot=$shadow
        has_theme=yes
    elif [[ -n $legacy_source ]]; then
        theme_slot=$shadow
        has_theme=yes
    elif [[ -e $shadow || -L $shadow || -L $theme_slot ||
          ( -e $theme_slot && ! -f $theme_slot ) ]] ||
        { [[ -f $theme_slot ]] && ! cmp -s -- "$theme_slot" "$theme_shim"; }; then
        if (( theme_line == 0 )) || [[ $theme_selection == FHCompact ]]; then
            die "existing theme conflicts with FHCompact: $theme_slot or $shadow"
        fi
        print -r -- 'Retaining the existing theme files and selection.'
    else
        has_theme=yes
    fi
    if [[ $mode == staged ]]; then
        [[ ! -e $omz_dir && ! -L $omz_dir ]] || die "cannot replace existing Oh My Zsh: $omz_dir"
        staged_location=$record/oh-my-zsh
        cp -R -- "$staged_omz" "$staged_location"
        mv -- "$staged_location" "$omz_dir"
    fi
    if [[ $has_theme == yes && ! -e $theme_slot ]]; then
        install_theme_bridge "$theme_slot" "$theme_shim" "$legacy_source" "$previous_link" "$legacy_slot"
    fi
    emit_candidate > "$record/after"
    if [[ -n $current ]] && cmp -s -- "$record/before" "$record/after"; then
        rm -rf -- "$record"
        print -r -- "Configuration already current: $rc"
        print -r -- "Managed resources: $state/$current"
        print -r -- "Backup before change: $state/$current/before"
        return 0
    fi
    publish "${record:t}"
    print -r -- "Configured startup file: $rc"
    print -r -- "Managed resources: $record"
    print -r -- "Backup before change: $record/before"
    print -r -- "Listing mode: $listing"
    print -r -- "Start a new Zsh session using $zsh_bin -il to check the configuration."
    print -r -- 'To roll back from a working shell, rerun this release with --rollback.'
}

zsh_bin=$(command -v zsh) || die 'zsh not found'
reconcile
current=$(get_pointer current) || die 'cannot read current configuration record'
case "$operation" in
    apply) apply_configuration ;;
    rollback) rollback ;;
    *) die 'unknown configuration operation' ;;
esac
