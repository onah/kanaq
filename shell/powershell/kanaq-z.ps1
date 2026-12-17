# zoxide-style directory jumps for PowerShell that search Japanese names by
# romaji. zoxide still keeps the database (its prompt hook records every
# directory you visit); these functions only change how a directory is
# picked from it: the list from `zoxide query --list` (most frecent first)
# is piped through `kanaq annotate`, and fzf searches the romaji reading
# column. See kanaq-z.zsh for the same thing in zsh.
#
#   Invoke-KanaqZ [query...]   jump to the most frecent directory matching
#   Invoke-KanaqZi [query...]  pick one in fzf (with query, a single match is
#                              taken without opening fzf)
#
# Install:
#   1. Make sure `zoxide`, `fzf` (0.60 or later) and `kanaq` are on
#      $env:PATH (or set $env:KANAQ_BIN / $env:KANAQ_ZOXIDE_BIN to their
#      absolute paths).
#   2. In $PROFILE, after `Invoke-Expression (& { (zoxide init powershell | Out-String) })`:
#        . /path/to/kanaq-z.ps1
#        Set-Alias z Invoke-KanaqZ
#        Set-Alias zi Invoke-KanaqZi
#      (An alias wins over zoxide's own z / zi functions; or init zoxide
#      with `--cmd` to give those other names.)
#
# Invoke-KanaqZ cannot show what it picked before jumping, so it matches
# each query word as a contiguous substring of the reading (fzf's --exact),
# not fuzzily, and like zoxide requires the last word to match the last
# path component. Invoke-KanaqZi keeps fzf's fuzzy matching, ranks by match
# quality, and breaks ties by frecency.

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

# The zoxide and kanaq commands to run, or $null (after reporting which one
# is missing) when a tool is not installed.
function Get-KanaqZTool {
    $tools = @{
        Zoxide = if ($env:KANAQ_ZOXIDE_BIN) { $env:KANAQ_ZOXIDE_BIN } else { 'zoxide' }
        Kanaq  = if ($env:KANAQ_BIN) { $env:KANAQ_BIN } else { 'kanaq' }
    }
    foreach ($command in @($tools.Zoxide, $tools.Kanaq, 'fzf')) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
            Write-Error "kanaq-z: $command not found on `$env:PATH (see shell/powershell/kanaq-z.ps1)"
            return $null
        }
    }
    return $tools
}

function Invoke-KanaqZ {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Query)

    # No query goes home, and an existing path is a plain cd, as with
    # zoxide's own z. (`z -` needs PowerShell 7, whose Set-Location knows
    # `-`.)
    $words = @($Query -join ' ' -split '\s+' | Where-Object { $_ })
    if ($words.Count -eq 0) {
        Set-Location -LiteralPath $HOME
        return
    }
    if ($Query.Count -eq 1 -and $Query[0] -eq '-') {
        Set-Location -
        return
    }
    if ($Query.Count -eq 1 -and (Test-Path -LiteralPath $Query[0] -PathType Container)) {
        Set-Location -LiteralPath $Query[0]
        return
    }

    $tools = Get-KanaqZTool
    if (-not $tools) {
        return
    }
    $zoxide = $tools.Zoxide
    $kanaq = $tools.Kanaq
    $last = $words[-1]

    $savedEncoding = Enter-KanaqUtf8
    try {
        # fzf searches the reading column ('\t' is a regex for fzf, passed
        # as is: a literal tab could be mangled on its way to a native
        # command). Both columns come back, for the check below.
        $lines = @(& $zoxide query --list --exclude (Get-Location).ProviderPath |
            & $kanaq annotate |
            fzf --filter ($words -join ' ') --exact --no-sort --delimiter '\t' --nth 2)
    }
    finally {
        Exit-KanaqUtf8 $savedEncoding
    }

    # As in zoxide, the last word must also match the last path component
    # (so `z keihi` lands in ...\keihi, not in a busier ...\keihi\old).
    foreach ($line in $lines) {
        $original, $reading = $line -split "`t", 2
        if ($null -eq $reading) {
            continue
        }
        $leaf = @($reading -split '[\\/]')[-1]
        if ($leaf.IndexOf($last, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            Set-Location -LiteralPath $original
            return
        }
    }
    Write-Error 'kanaq-z: no match found'
}

function Invoke-KanaqZi {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Query)

    $tools = Get-KanaqZTool
    if (-not $tools) {
        return
    }
    $zoxide = $tools.Zoxide
    $kanaq = $tools.Kanaq
    $queryText = $Query -join ' '

    $fzfArgs = @('--select-1', '--exit-0', '--scheme', 'path', '--tiebreak', 'index',
        '--height', '40%', '--reverse', '--prompt', 'zi> ',
        '--delimiter', '\t', '--nth', '2', '--accept-nth', '1', '--color', 'nth:dim')
    # Only pass --query when there is one: older PowerShell drops
    # empty-string arguments to native commands, which would shift the next
    # argument into --query's value.
    if ($queryText) {
        $fzfArgs += @('--query', $queryText)
    }

    $savedEncoding = Enter-KanaqUtf8
    try {
        $dir = & $zoxide query --list --exclude (Get-Location).ProviderPath |
            & $kanaq annotate |
            fzf @fzfArgs
    }
    finally {
        Exit-KanaqUtf8 $savedEncoding
    }

    if ($dir) {
        Set-Location -LiteralPath $dir
    }
}
