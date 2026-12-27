# Pyrite — login shell configuration.
#
# The session scripts are started by the display manager, so the
# environment is kept minimal here.

export EDITOR="${EDITOR:-nano}"
export VISUAL="$EDITOR"
export PAGER=less
export LESS='-R -F -X -i'
