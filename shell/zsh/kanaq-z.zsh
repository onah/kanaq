# zoxide-style directory jumps that search Japanese names by romaji. zoxide
# still keeps the database (its shell hook records every cd); these
# functions only change how a directory is picked from it: the list from
# `zoxide query --list` (most frecent first) is piped through
# `kanaq annotate`, and fzf searches the romaji reading column.
#
#   kanaq-z [query...]   jump to the most frecent directory matching query
#   kanaq-zi [query...]  pick one in fzf (with query, a single match is
#                        taken without opening fzf)
#
# Install:
#   1. Make sure `zoxide`, `fzf` (0.60 or later) and `kanaq` are on $PATH (or
#      set KANAQ_BIN / KANAQ_ZOXIDE_BIN to their absolute paths).
#   2. In .zshrc, after `eval "$(zoxide init zsh)"`:
#        source /path/to/kanaq-z.zsh
#        alias z=kanaq-z zi=kanaq-zi
#      (zoxide's own `z` / `zi` stay reachable as `__zoxide_z` /
#      `__zoxide_zi`; or init zoxide with `--cmd` to give them other names.)
#
# kanaq-z cannot show what it picked before jumping, so it matches each
# query word as a contiguous substring of the reading (fzf's --exact), not
# fuzzily, and like zoxide requires the last word to match the last path
# component. kanaq-zi keeps fzf's fuzzy matching, ranks by match quality, and
# breaks ties by frecency.

# Check the tools once, before piping: a missing one would otherwise just
# look like an empty list.
_kanaq_z_check() {
    local cmd
    for cmd in ${KANAQ_ZOXIDE_BIN:-zoxide} ${KANAQ_BIN:-kanaq} fzf; do
        if ! command -v -- $cmd >/dev/null 2>&1; then
            print -u2 -r -- "kanaq-z: $cmd not found on \$PATH (see shell/zsh/kanaq-z.zsh)"
            return 1
        fi
    done
}

# zoxide's directories, most frecent first, with their reading column. Like
# zoxide, never offers the directory we are already in.
_kanaq_z_list() {
    ${KANAQ_ZOXIDE_BIN:-zoxide} query --list --exclude "$PWD" | ${KANAQ_BIN:-kanaq} annotate
}

kanaq-z() {
    # No query goes home, and `-` or an existing path is a plain cd, as with
    # zoxide's own `z`.
    if (( $# == 0 )); then
        builtin cd -- ~
        return
    fi
    if (( $# == 1 )) && [[ $1 == - ]]; then
        builtin cd -
        return
    fi
    if (( $# == 1 )) && [[ -d $1 ]]; then
        builtin cd -- "$1"
        return
    fi

    _kanaq_z_check || return
    # As in zoxide, the last word must also match the last path component
    # (so `kanaq-z keihi` lands in .../keihi, not in a busier .../keihi/old).
    local -a words=(${=*})
    local last=${(L)words[-1]} line reading dir
    dir=$(_kanaq_z_list |
        fzf --filter "$*" --exact --no-sort --delimiter '\t' --nth 2 |
        while IFS= read -r line; do
            reading=${line#*$'\t'}
            if [[ ${(L)reading:t} == *"$last"* ]]; then
                print -r -- "${line%%$'\t'*}"
                break
            fi
        done)
    if [[ -z $dir ]]; then
        print -u2 -r -- "kanaq-z: no match found"
        return 1
    fi
    builtin cd -- "$dir"
}

kanaq-zi() {
    _kanaq_z_check || return
    local dir
    dir=$(_kanaq_z_list |
        fzf --query "$*" --select-1 --exit-0 --scheme path --tiebreak index \
            --height 40% --reverse --prompt 'zi> ' \
            --delimiter '\t' --nth 2 --accept-nth 1 --color nth:dim) || return
    [[ -n $dir ]] && builtin cd -- "$dir"
}
