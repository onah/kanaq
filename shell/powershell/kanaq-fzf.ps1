# fzf's Ctrl-T (insert a path) and Alt-C (cd into a directory) for
# PowerShell, searching Japanese names by romaji: the paths listed by
# `kanaq walk` are piped through `kanaq annotate`, which appends a romaji
# reading column, and fzf searches that column, shows it dimmed, and hands
# back only the original path. fzf lists and searches at the same time, as
# it normally does. See kanaq-fzf.zsh for the same thing in zsh.
#
# Install:
#   1. Make sure `fzf` (0.60 or later, for --accept-nth) and `kanaq` are on
#      $env:PATH (or set $env:KANAQ_BIN to kanaq's absolute path).
#   2. Dot-source this file from your $PROFILE and bind the keys:
#        . /path/to/kanaq-fzf.ps1
#        Set-KanaqFzfKeyHandler
#      (Ctrl+t and Alt+c; kanaq-cd.ps1 suggests Alt+c too, so pick one.)
#
# The functions also work on their own: Invoke-KanaqFzfFile prints the
# picked paths, Invoke-KanaqFzfCd changes into the picked directory.
#
# Set $env:FZF_CTRL_T_COMMAND / $env:FZF_ALT_C_COMMAND to list paths your
# own way (e.g. with fd); fzf runs it through cmd.exe, piped through
# `kanaq annotate`. $env:FZF_CTRL_T_OPTS / $env:FZF_ALT_C_OPTS are added to
# fzf's options, as in fzf's own shell integration.
#
# Matching is fzf's own fuzzy matching on the reading: more stray hits than
# `kanaq filter` (used by kanaq-cd), and only Hepburn spellings match (shi,
# not si). See docs/new_function_design_ja.md.

# kanaq reads and writes UTF-8, but Windows PowerShell 5.1 talks to native
# commands in the console code page (CP932 on Japanese Windows), which
# garbles non-ASCII text. Switch both pipe encodings to BOM-less UTF-8 while a
# function runs and restore them afterwards. (PowerShell 7 already defaults
# to UTF-8; this is harmless there.)
function Enter-KanaqUtf8 {
    $saved = @{
        Console = [Console]::OutputEncoding
        Pipe    = $global:OutputEncoding
    }
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = $utf8
    $global:OutputEncoding = $utf8
    return $saved
}

function Exit-KanaqUtf8 {
    param($Saved)

    [Console]::OutputEncoding = $Saved.Console
    $global:OutputEncoding = $Saved.Pipe
}

# Run fzf over `<ListCommand> | kanaq annotate` and return the picked
# paths. fzf runs the listing itself (as FZF_DEFAULT_COMMAND, whenever its
# stdin is the console), so the paths flow from process to process without
# passing through PowerShell. It is pinned to cmd.exe with --with-shell:
# fzf would otherwise use $env:SHELL when set, and a pwsh there could not
# run a quoted program path without `&`.
function Invoke-KanaqFzfPick {
    param(
        [string]$ListCommand,
        [string]$Walk,
        [string]$ExtraOpts,
        [string[]]$FzfArgs
    )

    $kanaqBin = if ($env:KANAQ_BIN) { $env:KANAQ_BIN } else { 'kanaq' }
    if (-not (Get-Command $kanaqBin -ErrorAction SilentlyContinue)) {
        Write-Error "kanaq-fzf: $kanaqBin not found on `$env:PATH (see shell/powershell/kanaq-fzf.ps1)"
        return
    }
    if (-not (Get-Command fzf -ErrorAction SilentlyContinue)) {
        Write-Error 'kanaq-fzf: fzf not found on $env:PATH'
        return
    }

    $kanaq = "`"$kanaqBin`""
    if (-not $ListCommand) {
        $ListCommand = "$kanaq $Walk"
    }

    $savedEncoding = Enter-KanaqUtf8
    $savedCommand = $env:FZF_DEFAULT_COMMAND
    $savedOpts = $env:FZF_DEFAULT_OPTS
    try {
        $env:FZF_DEFAULT_COMMAND = "$ListCommand | $kanaq annotate"
        if ($ExtraOpts) {
            $env:FZF_DEFAULT_OPTS = "$savedOpts $ExtraOpts"
        }
        # '\t' is a regex for fzf, passed as is: a literal tab could be
        # mangled on its way to a native command.
        $annotated = @('--delimiter', '\t', '--nth', '2', '--accept-nth', '1', '--color', 'nth:dim')
        & fzf --with-shell 'cmd /s/c' @FzfArgs @annotated
    }
    finally {
        # Assigning $null removes a variable that was not set before.
        $env:FZF_DEFAULT_COMMAND = $savedCommand
        $env:FZF_DEFAULT_OPTS = $savedOpts
        Exit-KanaqUtf8 $savedEncoding
    }
}

function Invoke-KanaqFzfFile {
    Invoke-KanaqFzfPick -ListCommand $env:FZF_CTRL_T_COMMAND -Walk 'walk' `
        -ExtraOpts $env:FZF_CTRL_T_OPTS `
        -FzfArgs @('--multi', '--height', '40%', '--reverse', '--scheme', 'path', '--prompt', 'file> ')
}

function Invoke-KanaqFzfCd {
    $dir = Invoke-KanaqFzfPick -ListCommand $env:FZF_ALT_C_COMMAND -Walk 'walk --dirs' `
        -ExtraOpts $env:FZF_ALT_C_OPTS `
        -FzfArgs @('--height', '40%', '--reverse', '--scheme', 'path', '--prompt', 'cd> ')
    if ($dir) {
        Set-Location -LiteralPath $dir
    }
}

# Quote a path for the command line when it needs it (single quotes, with
# embedded ones doubled).
function ConvertTo-KanaqArgument {
    param([string]$Path)

    if ($Path -match '[\s''"`$&|;(){}@#,<>]') {
        return "'" + ($Path -replace "'", "''") + "'"
    }
    return $Path
}

function Set-KanaqFzfKeyHandler {
    Set-PSReadLineKeyHandler -Chord 'Ctrl+t' -BriefDescription 'kanaq: insert path' -ScriptBlock {
        $paths = @(Invoke-KanaqFzfFile)
        if ($paths.Count -gt 0) {
            $text = ($paths | ForEach-Object { ConvertTo-KanaqArgument $_ }) -join ' '
            [Microsoft.PowerShell.PSConsoleReadLine]::Insert($text)
        }
        [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
    }
    Set-PSReadLineKeyHandler -Chord 'Alt+c' -BriefDescription 'kanaq: cd into directory' -ScriptBlock {
        [Microsoft.PowerShell.PSConsoleReadLine]::RevertLine()
        Invoke-KanaqFzfCd
        [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
    }
}
