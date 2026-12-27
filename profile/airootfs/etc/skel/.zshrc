# Pyrite — user shell configuration.
#
# The console session is the primary interface, so the shell is kept
# minimal and fast.

# Coloured output.
autoload -U colors && colors

# Prompt: user@host, current directory, and the git branch when there
# is one.
# git_prompt_info comes from the git prompt helpers; define a harmless
# fallback so the prompt never shows the raw function name.
if ! (( $+functions[git_prompt_info] )); then
  git_prompt_info() { }
fi
PROMPT='%F{cyan}%n@%m%f %F{yellow}%~%f${$(git_prompt_info 2>/dev/null)}%# '

# Command history.
HISTFILE=~/.zsh_history
HISTSIZE=10000
SAVEHIST=10000

# Completion.
autoload -Uz compinit && compinit -d ~/.zcompdump
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'

# Use the less pager with the mouse enabled.
export LESS='-R -F -X -i'

# Colour support for common tools.
alias ls='ls --color=auto'
alias ll='ls -lah --color=auto'
alias grep='grep --color=auto'
alias diff='diff --color=auto'

# Pyrite helpers.
alias pyrite-install='sudo /usr/local/bin/pyrite-install'
alias pyrite-gpu='pyrite-gpu-setup'
alias pyrite-pad='pyrite-controller-setup'
