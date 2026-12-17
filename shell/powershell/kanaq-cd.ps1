# PowerShell widget: fuzzy/migemo search directories under the current
# location and cd into the one you pick. The migemo-aware analog of fzf's
# own Alt+C (fzf-cd-widget); see kanaq-cd.zsh for the same thing in zsh.
#
# Install:
#   1. Make sure `fzf` and `kanaq` are on $env:PATH (or set
#      $env:KANAQ_BIN to kanaq's absolute path).
#   2. Dot-source this file from your $PROFILE:
#        . /path/to/kanaq-cd.ps1
#   3. Optionally give it a short alias and/or bind it to a key with
#      PSReadLine, e.g.:
#        Set-Alias j Invoke-KanaqCd
#        Set-PSReadLineKeyHandler -Chord 'Alt+c' -ScriptBlock {
#            [Microsoft.PowerShell.PSConsoleReadLine]::RevertLine()
#            Invoke-KanaqCd
#            [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
#        }
#
# Usage: `Invoke-KanaqCd [query...]`. With a query, fzf opens already
# filtered by it, and if exactly one directory matches, it jumps there
# without opening fzf at all (like zoxide's `z foo`).
#
# Set $env:KANAQ_CD_EXCLUDE_DIRS to override which directory names are
# pruned from the walk (semicolon-separated, default ".git;node_modules").
# A pruned directory is never descended into, same as `find -prune` in the
# zsh version -- so excluding node_modules also skips walking everything
# underneath it, not just hiding it from the results. The walk itself is
# `kanaq walk`, which is much quicker than walking the tree in PowerShell.

# kanaq and kanaq-bm read and write UTF-8, but Windows PowerShell 5.1 talks to
# native commands in the console code page (CP932 on Japanese Windows), which
# garbles non-ASCII text. Switch both pipe encodings to BOM-less UTF-8 while a
# function runs and restore them afterwards. (PowerShell 7 already defaults
# to UTF-8; this is harmless there.) Temp files are read and written with the
# same encoding through System.IO so that no BOM sneaks into the first line.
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

function Invoke-KanaqCd {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Query)

    $queryText = $Query -join ' '
    $kanaqBin = if ($env:KANAQ_BIN) { $env:KANAQ_BIN } else { 'kanaq' }

    if (-not (Get-Command $kanaqBin -ErrorAction SilentlyContinue)) {
        Write-Error "kanaq-cd: $kanaqBin not found on `$env:PATH (see shell/powershell/kanaq-cd.ps1)"
        return
    }
    if (-not (Get-Command fzf -ErrorAction SilentlyContinue)) {
        Write-Error 'kanaq-cd: fzf not found on $env:PATH'
        return
    }

    # `kanaq walk` skips .git and node_modules unless told otherwise. Empty
    # names are dropped: older PowerShell drops empty-string arguments to
    # native commands, which would shift the next argument into place.
    $walkArgs = @('walk', '--dirs')
    if ($env:KANAQ_CD_EXCLUDE_DIRS) {
        foreach ($name in $env:KANAQ_CD_EXCLUDE_DIRS -split ';' | Where-Object { $_ }) {
            $walkArgs += @('--exclude', $name)
        }
    }

    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $savedEncoding = Enter-KanaqUtf8
    $tmp = New-TemporaryFile
    $selected = $null
    try {
        # Walk the tree once per invocation, not once per keystroke -- fzf's
        # `reload` below just re-ranks this static snapshot through
        # `kanaq filter`, which is what keeps each keystroke fast.
        [System.IO.File]::WriteAllLines($tmp.FullName, [string[]]@(& $kanaqBin @walkArgs), $utf8)

        if ($queryText) {
            $hits = @([System.IO.File]::ReadAllLines($tmp.FullName, $utf8) | & $kanaqBin filter -- $queryText)
            if ($hits.Count -eq 1) {
                $selected = $hits[0]
            }
        }

        if (-not $selected) {
            # The initial list is pre-filtered by the query (an empty query
            # passes every line through); edits to the query re-rank the
            # full snapshot via `reload`.
            $reloadCmd = "change:reload($kanaqBin filter --highlight -- {q} < `"$($tmp.FullName)`")"
            $fzfArgs = @('--disabled', '--ansi', '--height', '40%', '--reverse', '--prompt', 'cd> ', '--bind', $reloadCmd)
            # Only pass --query when there is one: older PowerShell drops
            # empty-string arguments to native commands, which would shift
            # the next argument into --query's value.
            if ($queryText) {
                $fzfArgs += @('--query', $queryText)
            }
            $selected = [System.IO.File]::ReadAllLines($tmp.FullName, $utf8) |
                & $kanaqBin filter --highlight -- $queryText |
                fzf @fzfArgs
        }
    }
    finally {
        Remove-Item -LiteralPath $tmp.FullName -ErrorAction SilentlyContinue
        Exit-KanaqUtf8 $savedEncoding
    }

    if ($selected) {
        Set-Location -LiteralPath $selected
    }
}
