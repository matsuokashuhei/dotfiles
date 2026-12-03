# 1. マシン固有設定（MISE_ENV など）
[[ -f ~/.zshrc.local ]] && source ~/.zshrc.local

# 2. mise の有効化（fzf などを mise 管理にする場合は fzf --zsh より前に置く）
eval "$(mise activate zsh)"

# 3. 補完（fpath & compinit）
fpath=(
  /opt/homebrew/share/zsh-completions
  ~/.docker/completions
  $fpath
)
autoload -Uz compinit && compinit

# 4. シェル統合（キーバインド・プロンプト）
command -v fzf >/dev/null 2>&1 && source <(fzf --zsh)
command -v starship >/dev/null 2>&1 && eval "$(starship init zsh)"
