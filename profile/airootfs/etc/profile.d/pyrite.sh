# Pyrite — shell profile additions.
#
# Adds the Pyrite helper scripts to the PATH and sets a few shell
# defaults that are useful on a console gaming system.

export PATH="/usr/local/bin:${PATH}"

# Less history, more useful for a system that is rebooted often.
export HISTSIZE=1000
export HISTFILESIZE=2000

# Do not use an external pager for git.
export GIT_PAGER=cat

# The CachyOS tools and the AUR helper are in the PATH already, but the
# local offline repository tooling lives here.
export PYRITE_ROOT="/usr/local/share/pyrite"
