#Requires -Version 7.0
<#
.SYNOPSIS
    Regenerate the gitignored .adlc/handoff.md working-state anchor from
    authoritative state (PowerShell twin of memory-handoff.sh).
    Never summarizes a prior handoff: every run rebuilds from scratch.
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

function Show-MhHelp {
    @'
usage: memory-handoff.ps1 [--regen] [--cwd <dir>]

Regenerates the gitignored .adlc/handoff.md from authoritative git state:
  ## Task / ## Touched Files / ## Open Decisions / ## HEAD / ## Links
Never summarizes a prior handoff - every run is a full regeneration.
'@ -split "`n" | ForEach-Object { [Console]::WriteLine($_) }
}

$Cwd = '.'
$Regen = $false

$i = 0
while ($i -lt $args.Count) {
    switch ($args[$i]) {
        '--regen' { $Regen = $true; $i++ }
        '--cwd' { $Cwd = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { '.' }; $i += 2 }
        '-h' { Show-MhHelp; exit 0 }
        '--help' { Show-MhHelp; exit 0 }
        default {
            [Console]::Error.WriteLine("error: unknown argument: $($args[$i])")
            exit 2
        }
    }
}

if (-not $Regen) {
    [Console]::Error.WriteLine('nothing to do: pass --regen')
    exit 2
}

$resolved = Resolve-McRealPath $Cwd
if (-not $resolved) { $resolved = $Cwd }

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    [Console]::Error.WriteLine('error: git not found')
    exit 1
}
& git -C $resolved rev-parse --is-inside-work-tree *>$null
if ($LASTEXITCODE -ne 0) {
    [Console]::Error.WriteLine("error: not a git work tree: $resolved")
    exit 1
}

$repoTop = (& git -C $resolved rev-parse --show-toplevel).Trim()
$branch = (& git -C $repoTop rev-parse --abbrev-ref HEAD 2>$null)
if (-not $branch) { $branch = '(detached)' }
$subject = (& git -C $repoTop log -1 --pretty=%s 2>$null)
if (-not $subject) { $subject = '(no commits)' }
$headSha = (& git -C $repoTop rev-parse HEAD 2>$null)
if (-not $headSha) { $headSha = '(no commits)' }

# Touched files: porcelain status, stable sort, one path per line.
# Exclude the handoff file itself and everything under .adlc/ (drafts are
# re-included below from a raw status pass).
$allPaths = @()
foreach ($raw in (& git -C $repoTop status --porcelain 2>$null)) {
    $line = $raw.TrimEnd("`r")
    if ($line.Length -lt 4) { continue }
    $path = $line.Substring(3).Trim('"')
    $allPaths += $path
}
$touched = $allPaths |
    Where-Object { $_ -ne '.adlc/handoff.md' -and $_ -notmatch '^\.adlc/' } |
    Sort-Object -Unique
$draftChanges = $allPaths | Where-Object { $_ -match '^\.adlc/drafts/' } | Sort-Object -Unique
$memChanges = $touched | Where-Object { $_ -match '^docs/(memory|adlc/memory)/' }

$target = Join-Path $repoTop '.adlc/handoff.md'
$adlcDir = Join-Path $repoTop '.adlc'
if (-not (Test-Path -LiteralPath $adlcDir -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $adlcDir | Out-Null
}

$out = [System.Collections.Generic.List[string]]::new()
$out.Add('# Handoff')
$out.Add('')
$out.Add('> Regenerated from authoritative git state by memory-handoff. Never edited by hand.')
$out.Add('')
$out.Add('## Task')
$out.Add('')
$out.Add("- Branch: $branch")
$out.Add("- Last commit subject: $subject")
$out.Add('')
$out.Add('## Touched Files')
$out.Add('')
if ($touched.Count -gt 0) {
    foreach ($f in $touched) { $out.Add("- $f") }
} else {
    $out.Add('- (clean working tree)')
}
$out.Add('')
$out.Add('## Open Decisions')
$out.Add('')
foreach ($f in $memChanges) { $out.Add("- memory state change: $f") }
foreach ($f in $draftChanges) { $out.Add("- pending draft: $f") }
if ($memChanges.Count -eq 0 -and $draftChanges.Count -eq 0) {
    $out.Add('- (no memory state changes in the working tree)')
}
$out.Add('')
$out.Add('## HEAD')
$out.Add('')
$out.Add($headSha)
$out.Add('')
$out.Add('## Links')
$out.Add('')
$linkCount = 0
foreach ($f in $memChanges) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($f)
    if ($base -match '^(adr|pdr|chdr|cdr|index|log|MEMORY|memory|migration|README|readme)$') { continue }
    $out.Add("- [[$base]]")
    $linkCount++
}
if ($linkCount -eq 0) { $out.Add('- (no memory record links)') }

# Atomic write (temp + rename), LF-normalized for byte parity with the bash twin.
$content = ($out -join "`n") + "`n"
$tmp = [System.IO.Path]::Combine($adlcDir, ".handoff.tmp.$PID")
[System.IO.File]::WriteAllText($tmp, $content, [System.Text.UTF8Encoding]::new($false))
Move-Item -LiteralPath $tmp -Destination $target -Force
exit 0
