# Make fzf's own Ctrl-T (paste a path) and Alt-C (cd into a directory)
# widgets search Japanese names by romaji, without replacing them: the
# candidate list is piped through `kanaq annotate`, which appends a romaji
# reading column, and fzf is told to search that column, show it dimmed, and
# hand back only the original path. fzf keeps listing and searching at the
# same time, as it normally does.
#
# Install:
#   1. Make sure `fzf` (0.60 or later, for --accept-nth) and `kanaq` are on
#      $PATH (or set KANAQ_BIN to kanaq's absolute path).
#   2. In .zshrc, after fzf's shell integration (`source <(fzf --zsh)`):
#        source /path/to/kanaq-fzf.zsh
#
# The candidates come from FZF_CTRL_T_COMMAND / FZF_ALT_C_COMMAND. Set them
# before sourcing this file to use your own listing (e.g. fd); it gets piped
# through `kanaq annotate` either way. Left unset, `find` lists everything
# under $PWD except .git and node_modules. Set to an empty string, the
# widget stays disabled, as fzf itself does.
#
# Matching is fzf's own fuzzy matching on the reading: more stray hits than
# `kanaq filter` (used by kanaq-cd), and only Hepburn spellings match (shi,
# not si). See docs/new_function_design_ja.md.

() {
    (( ${+_kanaq_fzf_loaded} )) && return
    typeset -g _kanaq_fzf_loaded=1

    local annotate="${(qq)${KANAQ_BIN:-kanaq}} annotate"
    local opts="--delimiter '\t' --nth 2 --accept-nth 1 --color nth:dim"
    local prune="find . -mindepth 1 \\( -name .git -o -name node_modules \\) -prune -o"
    local strip="sed 's|^\\./||'"

    # Unset means "use the default"; an empty string means "disabled".
    if [[ ${FZF_CTRL_T_COMMAND-unset} != "" ]]; then
        typeset -g FZF_CTRL_T_COMMAND="${FZF_CTRL_T_COMMAND:-$prune -print 2>/dev/null | $strip} | $annotate"
        typeset -g FZF_CTRL_T_OPTS="${FZF_CTRL_T_OPTS-} $opts"
    fi
    if [[ ${FZF_ALT_C_COMMAND-unset} != "" ]]; then
        typeset -g FZF_ALT_C_COMMAND="${FZF_ALT_C_COMMAND:-$prune -type d -print 2>/dev/null | $strip} | $annotate"
        typeset -g FZF_ALT_C_OPTS="${FZF_ALT_C_OPTS-} $opts"
    fi
}
