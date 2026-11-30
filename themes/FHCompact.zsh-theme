zmodload zsh/datetime
fhcompact_path_ellipsis='...'
fhcompact_prompt_symbol='>'
if zmodload zsh/langinfo 2>/dev/null && [[ ${(L)langinfo[CODESET]} == utf-8 ]]; then
    fhcompact_path_ellipsis=$'\u2026'
    fhcompact_prompt_symbol=$'\u26a1'
fi

function fhcompact_start_timer() {
  fhcompact_command_started=$EPOCHREALTIME
}

function fhcompact_print_context() {
  local branch branch_label='' ssh_prefix='' branch_prompt='' duration_label=''
  local root directory relative label first_line
  local -a components

  if [[ -n ${fhcompact_command_started-} ]]; then
    local -F elapsed=$(( EPOCHREALTIME - fhcompact_command_started ))
    unset fhcompact_command_started
    if (( elapsed > 5 )); then
      printf -v duration_label ' %.1fs' "$elapsed"
    fi
  fi

  if [[ -n ${SSH_CONNECTION-} ]]; then
    ssh_prefix=${(%):-%n@%m }
  fi
  if branch=$(git_current_branch) && [[ -n "$branch" ]]; then
    if [[ -n $(GIT_OPTIONAL_LOCKS=0 command git status --porcelain=v1 --untracked-files=normal 2>/dev/null) ]]; then
      branch+='*'
    fi
    branch_label=" (${(V)branch})"
  fi

  if root=$(command git rev-parse --show-toplevel 2>/dev/null); then
    directory=${PWD:P}
    case "$directory" in
      "$root") label=${root:t} ;;
      "$root"/*)
        relative=${directory#"$root"/}
        label="${root:t}/$relative"
        first_line="$ssh_prefix${(V)label}$branch_label$duration_label"
        if (( COLUMNS > 0 && ${(m)#first_line} > COLUMNS )); then
          components=("${(@s:/:)relative}")
          if (( ${#components} > 2 )); then
            label="${root:t}/$fhcompact_path_ellipsis/${components[-2]}/${components[-1]}"
          fi
        fi
        ;;
    esac
  fi

  if [[ -n "$label" ]]; then
    label=${(V)label}
    label=${label//\%/%%}
  else
    label='%~'
  fi

  if [[ -n "$branch_label" ]]; then
    branch_prompt="%F{yellow}${branch_label//\%/%%}%f"
  fi
  first_line="${ssh_prefix//\%/%%}%F{green}$label%f$branch_prompt$duration_label"
  print -r -- "${(%)first_line}"
}

# Keep the context line outside ZLE so it is not redrawn on resize.
autoload -Uz add-zsh-hook
add-zsh-hook preexec fhcompact_start_timer
add-zsh-hook precmd fhcompact_print_context
PROMPT="%(?,%F{green},%F{red})$fhcompact_prompt_symbol%f "
unset fhcompact_prompt_symbol
