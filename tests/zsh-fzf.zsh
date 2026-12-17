#!/usr/bin/env zsh
#
# End-to-end test for shell/zsh/kanaq-fzf.zsh (fzf's Ctrl-T / Alt-C fed
# through `kanaq annotate`) and shell/zsh/kanaq-z.zsh (zoxide-style jumps).
#
# Usage (from anywhere):
#   cargo build --release -p kanaq
#   zsh tests/zsh-fzf.zsh
#
# KANAQ_BIN overrides the binary under test (default: target/release/ in
# this repository). The test is hermetic: it runs against a fixture tree,
# uses its own HOME (so the dictionary is never read; kana still has
# readings), and stands in a fake zoxide that prints a fixed list. fzf runs
# in a pty, as the widgets need a terminal, and picks the top match by
# itself via `--bind load:accept`.
#
# Japanese text is written as \u escapes to keep this file ASCII-only (see
# AGENTS.md).

emulate -L zsh
setopt err_return no_unset pipe_fail

zmodload zsh/zpty || { print -u2 "zsh/zpty is required"; exit 1 }

repo=${0:A:h:h}
kanaq_bin=${KANAQ_BIN:-$repo/target/release/kanaq}
if [[ ! -x $kanaq_bin ]]; then
    print -u2 "binary not found at $kanaq_bin"
    print -u2 "build first: cargo build --release -p kanaq"
    exit 1
fi
command -v fzf >/dev/null || { print -u2 "fzf is required"; exit 1 }

keihi=$'\u3051\u3044\u3072'         # hiragana "keihi"
jimusho=$'\u3058\u3080\u3057\u3087' # hiragana "jimusho"

work=$(mktemp -d)
cleanup() {
    zpty -d kanaq_fzf_test 2>/dev/null || true
    [[ -n $work && -d $work ]] && rm -rf -- "$work"
}
trap cleanup EXIT INT TERM

# --- Fixture --------------------------------------------------------------

tree=$work/tree
mkdir -p "$tree/$keihi/old" "$tree/$jimusho" "$tree/docs" "$tree/.git/refs"
touch "$tree/$keihi/memo.txt" "$tree/.git/HEAD"

# A fake zoxide: `query --list --exclude <dir>` prints the fixture's
# directories, most frecent first, leaving out <dir>.
mkdir -p "$work/bin"
zoxide_list=$work/zoxide-list
print -rl -- "$tree/$keihi/old" "$tree/$jimusho" "$tree/$keihi" "$tree/docs" > "$zoxide_list"
print -r -- "#!/bin/sh
exclude=
while [ \$# -gt 0 ]; do
    [ \"\$1\" = --exclude ] && { exclude=\$2; shift; }
    shift
done
grep -vxF \"\$exclude\" ${(q)zoxide_list}" > "$work/bin/zoxide"
chmod +x "$work/bin/zoxide"

out=$work/out

# --- Driver ---------------------------------------------------------------

# Run a zsh script in a pty, from the fixture tree, and print what it wrote
# to $out. Runs an interactive shell (-i) so `fzf --zsh` defines its widget
# functions; the script itself loads fzf's integration and the file under
# test.
run() {
    local script=$1 i
    : > "$out"
    zpty -b kanaq_fzf_test \
        "HOME=${(q)work} KANAQ_BIN=${(q)kanaq_bin} KANAQ_ZOXIDE_BIN=${(q)work}/bin/zoxide" \
        "zsh -f -i -c ${(q)script}"
    # Wait (up to 10s) for it to finish, reading its output so it never
    # blocks on a full pty.
    for (( i = 0; i < 100; i++ )); do
        zpty -r -t kanaq_fzf_test chunk 2>/dev/null || true
        zpty -t kanaq_fzf_test 2>/dev/null || break
        sleep 0.1
    done
    zpty -d kanaq_fzf_test 2>/dev/null || true
    print -r -- "$(<$out)"
}

# What fzf's Ctrl-T pastes for a query typed into fzf ($2 optionally sets
# things up before kanaq-fzf.zsh is sourced).
ctrl_t() {
    run "cd ${(q)tree}; source <(fzf --zsh); ${2-}
        source ${(q)repo}/shell/zsh/kanaq-fzf.zsh
        FZF_DEFAULT_OPTS='--query ${1} --bind load:accept' __fzf_select > ${(q)out}"
}

# The directory fzf's Alt-C would cd into. fzf-cd-widget only runs inside
# zle, so this runs fzf the way the widget does.
alt_c() {
    run "cd ${(q)tree}; source <(fzf --zsh); ${2-}
        source ${(q)repo}/shell/zsh/kanaq-fzf.zsh
        FZF_DEFAULT_COMMAND=\$FZF_ALT_C_COMMAND \\
        FZF_DEFAULT_OPTS=\"\$FZF_ALT_C_OPTS --query ${1} --bind load:accept\" \\
        fzf < /dev/tty > ${(q)out}"
}

# Where kanaq-z or kanaq-zi ends up, relative to the fixture tree.
z() {
    local cmd=$1; shift
    run "cd ${(q)tree}; source ${(q)repo}/shell/zsh/kanaq-z.zsh
        FZF_DEFAULT_OPTS='--bind load:accept' $cmd ${(j: :)${(q)@}}
        print -r -- \${PWD#${(q)tree}} > ${(q)out}"
}

failures=0
total=0
check() {
    local label=$1 actual=$2 expected=$3
    (( total++ )) || true
    if [[ $actual == "$expected" ]]; then
        print -r -- "ok   $label -> $actual"
    else
        print -r -- "FAIL $label -> $actual (expected: $expected)"
        (( failures++ )) || true
    fi
}

# --- Cases ----------------------------------------------------------------

# Ctrl-T finds files by the reading of their folder, and pastes the path.
check 'ctrl-t khmemo' "$(ctrl_t khmemo)" "$keihi/memo.txt "
# .git is never listed.
check 'ctrl-t HEAD' "$(ctrl_t HEAD)" ''
# Alt-C lists directories only.
check 'alt-c jimu' "$(alt_c jimu)" "$jimusho"
check 'alt-c memo' "$(alt_c memo)" ''
# A listing of one's own is piped through kanaq annotate too.
check 'alt-c own command' \
    "$(alt_c keihi "FZF_ALT_C_COMMAND='printf %s\\\\n mine/$keihi'")" "mine/$keihi"
# An empty command keeps the widget disabled, as fzf itself does.
check 'ctrl-t disabled' "$(zsh -f -c "FZF_CTRL_T_COMMAND=
    source ${(q)repo}/shell/zsh/kanaq-fzf.zsh; print -r -- \"[\$FZF_CTRL_T_COMMAND]\"")" '[]'

# kanaq-z: the last word must match the last component, so the busier
# keihi/old loses to keihi.
check 'z keihi' "$(z kanaq-z keihi)" "/$keihi"
check 'z keihi old' "$(z kanaq-z keihi old)" "/$keihi/old"
# Words match as contiguous substrings only: "khi" is not "keihi".
check 'z khi' "$(z kanaq-z khi)" ''
# An existing path is a plain cd.
check 'z docs' "$(z kanaq-z docs)" '/docs'
# kanaq-zi ranks by match quality, then by frecency.
check 'zi jimu' "$(z kanaq-zi jimu)" "/$jimusho"
check 'zi' "$(z kanaq-zi)" "/$keihi/old"

print -r -- "$(( total - failures )) passed, $failures failed"
(( failures == 0 ))
