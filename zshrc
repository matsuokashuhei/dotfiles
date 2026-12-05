[[ -f ~/.zshrc.local ]] && source ~/.zshrc.local

eval "$(mise activate zsh)"

fpath=(
  $HOMEBREW_PREFIX/share/zsh-completions
  ~/.docker/completions
  $fpath
)
autoload -Uz compinit && compinit

command -v fzf >/dev/null 2>&1 && source <(fzf --zsh)
command -v starship >/dev/null 2>&1 && eval "$(starship init zsh)"
