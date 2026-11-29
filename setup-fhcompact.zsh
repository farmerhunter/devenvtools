#!/usr/bin/env zsh

usage() {
  print -r -- 'Usage: ./setup-fhcompact.zsh [--help]
Link FHCompact from this checkout into the Oh My Zsh custom themes directory.
Set ZSH_CUSTOM or ZSH to use your current Oh My Zsh paths.
In .zshrc, set ZSH_THEME="FHCompact" before loading oh-my-zsh.sh.'
}

if (( $# )); then
  if [[ $# == 1 && $1 == --help ]]; then
    usage
    exit 0
  fi
  usage >&2
  exit 2
fi

theme_name=FHCompact.zsh-theme
theme_source="${0:A:h}/themes/$theme_name"
custom_dir="${ZSH_CUSTOM:-${ZSH:-$HOME/.oh-my-zsh}/custom}"
themes_dir="$custom_dir/themes"
target="$themes_dir/$theme_name"

[[ -f $theme_source ]] || { print -ru2 -- "Missing repository theme: $theme_source"; exit 1; }

# Oh My Zsh searches the custom root before its themes directory.
if [[ -f "$custom_dir/$theme_name" ]]; then
  print -ru2 -- "Oh My Zsh would load this theme first: $custom_dir/$theme_name"
  exit 1
fi

if [[ ! -e $target && ! -L $target ]]; then
  mkdir -p -- "$themes_dir" || exit 1
  # Naming the parent directory keeps ln from writing inside a same-named directory.
  ln -s -- "$theme_source" "$themes_dir/"
fi

# Another invocation may already have created the same link.
if [[ -L $target && ${target:A} == "$theme_source" ]]; then
  print -r -- "FHCompact ready: $target -> $theme_source"
  exit 0
fi

if [[ -e $target || -L $target ]]; then
  print -ru2 -- "Theme path is occupied: $target"
fi
exit 1
