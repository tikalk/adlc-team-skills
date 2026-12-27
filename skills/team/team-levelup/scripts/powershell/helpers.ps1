# helpers.ps1 — Shared utilities for the team-levelup skill
# (PowerShell twin of bash/helpers.sh; one behavior, two platform scripts;
# keep in lockstep.)
#
# CLI entry (parity with bash/helpers.sh):
#   --json                                                   emit resolved paths + upstream count as JSON
#   --mint-cdr TITLE [NAMESPACE] [DIR]                       mint slug-only CDR-<slug> (<=60 chars; rejects numeric)
#   --promote-local FILE --sub-system SUB --scope SCOPE [--verifier ID]
#                                                            Stage 1 local promotion into project memory
#   --list-upstream                                          JSON list of org-candidate project CDRs not yet upstreamed
#   --index [DIR]                                            regenerate the CDR index on the adlc branch
#   --signal-gate FILE                                       run the contribution signal gate on a draft

$ErrorActionPreference = 'Stop'
$script:ErrorView = 'ConciseView'

$script:ADLC_BRANCH = if ($env:ADLC_BRANCH) { $env:ADLC_BRANCH } else { 'adlc' }
$script:TEAM_AI_DIRECTIVES = if ($env:TEAM_AI_DIRECTIVES) { $env:TEAM_AI_DIRECTIVES } else { '' }

###############################################################################
# 1. PATH & MEMORY ROOT RESOLUTION
###############################################################################

function Resolve-TlRealDir {
    param([string]$Path)
    if (-not $Path) { return $null }
    try {
        $resolved = Resolve-Path -LiteralPath $Path -ErrorAction Stop
        $p = $resolved.ProviderPath
        if (Test-Path -LiteralPath $p -PathType Container) {
            $di = [System.IO.DirectoryInfo]::new($p)
            if ($di.LinkTarget) {
                $target = $di.ResolveLinkTarget($true)
                if ($target) { return $target.FullName.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar) }
            }
            $full = $di.FullName.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
            if (-not $full) { return $di.FullName }
            return $full
        }
        return $null
    } catch {
        return $null
    }
}

function Find-TlGitToplevel {
    param([string]$StartDir = '')
    if (-not $StartDir) { $StartDir = (Get-Location).Path }
    if (Get-Command git -ErrorAction SilentlyContinue) {
        try {
            $top = @(git -C $StartDir rev-parse --show-toplevel 2>$null)
            if ($LASTEXITCODE -eq 0 -and $top.Count -gt 0 -and $top[0] -and (Test-Path -LiteralPath ([string]$top[0]).Trim() -PathType Container)) {
                return (Resolve-TlRealDir ([string]$top[0]).Trim())
            }
        } catch {}
    }
    $cur = Resolve-TlRealDir $StartDir
    if (-not $cur) { return $null }
    while ($true) {
        if (Test-Path -LiteralPath (Join-Path $cur '.git')) {
            return $cur
        }
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { return $null }
        $cur = $parent
    }
}

function Test-TlMemoryDirHasMarker {
    param([string]$MemDir, [string]$Kind)
    if (-not (Test-Path -LiteralPath $MemDir -PathType Container)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $MemDir 'index.md') -PathType Leaf) { return $true }
    if ($Kind -eq 'canonical' -and (Test-Path -LiteralPath (Join-Path $MemDir 'subsystems.yml') -PathType Leaf)) {
        return $true
    }
    foreach ($fam in @('adr', 'pdr', 'chdr', 'cdr')) {
        if ((Test-Path -LiteralPath (Join-Path $MemDir $fam) -PathType Container) -or
            (Test-Path -LiteralPath (Join-Path $MemDir "$fam.md") -PathType Leaf) -or
            (Test-Path -LiteralPath (Join-Path (Join-Path $MemDir $fam) "$fam.md") -PathType Leaf)) {
            return $true
        }
    }
    return $false
}

function Find-TlMemoryDir {
    param([string]$RootDir)
    $candidates = @(
        @{ Dir = (Join-Path $RootDir 'docs/adlc/memory'); Kind = 'canonical' },
        @{ Dir = (Join-Path $RootDir 'docs/memory'); Kind = 'legacy' },
        @{ Dir = (Join-Path $RootDir '.adlc/memory'); Kind = 'legacy' }
    )
    foreach ($c in $candidates) {
        if (Test-TlMemoryDirHasMarker -MemDir $c.Dir -Kind $c.Kind) {
            return (Resolve-TlRealDir $c.Dir)
        }
    }
    return $null
}

function Test-TlIsWorkspaceRoot {
    param([string]$Dir)
    return (Test-Path -LiteralPath (Join-Path $Dir '.gitmodules') -PathType Leaf) -or
           (Test-Path -LiteralPath (Join-Path $Dir '.adlc/workspace.yml') -PathType Leaf)
}

function Test-TlWorkspaceRootAbove {
    param([string]$Dir)
    $cur = $Dir
    while ($true) {
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { return $false }
        if (Test-TlIsWorkspaceRoot -Dir $parent) { return $true }
        $cur = $parent
    }
}

function Resolve-ProjectMemoryRoot {
    param([string]$StartDir = '')
    if (-not $StartDir) { $StartDir = (Get-Location).Path }
    $cur = Resolve-TlRealDir $StartDir
    if (-not $cur) { $cur = (Get-Location).Path }

    $toplevel = Find-TlGitToplevel -StartDir $cur
    $wsRoot = $null

    while ($true) {
        $found = Find-TlMemoryDir -RootDir $cur
        if ($found) { return $found }

        if (Test-TlIsWorkspaceRoot -Dir $cur) {
            $wsRoot = $cur
            break
        }
        if ($toplevel -and $cur -eq $toplevel -and -not (Test-TlWorkspaceRootAbove -Dir $cur)) {
            break
        }
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { break }
        $cur = $parent
    }

    if ($wsRoot) { return (Join-Path $wsRoot 'docs/adlc/memory') }
    if ($toplevel) { return (Join-Path $toplevel 'docs/adlc/memory') }
    return (Join-Path $StartDir 'docs/adlc/memory')
}

