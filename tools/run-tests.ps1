<#
    OpenCommand test runner.

    Runs the same assertions as `/oc test`, without launching WoW.

    Usage (from the project, or anywhere):
        pwsh -File tools\run-tests.ps1
        pwsh -File tools\run-tests.ps1 -Suite ranker
        pwsh -File tools\run-tests.ps1 -Detailed      # print every assertion
        pwsh -File tools\run-tests.ps1 -Check         # also static-check the addon
        pwsh -File tools\run-tests.ps1 -CheckOnly     # static check, no tests

    There is no lua.exe on PATH here, but the sumneko Lua VSCode extension ships
    a binary that is a full Lua interpreter -- `lua-language-server.exe -e` runs
    arbitrary code, and `--check` does a whole-project static pass. This script
    finds that binary and drives tools\harness.lua with it.

    IMPORTANT: this is a fast feedback loop, not the last word. The bundled
    runtime is Lua 5.5; WoW's is 5.1. Core\Matcher.lua and Core\Ranker.lua are
    pure and version-insensitive in practice, but confirm anything surprising
    with `/oc test` in-game before calling it done.

    Exit codes: 0 = all passed, 1 = assertions failed, 2 = could not run.
#>
[CmdletBinding()]
param(
    [ValidateSet('all', 'matcher', 'ranker')]
    [string]$Suite = 'all',

    # Print every passing assertion, not just failures and the summary.
    [switch]$Detailed,

    # Also run the language server's static analysis over the whole addon --
    # this is what catches a syntax error that would stop WoW loading the addon
    # at all. Off by default because it is much slower than the tests.
    [switch]$Check,
    [switch]$CheckOnly,

    # Override interpreter discovery.
    [string]$Server,

    [string]$Source = (Split-Path $PSScriptRoot -Parent)
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Find an interpreter
#
# Preference order: an explicit -Server, then a real standalone Lua if one ever
# lands on PATH (closer to WoW's 5.1 than the language server's 5.5), then the
# sumneko binary from whichever editor has it installed.
# ---------------------------------------------------------------------------
function Resolve-LuaRuntime {
    if ($Server) {
        if (-not (Test-Path $Server)) { throw "-Server path not found: $Server" }
        return [pscustomobject]@{ Path = $Server; IsLanguageServer = $true }
    }

    foreach ($name in 'lua', 'lua5.1', 'lua54', 'luajit') {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return [pscustomobject]@{ Path = $cmd.Source; IsLanguageServer = $false } }
    }

    $roots = @(
        (Join-Path $env:USERPROFILE '.vscode\extensions'),
        (Join-Path $env:USERPROFILE '.vscode-insiders\extensions'),
        (Join-Path $env:USERPROFILE '.vscode-server\extensions'),
        (Join-Path $env:USERPROFILE '.cursor\extensions')
    ) | Where-Object { Test-Path $_ }

    # Newest extension version wins; the directory name sorts usefully enough.
    $found = foreach ($root in $roots) {
        Get-ChildItem $root -Directory -Filter 'sumneko.lua-*' -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object { Join-Path $_.FullName 'server\bin\lua-language-server.exe' } |
            Where-Object { Test-Path $_ }
    }

    if ($found) { return [pscustomobject]@{ Path = @($found)[0]; IsLanguageServer = $true } }

    throw @"
No Lua runtime found.

Install the 'Lua' VSCode extension (sumneko.lua) -- its bundled
lua-language-server.exe doubles as an interpreter -- or put lua.exe on PATH,
or pass -Server <path to lua-language-server.exe>.

You can always run the same assertions in-game with: /oc test
"@
}

try {
    $runtime = Resolve-LuaRuntime
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 2
}

# ---------------------------------------------------------------------------
# Static check (optional)
# ---------------------------------------------------------------------------
$checkFailed = $false
if ($Check -or $CheckOnly) {
    if (-not $runtime.IsLanguageServer) {
        Write-Host "-Check needs lua-language-server; skipping (using $($runtime.Path))." -ForegroundColor Yellow
    } else {
        Write-Host "Static check..." -ForegroundColor Cyan
        $logPath = Join-Path ([System.IO.Path]::GetTempPath()) 'opencommand-lls-check'
        $output = & $runtime.Path --check $Source --checklevel=Error --logpath=$logPath 2>&1
        $tail = ($output | Select-Object -Last 1)
        if ($LASTEXITCODE -ne 0 -or $tail -notmatch 'no problems found') {
            $checkFailed = $true
            Write-Host ($output -join [Environment]::NewLine) -ForegroundColor Red
            $report = Join-Path $logPath 'check.json'
            if (Test-Path $report) { Write-Host "Report: $report" -ForegroundColor Red }
        } else {
            Write-Host "  no problems found" -ForegroundColor Green
        }
    }
}

if ($CheckOnly) { exit ($checkFailed ? 1 : 0) }

# ---------------------------------------------------------------------------
# Run the suite
# ---------------------------------------------------------------------------
$harness = Join-Path $PSScriptRoot 'harness.lua'
if (-not (Test-Path $harness)) {
    Write-Host "Missing $harness" -ForegroundColor Red
    exit 2
}

# harness.lua reads these; the Lua side takes no argv, so the environment is the
# cleanest channel that survives both invocation styles below.
$env:OC_ROOT    = (Resolve-Path $Source).Path.Replace('\', '/').TrimEnd('/') + '/'
$env:OC_SUITE   = $Suite
$env:OC_VERBOSE = if ($Detailed) { '1' } else { '0' }

try {
    if ($runtime.IsLanguageServer) {
        # The language server always boots its own main.lua unless handed -e, so
        # the script gets dofile'd from a one-liner rather than passed as argv.
        $luaPath = $harness.Replace('\', '/')
        & $runtime.Path -e "dofile([[$luaPath]])"
    } else {
        & $runtime.Path $harness
    }
    $testsExit = $LASTEXITCODE
} finally {
    Remove-Item Env:\OC_ROOT, Env:\OC_SUITE, Env:\OC_VERBOSE -ErrorAction SilentlyContinue
}

if ($testsExit -eq 0 -and -not $checkFailed) {
    exit 0
}
exit ($testsExit -eq 0 ? 1 : $testsExit)