function Resolve-TlBaseDirs {
    if (-not $env:PROJECT_ROOT) {
        $top = Find-TlGitToplevel -StartDir (Get-Location).Path
        if ($top) {
            $script:PROJECT_ROOT = $top
        } else {
            $realCwd = Resolve-TlRealDir (Get-Location).Path
            $script:PROJECT_ROOT = if ($realCwd) { $realCwd } else { (Get-Location).Path }
        }
    } else {
        $pr = $env:PROJECT_ROOT
        if ($pr.Length -gt 1) { $pr = $pr.TrimEnd('/', '\') }
        $script:PROJECT_ROOT = $pr
    }

    if (-not $env:BRANCH) {
        $b = @(git branch --show-current 2>$null)
        if ($LASTEXITCODE -eq 0 -and $b.Count -gt 0 -and $b[0]) {
            $script:BRANCH = [string]$b[0]
        } else {
            $script:BRANCH = 'unknown'
        }
    } else {
        $script:BRANCH = $env:BRANCH
    }

    $script:MEMORY_ROOT = Resolve-ProjectMemoryRoot -StartDir (Get-Location).Path
    $script:LOCAL_CDR_DRAFTS_DIR = Join-Path $script:PROJECT_ROOT '.adlc/drafts/cdr'
    $script:PROJECT_CDR_DIR = Join-Path $script:MEMORY_ROOT 'cdr'
}

function Resolve-TeamLevelupPaths {
    # Sets script-scoped globals (parity with bash/helpers.sh); writes KEY=VALUE
    # lines to stdout — informational only, never eval it.
    Resolve-TlBaseDirs

    $script:TEAM_AI_DIRECTIVES = if ($env:TEAM_AI_DIRECTIVES) { $env:TEAM_AI_DIRECTIVES } else { '' }
    if ($script:TEAM_AI_DIRECTIVES -eq '') {
        # a relative value is relative to the project root
        $initFile = Join-Path $script:PROJECT_ROOT ".adlc/init-options.json"
        if (Test-Path $initFile) {
            $m = Select-String -LiteralPath $initFile -Pattern '"team_ai_directives"\s*:\s*"([^"]*)"' | Select-Object -First 1
            if ($m -and $m.Matches.Count -gt 0 -and $m.Matches[0].Groups[1].Value) {
                $v = $m.Matches[0].Groups[1].Value
                if (-not ([System.IO.Path]::IsPathRooted($v) -or $v.StartsWith('~'))) { $v = Join-Path $script:PROJECT_ROOT ($v -replace '^\./', '') }
                $script:TEAM_AI_DIRECTIVES = $v
            }
        }
    }
    if ($script:TEAM_AI_DIRECTIVES -eq '' -or $script:TEAM_AI_DIRECTIVES -eq 'null') {
        $script:TEAM_AI_DIRECTIVES = Join-Path $script:PROJECT_ROOT 'team-ai-directives'
    }

    $script:ADLC_BRANCH = 'adlc'
    $script:ADLC_WORKTREE = "/tmp/adlc-worktree-$PID"
    $script:CDR_DRAFTS_DIR = 'drafts/cdr'
    $script:CDR_INDEX_FILE = 'drafts/cdr/cdr.md'
    $script:REPORTS_DIR = 'reports'
    $script:SESSIONS_DIR = 'reports/sessions'
    $script:PROJECTS_DIR = 'reports/projects'
    $script:CONFIDENCE_FILE = 'reports/confidence-scores.json'

    Write-Output "PROJECT_ROOT=$($script:PROJECT_ROOT)"
    Write-Output "TEAM_AI_DIRECTIVES=$($script:TEAM_AI_DIRECTIVES)"
    Write-Output "BRANCH=$($script:BRANCH)"
    Write-Output "ADLC_BRANCH=$($script:ADLC_BRANCH)"
    Write-Output "ADLC_WORKTREE=$($script:ADLC_WORKTREE)"
    Write-Output "CDR_DRAFTS_DIR=$($script:CDR_DRAFTS_DIR)"
    Write-Output "CDR_INDEX_FILE=$($script:CDR_INDEX_FILE)"
    Write-Output "REPORTS_DIR=$($script:REPORTS_DIR)"
    Write-Output "SESSIONS_DIR=$($script:SESSIONS_DIR)"
    Write-Output "PROJECTS_DIR=$($script:PROJECTS_DIR)"
    Write-Output "CONFIDENCE_FILE=$($script:CONFIDENCE_FILE)"
    Write-Output "MEMORY_ROOT=$($script:MEMORY_ROOT)"
    Write-Output "LOCAL_CDR_DRAFTS_DIR=$($script:LOCAL_CDR_DRAFTS_DIR)"
    Write-Output "PROJECT_CDR_DIR=$($script:PROJECT_CDR_DIR)"
}

function Output-Json {
    $null = Resolve-TeamLevelupPaths
    $candidates = @(Get-UpstreamCandidates -CdrDir $script:PROJECT_CDR_DIR)
    $payload = [ordered]@{
        REPO_ROOT            = $script:PROJECT_ROOT
        TEAM_AI_DIRECTIVES   = $script:TEAM_AI_DIRECTIVES
        BRANCH               = $script:BRANCH
        ADLC_BRANCH          = $script:ADLC_BRANCH
        ADLC_WORKTREE        = $script:ADLC_WORKTREE
        LOCAL_CDR_DRAFTS_DIR = $script:LOCAL_CDR_DRAFTS_DIR
        PROJECT_CDR_DIR      = $script:PROJECT_CDR_DIR
        UPSTREAM_CANDIDATES  = [int]$candidates.Count
    }
    Write-Output ($payload | ConvertTo-Json -Compress)
}

###############################################################################
# 2. ADLC ORPHAN BRANCH MANAGEMENT
###############################################################################

function Ensure-AdlcBranch {
    param([string]$Td)
    if (-not $Td) { $Td = $script:TEAM_AI_DIRECTIVES }
    git -C $Td show-ref --verify --quiet "refs/heads/$($script:ADLC_BRANCH)" *> $null
    if ($LASTEXITCODE -eq 0) { return }

    git -C $Td branch --orphan $script:ADLC_BRANCH *> $null
    git -C $Td worktree add $script:ADLC_WORKTREE $script:ADLC_BRANCH *> $null
    New-Item -ItemType Directory -Force -Path (Join-Path $script:ADLC_WORKTREE 'drafts/cdr'), (Join-Path $script:ADLC_WORKTREE 'reports/sessions'), (Join-Path $script:ADLC_WORKTREE 'reports/projects') | Out-Null
    git -C $script:ADLC_WORKTREE add -A *> $null
    git -C $script:ADLC_WORKTREE commit --allow-empty -m 'Initialize adlc orphan branch' *> $null
    git -C $script:ADLC_WORKTREE push origin $script:ADLC_BRANCH *> $null
    git -C $Td worktree remove $script:ADLC_WORKTREE *> $null
}

###############################################################################
# 3. CDR SLUG MINTING (SLUG-ONLY, REJECTS NUMERIC IDS)
###############################################################################

function Slugify {
    param([string]$Title)
    if ([string]::IsNullOrWhiteSpace($Title)) {
        return $null
    }

    # 1. ASCII-fold via Unicode FormD decomposition + strip combining marks
    $norm = $Title.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = [System.Text.StringBuilder]::new()
    foreach ($ch in $norm.ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$sb.Append($ch)
        }
    }

    # 2. Lowercase
    $slug = $sb.ToString().ToLowerInvariant()

    # 3. Sanitize (non-alnum -> -)
    $slug = $slug -replace '[^a-z0-9]', '-'

    # 4. Collapse (multiple - -> single -)
    $slug = $slug -replace '-+', '-'

    # 5. Trim
    $slug = $slug.Trim('-')

    # 6. Truncate (max 60 chars) and strip trailing hyphen
    if ($slug.Length -gt 60) { $slug = $slug.Substring(0, 60).Trim('-') }

    if ([string]::IsNullOrWhiteSpace($slug)) {
        return $null
    }

    return $slug
}

function Get-MintCdrSlug {
    param(
        [string]$Title = '',
        [string]$Namespace = '',
        [string]$Td = ''
    )

    if ([string]::IsNullOrWhiteSpace($Title)) {
        [Console]::Error.WriteLine('ERROR: title is required to mint a CDR slug')
        return $null
    }

    $slug = Slugify $Title
    if (-not $slug) {
        [Console]::Error.WriteLine('ERROR: cannot mint slug from empty or non-alphanumeric title')
        return $null
    }

    $core = $slug -replace '^cdr-', ''
    if ([string]::IsNullOrWhiteSpace($core) -or ($core -cnotmatch '[a-z]')) {
        [Console]::Error.WriteLine('ERROR: numeric CDR IDs are forbidden; provide a descriptive slug title')
        return $null
    }

    $mode = 'cdr'
    $baseCore = ''
    $candidate = ''
    if ([string]::IsNullOrWhiteSpace($Namespace) -or $Namespace -eq 'CDR' -or $Namespace -eq 'cdr') {
        $mode = 'cdr'
        $baseCore = if ($core.Length -gt 56) { $core.Substring(0, 56).TrimEnd('-') } else { $core }
        $candidate = "CDR-$baseCore"
    } else {
        $mode = 'legacy'
        $candidate = "$Namespace-$slug"
        if ($Namespace -eq 'constitution' -and $slug -eq 'constitution') {
            $candidate = 'constitution'
        }
    }

    if (-not $script:LOCAL_CDR_DRAFTS_DIR -or -not $script:PROJECT_CDR_DIR) {
        Resolve-TlBaseDirs
    }
    if (-not $Td) { $Td = $script:TEAM_AI_DIRECTIVES }

    $localDrafts = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($script:LOCAL_CDR_DRAFTS_DIR -and (Test-Path -LiteralPath $script:LOCAL_CDR_DRAFTS_DIR -PathType Container)) {
        foreach ($f in (Get-ChildItem -LiteralPath $script:LOCAL_CDR_DRAFTS_DIR -File -Filter '*.md' -ErrorAction SilentlyContinue)) {
            [void]$localDrafts.Add([System.IO.Path]::GetFileNameWithoutExtension($f.Name))
        }
    }

    $projectCdrs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($script:PROJECT_CDR_DIR -and (Test-Path -LiteralPath $script:PROJECT_CDR_DIR -PathType Container)) {
        foreach ($f in (Get-ChildItem -LiteralPath $script:PROJECT_CDR_DIR -File -Recurse -Filter '*.md' -ErrorAction SilentlyContinue)) {
            [void]$projectCdrs.Add([System.IO.Path]::GetFileNameWithoutExtension($f.Name))
        }
    }

    $adlcDrafts = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $publishedMods = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($Td -and (Test-Path -LiteralPath $Td -PathType Container)) {
        $dl = @(git -C $Td ls-tree -r --name-only $script:ADLC_BRANCH 'drafts/cdr/' 2>$null)
        if ($LASTEXITCODE -eq 0) {
            foreach ($p in $dl) {
                if ($p) { [void]$adlcDrafts.Add([string]$p) }
            }
        }
        $pl = @(git -C $Td ls-tree -r --name-only main 'context_modules/' 2>$null)
        if ($LASTEXITCODE -eq 0) {
            foreach ($p in $pl) {
                if ($p -and ([string]$p).EndsWith('.md')) {
                    [void]$publishedMods.Add([System.IO.Path]::GetFileNameWithoutExtension([string]$p).Replace('_', '-'))
                }
            }
        }
        $cmDir = Join-Path $Td 'context_modules'
        if (Test-Path -LiteralPath $cmDir -PathType Container) {
            foreach ($f in (Get-ChildItem -LiteralPath $cmDir -File -Recurse -Filter '*.md' -ErrorAction SilentlyContinue)) {
                [void]$publishedMods.Add([System.IO.Path]::GetFileNameWithoutExtension($f.Name).Replace('_', '-'))
            }
        }
    }

    $count = 1
    $finalSlug = $candidate
    while ($true) {
        $exists = $false
        $finalLower = $finalSlug.ToLowerInvariant()
        if ($mode -eq 'cdr') {
            $slugPart = $finalLower -replace '^cdr-', ''
        } else {
            $slugPart = $finalLower -replace ("^" + [regex]::Escape($Namespace.ToLowerInvariant()) + "-"), ''
            if ($finalLower -eq 'constitution') { $slugPart = 'constitution' }
        }

        if ($localDrafts.Contains($finalLower) -or $localDrafts.Contains("cdr-$slugPart") -or $localDrafts.Contains($slugPart)) {
            $exists = $true
        }
        if (-not $exists -and ($projectCdrs.Contains($finalLower) -or $projectCdrs.Contains("cdr-$slugPart") -or $projectCdrs.Contains($slugPart))) {
            $exists = $true
        }
        if (-not $exists -and ($adlcDrafts.Contains("drafts/cdr/$finalLower.md") -or $adlcDrafts.Contains("drafts/cdr/cdr-$slugPart.md"))) {
            $exists = $true
        }
        if (-not $exists -and ($publishedMods.Contains($slugPart) -or $publishedMods.Contains($finalLower))) {
            $exists = $true
        }

        if (-not $exists) {
            return $finalSlug
        }

        $count++
        if ($count -gt 100) {
            [Console]::Error.WriteLine('ERROR: could not allocate unique CDR slug after 100 attempts')
            return $null
        }

        if ($mode -eq 'cdr') {
            $suffix = "-$count"
            $maxBase = 60 - 4 - $suffix.Length
            $trimmedBase = if ($baseCore.Length -gt $maxBase) { $baseCore.Substring(0, $maxBase).TrimEnd('-') } else { $baseCore }
            $finalSlug = "CDR-$trimmedBase$suffix"
        } else {
            $finalSlug = "$candidate-$count"
        }
    }
}

function Mint-CdrSlug {
    param(
        [string]$Title = '',
        [string]$Namespace = '',
        [string]$Td = ''
    )
    return (Get-MintCdrSlug -Title $Title -Namespace $Namespace -Td $Td)
}

###############################################################################
# 4. STAGE 1 LOCAL PROMOTION & STAGE 2 UPSTREAM DISCOVERY
###############################################################################

function Strip-TlYamlComment {
    param([string]$Line)
    $inS = $false; $inD = $false; $n = $Line.Length; $i = 0
    while ($i -lt $n) {
        $ch = $Line[$i]
        if ($ch -eq '\' -and $inD) { $i += 2; continue }
        if ($ch -eq "'" -and -not $inD) { $inS = -not $inS }
        elseif ($ch -eq '"' -and -not $inS) { $inD = -not $inD }
        elseif ($ch -eq '#' -and -not $inS -and -not $inD) {
            if ($i -eq 0 -or $Line[$i - 1] -eq ' ' -or $Line[$i - 1] -eq "`t") {
                return $Line.Substring(0, $i).TrimEnd()
            }
        }
        $i++
    }
    return $Line.TrimEnd()
}

function Unquote-TlYamlScalar {
    param([string]$Raw)
    $v = $Raw.Trim()
    if ($v.Length -ge 2 -and $v[0] -eq '"' -and $v[$v.Length - 1] -eq '"') {
        $inner = $v.Substring(1, $v.Length - 2)
        $sb = [System.Text.StringBuilder]::new()
        $i = 0; $n = $inner.Length
        while ($i -lt $n) {
            if ($inner[$i] -eq '\' -and ($i + 1) -lt $n) {
                switch ($inner[$i + 1]) {
                    '"'  { [void]$sb.Append('"') }
                    '\'  { [void]$sb.Append('\') }
                    'n'  { [void]$sb.Append(' ') }
                    't'  { [void]$sb.Append(' ') }
                    default { [void]$sb.Append('\'); [void]$sb.Append($inner[$i + 1]) }
                }
                $i += 2
            } else {
                [void]$sb.Append($inner[$i])
                $i++
            }
        }
        return $sb.ToString()
    }
    if ($v.Length -ge 2 -and $v[0] -eq "'" -and $v[$v.Length - 1] -eq "'") {
        return $v.Substring(1, $v.Length - 2).Replace("''", "'")
    }
    if ($v -cin @('null', 'Null', 'NULL', '~')) { return '' }
    return $v
}

function Get-TlIndent {
    param([string]$Line)
    $i = 0
    while ($i -lt $Line.Length -and $Line[$i] -eq ' ') { $i++ }
    return $i
}

function Split-TlFlowItems {
    param([string]$Text)
    $parts = [System.Collections.Generic.List[string]]::new()
    $sb = [System.Text.StringBuilder]::new()
    $inS = $false; $inD = $false; $db = 0; $dk = 0; $i = 0; $n = $Text.Length
    while ($i -lt $n) {
        $ch = $Text[$i]
        if ($ch -eq '\' -and $inD -and ($i + 1) -lt $n) {
            [void]$sb.Append($ch); [void]$sb.Append($Text[$i + 1]); $i += 2; continue
        }
        if ($ch -eq "'" -and -not $inD) { $inS = -not $inS; [void]$sb.Append($ch) }
        elseif ($ch -eq '"' -and -not $inS) { $inD = -not $inD; [void]$sb.Append($ch) }
        elseif (-not $inS -and -not $inD) {
            if ($ch -eq '{') { $db++; [void]$sb.Append($ch) }
            elseif ($ch -eq '}') { if ($db -gt 0) { $db-- }; [void]$sb.Append($ch) }
            elseif ($ch -eq '[') { $dk++; [void]$sb.Append($ch) }
            elseif ($ch -eq ']') { if ($dk -gt 0) { $dk-- }; [void]$sb.Append($ch) }
            elseif ($ch -eq ',' -and $db -eq 0 -and $dk -eq 0) {
                $parts.Add($sb.ToString()); [void]$sb.Clear()
            } else { [void]$sb.Append($ch) }
        } else { [void]$sb.Append($ch) }
        $i++
    }
    $parts.Add($sb.ToString())
    return ,$parts.ToArray()
}

function Find-TlKeyColon {
    param([string]$Text)
    $inS = $false; $inD = $false; $db = 0; $dk = 0; $i = 0; $n = $Text.Length
    while ($i -lt $n) {
        $ch = $Text[$i]
        if ($ch -eq '\' -and $inD) { $i += 2; continue }
        if ($ch -eq "'" -and -not $inD) { $inS = -not $inS }
        elseif ($ch -eq '"' -and -not $inS) { $inD = -not $inD }
        elseif (-not $inS -and -not $inD) {
            if ($ch -eq '{') { $db++ }
            elseif ($ch -eq '}') { if ($db -gt 0) { $db-- } }
            elseif ($ch -eq '[') { $dk++ }
            elseif ($ch -eq ']') { if ($dk -gt 0) { $dk-- } }
            elseif ($ch -eq ':' -and $db -eq 0 -and $dk -eq 0) {
                if (($i + 1) -eq $n -or $Text[$i + 1] -eq ' ' -or $Text[$i + 1] -eq "`t") {
                    return $i
                }
            }
        }
        $i++
    }
    return -1
}

function ConvertFrom-TlFlowMap {
    param([string]$Raw)
    $v = $Raw.Trim()
    $map = @{}
    if ($v.Length -lt 2 -or -not $v.StartsWith('{') -or -not $v.EndsWith('}')) { return $map }
    $inner = $v.Substring(1, $v.Length - 2).Trim()
    if (-not $inner) { return $map }
    foreach ($entry in (Split-TlFlowItems $inner)) {
        $e = $entry.Trim()
        if (-not $e) { continue }
        $ci = Find-TlKeyColon $e
        if ($ci -eq -1) { $ci = $e.IndexOf(':') }
        if ($ci -le 0) { continue }
        $kr = Unquote-TlYamlScalar $e.Substring(0, $ci)
        $vr = Unquote-TlYamlScalar $e.Substring($ci + 1)
        $map[$kr] = $vr
    }
    return $map
}

function Get-TlSubsystems {
    param([string]$MemRoot)
    $subFile = Join-Path $MemRoot 'subsystems.yml'
    if (-not (Test-Path -LiteralPath $subFile -PathType Leaf)) { return @() }
    $raw = [System.IO.File]::ReadAllText($subFile, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
    $lines = $raw -split "\r?\n"
    if ($raw.EndsWith("`n") -and $lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
        $lines = $lines[0..($lines.Count - 2)]
    }

    $result = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $emitItem = {
        param([string]$AdRaw)
        $ad = $AdRaw.Trim()
        if (-not $ad) { return }
        if ($ad.StartsWith('{')) {
            $fmap = ConvertFrom-TlFlowMap $ad
            $nm = if ($fmap.ContainsKey('name') -and $fmap['name']) { $fmap['name'] }
                  elseif ($fmap.ContainsKey('slug') -and $fmap['slug']) { $fmap['slug'] }
                  elseif ($fmap.ContainsKey('id') -and $fmap['id']) { $fmap['id'] }
                  else { '' }
            if ($nm -and $seen.Add($nm)) { $result.Add($nm) }
            return
        }
        $sc = Find-TlKeyColon $ad
        if ($sc -gt 0) {
            $sk = Unquote-TlYamlScalar $ad.Substring(0, $sc)
            $sv = Unquote-TlYamlScalar $ad.Substring($sc + 1)
            if (($sk -in @('name', 'slug', 'id')) -and $sv -and $seen.Add($sv)) { $result.Add($sv) }
        } else {
            $nm = Unquote-TlYamlScalar $ad
            if ($nm -and $seen.Add($nm)) { $result.Add($nm) }
        }
    }

    $hasSub = $false; $inSub = $false; $isList = $false; $mapInd = -1

    foreach ($line in $lines) {
        $rl = Strip-TlYamlComment $line
        if (-not $rl.Trim()) { continue }
        $ci = Get-TlIndent $line
        $st = $rl.Substring($ci)
        $cpos = Find-TlKeyColon $st

        if ($ci -eq 0 -and $cpos -gt 0 -and (Unquote-TlYamlScalar $st.Substring(0, $cpos)) -eq 'subsystems') {
            $hasSub = $true
            $vr = $st.Substring($cpos + 1).Trim()
            if ($vr.StartsWith('[') -and $vr.EndsWith(']')) {
                $inner = $vr.Substring(1, $vr.Length - 2).Trim()
                if ($inner) {
                    foreach ($p in (Split-TlFlowItems $inner)) {
                        & $emitItem $p
                    }
                }
                return $result.ToArray()
            }
            $inSub = $true
            continue
        }

        if ($hasSub -and $inSub) {
            if ($ci -eq 0 -and -not $st.StartsWith('- ') -and $st -ne '-') { break }
            if ($st.StartsWith('- ')) {
                $isList = $true
                & $emitItem $st.Substring(2)
            } elseif ($cpos -gt 0) {
                $sk = Unquote-TlYamlScalar $st.Substring(0, $cpos)
                $sv = Unquote-TlYamlScalar $st.Substring($cpos + 1)
                if ($isList) {
                    if (($sk -in @('name', 'slug', 'id')) -and $sv -and $seen.Add($sv)) { $result.Add($sv) }
                } else {
                    if ($mapInd -eq -1 -or $ci -eq $mapInd) {
                        $mapInd = $ci
                        if ($sk -and $seen.Add($sk)) { $result.Add($sk) }
                    }
                }
            }
        }
    }

    if (-not $hasSub) {
        foreach ($line in $lines) {
            $rl = Strip-TlYamlComment $line
            if (-not $rl.Trim() -or (Get-TlIndent $line) -ne 0) { continue }
            if ($rl.StartsWith('- ')) {
                & $emitItem $rl.Substring(2)
            }
        }
    }

    return $result.ToArray()
}

function Find-TlMemoryIndexPs1 {
    $candidates = @()
    if ($env:ADLC_MEMORY_INDEX) { $candidates += $env:ADLC_MEMORY_INDEX }
    if ($script:PROJECT_ROOT) {
        $candidates += (Join-Path $script:PROJECT_ROOT '.agents/skills/memory-tools/scripts/powershell/memory-index.ps1')
    }
    $candidates += '.agents/skills/memory-tools/scripts/powershell/memory-index.ps1'
    if ($HOME) {
        $candidates += (Join-Path $HOME '.agents/skills/memory-tools/scripts/powershell/memory-index.ps1')
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) {
            return $c
        }
    }
    return $null
}

function Format-NormalizedCdrContent {
    param(
        [string]$SrcFile,
        [string]$SubSystem,
        [string]$Scope,
        [string]$Verifier,
        [bool]$ExplicitVerifier,
        [string]$NowUtc
    )

    $raw = [System.IO.File]::ReadAllText($SrcFile, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
    $raw = $raw.Replace("`r`n", "`n").Replace("`r", "`n")
    $lines = if ($raw.Length -eq 0) {
        @()
    } else {
        $split = $raw -split "`n"
        if ($raw.EndsWith("`n") -and $split.Count -gt 0 -and $split[$split.Count - 1] -eq '') {
            if ($split.Count -eq 1) { @() } else { $split[0..($split.Count - 2)] }
        } else {
            $split
        }
    }

    $escVer = $Verifier.Replace('\', '\\').Replace('"', '\"')
    $escNow = $NowUtc.Replace('\', '\\').Replace('"', '\"')
    $verEntry = "  - { by: `"$escVer`", at: `"$escNow`" }"

    $out = [System.Collections.Generic.List[string]]::new()
    $n = $lines.Count
    $hasFm = $false
    $fmEnd = -1
    if ($n -ge 2 -and $lines[0] -cmatch '^---[ \t]*$') {
        for ($i = 1; $i -lt $n; $i++) {
            if ($lines[$i] -cmatch '^(---|\.\.\.)[ \t]*$') {
                $hasFm = $true
                $fmEnd = $i
                break
            }
        }
    }

    if (-not $hasFm) {
        $out.Add('---')
        $out.Add('type: CDR')
        $out.Add('status: stable')
        $out.Add("x-adlc-sub-system: $SubSystem")
        $out.Add("x-adlc-scope: $Scope")
        $out.Add('verified:')
        $out.Add($verEntry)
        $out.Add('---')
        foreach ($l in $lines) { $out.Add($l) }
        return ($out -join "`n") + "`n"
    }

    $seenType = $false; $seenStatus = $false; $seenSub = $false; $seenScope = $false; $seenVer = $false
    $out.Add('---')
    $i = 1
    while ($i -lt $fmEnd) {
        $line = $lines[$i]
        $ci = Get-TlIndent $line
        $rl = Strip-TlYamlComment $line
        if ($ci -eq 0 -and $rl -cmatch '^[A-Za-z0-9_-]+:') {
            $cpos = $rl.IndexOf(':')
            $key = $rl.Substring(0, $cpos)
            $val = $rl.Substring($cpos + 1).Trim()

            if ($key -eq 'type') {
                $out.Add('type: CDR')
                $seenType = $true
                $i++
                continue
            }
            if ($key -eq 'status') {
                $out.Add('status: stable')
                $seenStatus = $true
                $i++
                continue
            }
            if ($key -eq 'x-adlc-sub-system') {
                $out.Add("x-adlc-sub-system: $SubSystem")
                $seenSub = $true
                $i++
                continue
            }
            if ($key -eq 'x-adlc-scope') {
                $out.Add("x-adlc-scope: $Scope")
                $seenScope = $true
                $i++
                continue
            }
            if ($key -eq 'verified') {
                $seenVer = $true
                $out.Add('verified:')
                if ($val -eq '') {
                    $itemCnt = 0
                    $i++
                    while ($i -lt $fmEnd) {
                        $nline = $lines[$i]
                        $nci = Get-TlIndent $nline
                        $nrl = (Strip-TlYamlComment $nline).Trim()
                        if (-not $nrl) { $i++; continue }
                        if ($nci -eq 0 -and -not $nrl.StartsWith('- ') -and $nrl -ne '-') { break }
                        $out.Add($nline)
                        $itemCnt++
                        $i++
                    }
                    if ($ExplicitVerifier -or $itemCnt -eq 0) {
                        $out.Add($verEntry)
                    }
                    continue
                } elseif ($val.StartsWith('[') -and $val.EndsWith(']')) {
                    $inner = $val.Substring(1, $val.Length - 2).Trim()
                    $itemCnt = 0
                    if ($inner) {
                        foreach ($fe in (Split-TlFlowItems $inner)) {
                            $t = $fe.Trim()
                            if ($t) {
                                $out.Add("  - $t")
                                $itemCnt++
                            }
                        }
                    }
                    if ($ExplicitVerifier -or $itemCnt -eq 0) {
                        $out.Add($verEntry)
                    }
                    $i++
                    continue
                } else {
                    # Legacy bare scalar -> normalize to OKF v0.3 list
                    $out.Add($verEntry)
                    $i++
                    continue
                }
            }
        }
        $out.Add($line)
        $i++
    }

    if (-not $seenType)   { $out.Add('type: CDR') }
    if (-not $seenStatus) { $out.Add('status: stable') }
    if (-not $seenSub)    { $out.Add("x-adlc-sub-system: $SubSystem") }
    if (-not $seenScope)  { $out.Add("x-adlc-scope: $Scope") }
    if (-not $seenVer) {
        $out.Add('verified:')
        $out.Add($verEntry)
    }
    $out.Add('---')
    for ($j = $fmEnd + 1; $j -lt $n; $j++) {
        $out.Add($lines[$j])
    }
    return ($out -join "`n") + "`n"
}

function Invoke-PromoteLocalCdr {
    param([string[]]$CliArgs = @())

    $draftFile = ''
    $subSystem = ''
    $scope = ''
    $verifier = ''

    $idx = 0
    while ($idx -lt $CliArgs.Count) {
        $tok = [string]$CliArgs[$idx]
        switch ($tok) {
            { $_ -in @('--draft', '--promote-local') } {
                if (($idx + 1) -ge $CliArgs.Count) {
                    [Console]::Error.WriteLine("ERROR: $tok requires a value")
                    return 2
                }
                $draftFile = [string]$CliArgs[$idx + 1]
                $idx += 2
            }
            '--sub-system' {
                if (($idx + 1) -ge $CliArgs.Count) {
                    [Console]::Error.WriteLine("ERROR: $tok requires a value")
                    return 2
                }
                $subSystem = [string]$CliArgs[$idx + 1]
                $idx += 2
            }
            '--scope' {
                if (($idx + 1) -ge $CliArgs.Count) {
                    [Console]::Error.WriteLine("ERROR: $tok requires a value")
                    return 2
                }
                $scope = [string]$CliArgs[$idx + 1]
                $idx += 2
            }
            '--verifier' {
                if (($idx + 1) -ge $CliArgs.Count) {
                    [Console]::Error.WriteLine("ERROR: $tok requires a value")
                    return 2
                }
                $verifier = [string]$CliArgs[$idx + 1]
                $idx += 2
            }
            default {
                if (-not $draftFile -and -not $tok.StartsWith('--')) {
                    $draftFile = $tok
                    $idx++
                } else {
                    [Console]::Error.WriteLine("ERROR: unknown argument to --promote-local: $tok")
                    return 2
                }
            }
        }
    }

    if (-not $draftFile) {
        [Console]::Error.WriteLine('ERROR: --promote-local requires a draft file path')
        return 1
    }
    if (-not (Test-Path -LiteralPath $draftFile -PathType Leaf)) {
        [Console]::Error.WriteLine("ERROR: draft file not found: $draftFile")
        return 1
    }
    if (-not $subSystem) {
        [Console]::Error.WriteLine('ERROR: --sub-system is required')
        return 1
    }
    if ($subSystem -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_-]*$') {
        [Console]::Error.WriteLine("ERROR: invalid --sub-system name: $subSystem")
        return 1
    }
    if ($scope -cne 'project' -and $scope -cne 'org-candidate') {
        $dispScope = if ($scope) { $scope } else { 'empty' }
        [Console]::Error.WriteLine("ERROR: --scope must be 'project' or 'org-candidate' (got '$dispScope')")
        return 1
    }
    if ($verifier -match '[\r\n]') {
        [Console]::Error.WriteLine('ERROR: --verifier must not contain newline or carriage-return characters')
        return 1
    }
    $nowUtc = if ($env:ADLC_NOW_UTC) { $env:ADLC_NOW_UTC } else { [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    if ($nowUtc -match '[\r\n]') {
        [Console]::Error.WriteLine('ERROR: ADLC_NOW_UTC must not contain newline or carriage-return characters')
        return 1
    }

    $fname = [System.IO.Path]::GetFileName($draftFile)
    if ($fname -cnotmatch '^CDR-[a-z0-9][a-z0-9-]*\.md$') {
        [Console]::Error.WriteLine("ERROR: draft filename must be slug-only CDR-<slug>.md (got '$fname')")
        return 1
    }
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($fname)
    $slug = $stem.Substring(4)
    if ($slug -cnotmatch '[a-z]') {
        [Console]::Error.WriteLine("ERROR: numeric CDR filenames are forbidden; use a descriptive slug (got '$fname')")
        return 1
    }
    if ($slug.Length -gt 60) {
        [Console]::Error.WriteLine("ERROR: CDR slug exceeds 60 characters: $fname")
        return 1
    }
    if ($slug -cmatch '^(lightweight-[a-z0-9-]*draft|promoted-from-|placeholder-)') {
        [Console]::Error.WriteLine("ERROR: boilerplate CDR slug is forbidden: $fname")
        return 1
    }

    Resolve-TlBaseDirs

    $subYml = Join-Path $script:MEMORY_ROOT 'subsystems.yml'
    if (Test-Path -LiteralPath $subYml -PathType Leaf) {
        $declared = @(Get-TlSubsystems -MemRoot $script:MEMORY_ROOT)
        if ($declared.Count -gt 0 -and ($declared -cnotcontains $subSystem)) {
            [Console]::Error.WriteLine("ERROR: sub-system '$subSystem' is not declared in $subYml")
            return 1
        }
    }

    $destDir = Join-Path $script:PROJECT_CDR_DIR $subSystem
    $destFile = Join-Path $destDir $fname
    if (Test-Path -LiteralPath $destFile) {
        [Console]::Error.WriteLine("ERROR: destination CDR already exists: $destFile")
        return 1
    }

    $explicitVer = -not [string]::IsNullOrWhiteSpace($verifier)
    $effectiveVer = if ($explicitVer) { $verifier } else { 'process:team-levelup' }

    $normalized = Format-NormalizedCdrContent -SrcFile $draftFile -SubSystem $subSystem -Scope $scope `
        -Verifier $effectiveVer -ExplicitVerifier $explicitVer -NowUtc $nowUtc

    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        [void](New-Item -ItemType Directory -Force -Path $destDir)
    }
    $tmpFile = Join-Path $destDir ".$fname.$([System.Guid]::NewGuid().ToString('N').Substring(0,8)).tmp"
    try {
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($tmpFile, $normalized, $utf8NoBom)
        if (-not $IsWindows) {
            try { & chmod 0644 $tmpFile 2>$null } catch {}
        }
        [System.IO.File]::Move($tmpFile, $destFile, $true)
    } catch {
        if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
        throw
    }

    Remove-Item -LiteralPath $draftFile -Force

    $reindexed = $false
    $memIdx = Find-TlMemoryIndexPs1
    if ($memIdx) {
        try {
            & $memIdx --root $script:MEMORY_ROOT --family cdr *> $null
            if ($LASTEXITCODE -eq 0) { $reindexed = $true }
        } catch {
            $reindexed = $false
        }
    }

    $payload = [ordered]@{
        promoted   = $destFile
        id         = $stem
        sub_system = $subSystem
        scope      = $scope
        reindexed  = $reindexed
    }
    Write-Output ($payload | ConvertTo-Json -Compress)
    return 0
}

function Get-UpstreamCandidates {
    param([string]$CdrDir = '')
    if (-not $script:PROJECT_CDR_DIR -or -not $script:PROJECT_ROOT) {
        Resolve-TlBaseDirs
    }
    if (-not $CdrDir) { $CdrDir = $script:PROJECT_CDR_DIR }
    if (-not (Test-Path -LiteralPath $CdrDir -PathType Container)) { return @() }

    $skipNames = @('index.md', 'cdr.md', 'log.md', 'memory.md', 'readme.md')
    $archStatuses = @('deprecated', 'superseded', 'archived', 'rejected', 'obsolete', 'withdrawn', 'retired')
    $cdrDirCanon = Resolve-TlRealDir $CdrDir
    if (-not $cdrDirCanon) { return @() }
    $cdrDirNorm = $cdrDirCanon.Replace('\', '/').TrimEnd('/')
    $projRootCanon = if ($script:PROJECT_ROOT -and (Test-Path -LiteralPath $script:PROJECT_ROOT -PathType Container)) {
        Resolve-TlRealDir $script:PROJECT_ROOT
    } else {
        $script:PROJECT_ROOT
    }
    $projRootNorm = if ($projRootCanon) { $projRootCanon.Replace('\', '/').TrimEnd('/') } else { '' }

    $files = @(Get-ChildItem -LiteralPath $cdrDirCanon -File -Recurse -Filter '*.md' -ErrorAction SilentlyContinue |
        ForEach-Object { $_.FullName.Replace('\', '/') })
    [System.Array]::Sort($files, [System.StringComparer]::Ordinal)

    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($fp in $files) {
        $relCdr = if ($fp.StartsWith("$cdrDirNorm/")) { $fp.Substring($cdrDirNorm.Length + 1) } else { $fp }
        $parts = $relCdr -split '/'
        $skip = $false
        foreach ($p in $parts) {
            if ($p.StartsWith('.')) { $skip = $true; break }
        }
        if ($skip) { continue }
        $bn = $parts[$parts.Count - 1].ToLowerInvariant()
        if ($skipNames -contains $bn) { continue }

        $raw = [System.IO.File]::ReadAllText($fp, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
        $raw = $raw.Replace("`r`n", "`n").Replace("`r", "`n")
        $lines = $raw -split "`n"
        if ($raw.EndsWith("`n") -and $lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
            $lines = $lines[0..($lines.Count - 2)]
        }

        $hasFm = $false; $fmEnd = -1
        if ($lines.Count -ge 2 -and $lines[0] -cmatch '^---[ \t]*$') {
            for ($i = 1; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -cmatch '^(---|\.\.\.)[ \t]*$') { $hasFm = $true; $fmEnd = $i; break }
            }
        }
        if (-not $hasFm) { continue }

        $fm = @{}
        $isUpstreamed = $false
        for ($i = 1; $i -lt $fmEnd; $i++) {
            if ((Get-TlIndent $lines[$i]) -ne 0) { continue }
            $rl = Strip-TlYamlComment $lines[$i]
            if ($rl -cnotmatch '^[A-Za-z0-9_-]+:') { continue }
            $cpos = $rl.IndexOf(':')
            $k = $rl.Substring(0, $cpos)
            $rawV = $rl.Substring($cpos + 1).Trim()
            $val = Unquote-TlYamlScalar $rawV
            $fm[$k] = $val

            if ($k -eq 'x-adlc-upstreamed') {
                $lv = $val.ToLowerInvariant()
                if ($rawV -ne '') {
                    if ($lv -ne '' -and $lv -ne 'false' -and $lv -ne 'no' -and $lv -ne '0') {
                        $isUpstreamed = $true
                    }
                } else {
                    for ($j = $i + 1; $j -lt $fmEnd; $j++) {
                        $nrl = Strip-TlYamlComment $lines[$j]
                        if (-not $nrl.Trim()) { continue }
                        if ((Get-TlIndent $lines[$j]) -gt 0) { $isUpstreamed = $true }
                        break
                    }
                }
            }
        }

        $scopeVal = if ($fm.ContainsKey('x-adlc-scope')) { ([string]$fm['x-adlc-scope']).ToLowerInvariant() } else { '' }
        if ($scopeVal -ne 'org-candidate') { continue }
        if ($isUpstreamed) { continue }

        $rawSt = if ($fm.ContainsKey('status')) { ([string]$fm['status']).ToLowerInvariant() } else { '' }
        $supBy = if ($fm.ContainsKey('superseded_by') -and $fm['superseded_by']) { [string]$fm['superseded_by'] }
                 elseif ($fm.ContainsKey('superseded-by') -and $fm['superseded-by']) { [string]$fm['superseded-by'] }
                 else { '' }
        if (($archStatuses -contains $rawSt) -or $supBy) { continue }

        $fname = $parts[$parts.Count - 1]
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($fname)
        $recId = if ($fm.ContainsKey('id') -and $fm['id']) { [string]$fm['id'] } else { $stem }

        $firstH1 = ''
        for ($i = $fmEnd + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -cmatch '^#[ \t]+(.+)$') {
                $firstH1 = $Matches[1].TrimEnd()
                break
            }
        }
        $title = if ($fm.ContainsKey('title') -and $fm['title']) { [string]$fm['title'] }
                 elseif ($firstH1) { $firstH1 }
                 else { $recId }
        $dirSub = if ($parts.Count -gt 1) { $parts[0] } else { '' }
        $subSys = if ($fm.ContainsKey('x-adlc-sub-system') -and $fm['x-adlc-sub-system']) { [string]$fm['x-adlc-sub-system'] }
                  elseif ($fm.ContainsKey('sub_system') -and $fm['sub_system']) { [string]$fm['sub_system'] }
                  else { $dirSub }
        $stOut = if ($fm.ContainsKey('status') -and $fm['status']) { [string]$fm['status'] } else { 'stable' }
        $useWhen = if ($fm.ContainsKey('x-adlc-use-when') -and $fm['x-adlc-use-when']) { [string]$fm['x-adlc-use-when'] }
                   elseif ($fm.ContainsKey('use_when') -and $fm['use_when']) { [string]$fm['use_when'] }
                   elseif ($fm.ContainsKey('description') -and $fm['description']) { [string]$fm['description'] }
                   else { '' }

        $disp = if ($projRootNorm -and $fp.StartsWith("$projRootNorm/")) {
            $fp.Substring($projRootNorm.Length + 1)
        } else {
            $fp
        }

        $clean = { param([string]$s) ($s -replace '[\t\r\n]+', ' ') }
        $results.Add([ordered]@{
            id         = (& $clean $recId)
            title      = (& $clean $title)
            path       = (& $clean $disp)
            sub_system = (& $clean $subSys)
            scope      = 'org-candidate'
            status     = (& $clean $stOut)
            use_when   = (& $clean $useWhen)
        })
    }

    return $results.ToArray()
}

function Get-UpstreamCandidatesJson {
    param([string]$CdrDir = '')
    $items = @(Get-UpstreamCandidates -CdrDir $CdrDir)
    if ($items.Count -eq 0) { return '[]' }
    return ($items | ConvertTo-Json -Compress -AsArray)
}

###############################################################################
# 5. ADLC BRANCH READ/WRITE
###############################################################################

function Read-AdlcFile {
    param([string]$Td, [string]$Path)
    if (-not $Td) { $Td = $script:TEAM_AI_DIRECTIVES }
    $out = @(git -C $Td show "$($script:ADLC_BRANCH):$Path" 2>$null)
    if ($LASTEXITCODE -ne 0) { return '' }
    return ($out -join "`n")
}

function Write-AdlcFile {
    param([string]$Td, [string]$Path, [string]$Content)
    if (-not $Td) { $Td = $script:TEAM_AI_DIRECTIVES }
    git -C $Td worktree add $script:ADLC_WORKTREE $script:ADLC_BRANCH *> $null
    if ($LASTEXITCODE -ne 0) {
        git -C $Td worktree add --force $script:ADLC_WORKTREE $script:ADLC_BRANCH *> $null
    }
    $dest = Join-Path $script:ADLC_WORKTREE $Path
    New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
    Set-Content -LiteralPath $dest -Value $Content -NoNewline
    git -C $script:ADLC_WORKTREE add $Path *> $null
    git -C $script:ADLC_WORKTREE commit -m "team-levelup: update $Path" *> $null
    git -C $script:ADLC_WORKTREE push origin $script:ADLC_BRANCH *> $null
    git -C $Td worktree remove $script:ADLC_WORKTREE *> $null
}

###############################################################################
# 6. CDR INDEX GENERATION (ADLC ORPHAN BRANCH)
###############################################################################

function Regenerate-CdrIndex {
    param([string]$Td)
    if (-not $Td) { $Td = $script:TEAM_AI_DIRECTIVES }
    $indexPath = 'drafts/cdr/cdr.md'

    $today = Get-Date -Format 'yyyy-MM-dd'

    $entries = ''
    $count = 0

    $files = @(git -C $Td ls-tree --name-only $script:ADLC_BRANCH 'drafts/cdr/' 2>$null)
    foreach ($f in ($files | Sort-Object)) {
        if ($f -cnotmatch '\.md$') { continue }
        $id = [IO.Path]::GetFileNameWithoutExtension($f)
        $content = Read-AdlcFile $Td $f

        $target = Get-Field $content '^### Target Module:' 0
        $target = $target -replace '`', ''
        if ($target.Length -gt 40) { $target = $target.Substring(0, 40) }
        $type = Get-Field $content '^### Context Type:' 20
        $status = (Get-Field $content '^### Status:' 12) -replace '\*\*', ''
        $created = Get-Field $content '^### Date:' 10
        $verified = Get-Field $content '^verified:' 10
        $age = Get-Field $content '^age_days:' 5
        $descriptor = Get-Field $content '^### Descriptor:' 60

        if (-not $created) { $created = $today }
        if (-not $verified) { $verified = '-' }
        if (-not $age) { $age = '-' }

        $entries += "| $id | $(If($target){$target}else{' '}) | $(If($type){$type}else{' '}) | $(If($status){$status}else{'Discovered'}) | $created | $verified | $age | $(If($descriptor){$descriptor}else{' '}) |`n"
        $count++
    }

    $indexContent = @"
# Context Directive Records

Context Directive Records (CDRs) track proposed and accepted contributions to team-ai-directives.

## CDR Index

| ID | Target Module | Type | Status | Created | Verified | Age | Descriptor |
|----|---------------|------|--------|---------|----------|-----|------------|
$entries
**Stats**: $count entries | Last Updated: $today
"@
    # the bash twin's echo adds the final newline; Set-Content -NoNewline does not
    $indexContent += "`n"

    Write-AdlcFile $Td $indexPath $indexContent
    return $indexPath
}

# Extract the first line matching a ^header pattern, strip the header, cap
# the length (parity with the bash twin's grep -m1 | sed | head -c pipeline).
# Cap 0 or negative = uncapped.
function Get-Field {
    param([string]$Content, [string]$Pattern, [int]$Cap)
    foreach ($line in ($Content -split "`n")) {
        if ($line -cmatch $Pattern) {
            $v = ($line -creplace $Pattern, '').Trim()
            if ($Cap -gt 0 -and $v.Length -gt $Cap) { $v = $v.Substring(0, $Cap) }
            return $v
        }
    }
    return ''
}

###############################################################################
# 7. SIGNAL GATE VALIDATION
###############################################################################

function Invoke-SignalGate {
    param([string]$File)
    $reasons = @()

    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) {
        return 'SKIP: no evidence'
    }
    $content = Get-Content -Raw -LiteralPath $File
    if ($content -imatch 'project-specific|only applies to this project|single project') { $reasons += 'project-specific' }
    if ($content -imatch 'duplicate of|overlaps with existing|already in team-ai-directives') { $reasons += 'duplicate' }
    if ($content -cnotmatch '(src/|lib/|test/|docs/|commit|file)') { $reasons += 'no evidence' }
    if ($content -imatch 'low value|nice-to-have|minor convenience') { $reasons += 'low value' }

    if ($reasons.Count -gt 0) {
        return "SKIP: $($reasons -join ' ')"
    }
    return 'PASS'
}

###############################################################################
# CLI ENTRY (only when executed directly, never when dot-sourced)
###############################################################################

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -gt 0) {
        switch ([string]$args[0]) {
            '--json' {
                Output-Json
            }
            '--mint-cdr' {
                $null = Resolve-TeamLevelupPaths
                $t = if ($args.Count -ge 2) { [string]$args[1] } else { '' }
                $ns = if ($args.Count -ge 3) { [string]$args[2] } else { '' }
                $td = if ($args.Count -ge 4) { [string]$args[3] } else { '' }
                $res = Get-MintCdrSlug -Title $t -Namespace $ns -Td $td
                if (-not $res) { exit 1 }
                Write-Output $res
            }
            '--promote-local' {
                $rest = if ($args.Count -gt 1) { [string[]]$args[1..($args.Count - 1)] } else { @() }
                $rc = Invoke-PromoteLocalCdr -CliArgs $rest
                exit $rc
            }
            '--list-upstream' {
                Resolve-TlBaseDirs
                Write-Output (Get-UpstreamCandidatesJson -CdrDir $script:PROJECT_CDR_DIR)
            }
            '--index' {
                $null = Resolve-TeamLevelupPaths
                Regenerate-CdrIndex $(if ($args.Count -ge 2) { [string]$args[1] } else { '' })
            }
            '--signal-gate' {
                if ($args.Count -lt 2) {
                    [Console]::Error.WriteLine('ERROR: --signal-gate requires a file path')
                    exit 1
                }
                $verdict = Invoke-SignalGate ([string]$args[1])
                Write-Output $verdict
                if ($verdict -eq 'PASS') { exit 0 } else { exit 1 }
            }
            default {
                [Console]::Error.WriteLine("ERROR: unknown argument: $($args[0])")
                exit 2
            }
        }
    }
}
