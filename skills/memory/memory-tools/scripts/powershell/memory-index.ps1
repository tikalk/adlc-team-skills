#Requires -Version 7.0
<#
.SYNOPSIS
    Pure PowerShell deterministic OKF v0.3 Index Compiler for ADLC memory-tools.
    Zero Python dependencies; zero skills -> adlc-cli coupling.
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

$RootArg = $null
$DirectivesArg = $null
$Family = 'all'
$CheckMode = $false

$i = 0
while ($i -lt $args.Count) {
    switch ($args[$i]) {
        '--root' {
            $RootArg = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { $null }
            $i += 2
        }
        '--directives' {
            $DirectivesArg = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { $null }
            $i += 2
        }
        '--family' {
            $Family = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { 'all' }
            $i += 2
        }
        '--check' {
            $CheckMode = $true
            $i += 1
        }
        { $_ -in @('-h', '--help') } {
            [Console]::WriteLine('usage: memory-index.ps1 [--root <dir>] [--directives <dir>] [--family adr|pdr|chdr|cdr|org|all] [--check]')
            exit 0
        }
        default {
            [Console]::Error.WriteLine("error: unknown argument: $($args[$i])")
            exit 2
        }
    }
}

$BundleFamilies = @('adr', 'pdr', 'chdr', 'cdr')
$AllFamilyChoices = @('adr', 'pdr', 'chdr', 'cdr', 'org', 'all')
if ($Family -notin $AllFamilyChoices) {
    [Console]::Error.WriteLine("error: unsupported family: $Family")
    exit 2
}

$FamilyTitles = @{
    adr  = 'Architecture Decision Records (ADR)'
    pdr  = 'Product Decision Records (PDR)'
    chdr = 'Change Decision Records (ChDR)'
    cdr  = 'Context Directive Records (CDR)'
}

$ArchivedStatuses = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('deprecated', 'superseded', 'archived', 'rejected', 'obsolete', 'withdrawn', 'retired'),
    [System.StringComparer]::OrdinalIgnoreCase
)
$SkipFilenames = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('index.md', 'log.md', 'memory.md'),
    [System.StringComparer]::OrdinalIgnoreCase
)

function Escape-MiCell {
    param($Value)
    if ($null -eq $Value) { return '' }
    $s = ([string]$Value).Replace("`r`n", "`n").Replace("`r", "`n")
    $s = [regex]::Replace($s, '\s+', ' ').Trim()
    return $s.Replace('|', '\|')
}

function Get-MiFirstHeading {
    param([string]$Body)
    if (-not $Body) { return '' }
    foreach ($line in ($Body -split "\r?\n")) {
        if ($line -match '^#\s+(.+?)\s*$') { return $Matches[1].Trim() }
    }
    return ''
}

function Get-MiIdSortKey {
    param([string]$RecordId, [string]$RelPath)
    if ($RecordId -match '^([A-Za-z-]+?)(\d+)$') {
        $pfx = $Matches[1].ToLowerInvariant()
        $num = ([long]$Matches[2]).ToString('D20')
        return "$pfx`t1`t$num`t$RecordId`t$RelPath"
    }
    return "$($RecordId.ToLowerInvariant())`t0`t00000000000000000000`t$RecordId`t$RelPath"
}

function Get-MiOrderedSubsystems {
    param([string[]]$Discovered, [string[]]$Canonical)
    $canonIdx = @{}
    for ($idx = 0; $idx -lt $Canonical.Count; $idx++) {
        if (-not $canonIdx.ContainsKey($Canonical[$idx])) { $canonIdx[$Canonical[$idx]] = $idx }
    }
    $unique = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($s in $Discovered) { if ($s) { [void]$unique.Add($s) } }
    $list = @($unique)
    return @($list | Sort-Object -Property @(
        { if ($canonIdx.ContainsKey($_)) { 0 } else { 1 } },
        { if ($canonIdx.ContainsKey($_)) { $canonIdx[$_] } else { 0 } },
        { $_.ToLowerInvariant() },
        { $_ }
    ))
}

function Get-MiLatestVerifiedDate {
    param($Fm)
    if (-not ($Fm -is [System.Collections.IDictionary]) -or -not $Fm.Contains('verified')) { return $null }
    $verified = $Fm['verified']
    $best = $null
    if ($verified -is [System.Collections.IEnumerable] -and -not ($verified -is [string]) -and -not ($verified -is [System.Collections.IDictionary])) {
        foreach ($entry in $verified) {
            $dt = $null
            if ($entry -is [System.Collections.IDictionary]) { $dt = ConvertTo-McIsoDateTimeOffset $entry['at'] }
            elseif ($entry -is [string]) { $dt = ConvertTo-McIsoDateTimeOffset $entry }
            if ($null -ne $dt -and ($null -eq $best -or $dt -gt $best)) { $best = $dt }
        }
        return $best
    }
    return (ConvertTo-McIsoDateTimeOffset $verified)
}

function Format-MiDate {
    param($Value)
    $dt = ConvertTo-McIsoDateTimeOffset $Value
    if ($null -ne $dt) { return $dt.UtcDateTime.ToString('yyyy-MM-dd') }
    if ($Value -is [string] -and $Value.Trim() -match '^(\d{4}-\d{2}-\d{2})') { return $Matches[1] }
    return '—'
}

function Get-MiHumanizeDirName {
    param([string]$Name)
    $parts = ($Name -split '[-_]+') | Where-Object { $_ }
    $words = foreach ($p in $parts) {
        $p.Substring(0, 1).ToUpperInvariant() + $p.Substring(1).ToLowerInvariant()
    }
    return ($words -join ' ')
}

function Get-MiRelPosix {
    param([string]$FullPath, [string]$BaseDir)
    $rel = [System.IO.Path]::GetRelativePath($BaseDir, $FullPath)
    return $rel.Replace('\', '/')
}

$needBundle = $Family -ne 'org'
$needDirectives = ($null -ne $DirectivesArg) -and ($Family -in @('all', 'org', 'cdr'))

if ($Family -eq 'org' -and -not $DirectivesArg) {
    [Console]::Error.WriteLine('error: --family org requires --directives <dir>')
    exit 2
}

$bundleRoot = $null
if ($needBundle) {
    if ($RootArg) {
        if (-not (Test-Path -LiteralPath $RootArg -PathType Container)) {
            [Console]::Error.WriteLine("error: memory root does not exist: $RootArg")
            exit 2
        }
        $bundleRoot = Resolve-McRealPath $RootArg
    } else {
        $rr = Resolve-MemoryRoot -Cwd (Get-Location).Path
        $bundleRoot = if ($rr.Root) { $rr.Root } else { $null }
        if (-not $bundleRoot -and -not $needDirectives) {
            [Console]::Error.WriteLine('error: could not resolve memory root (pass --root <dir>)')
            exit 2
        }
    }
}

$directivesRoot = $null
if ($needDirectives) {
    if (-not (Test-Path -LiteralPath $DirectivesArg -PathType Container)) {
        [Console]::Error.WriteLine("error: directives root does not exist: $DirectivesArg")
        exit 2
    }
    $directivesRoot = Resolve-McRealPath $DirectivesArg
}

$planned = [ordered]@{}
$todayUtc = [DateTime]::UtcNow.Date

# ---------------------------------------------------------------------------
# Bundle compilation
# ---------------------------------------------------------------------------

if ($bundleRoot) {
    $canonicalSubsystems = Get-OkfSubsystems -BundleRoot $bundleRoot
    $familyStats = [ordered]@{}

    foreach ($fam in $BundleFamilies) {
        $famDir = Join-Path $bundleRoot $fam
        if (-not (Test-Path -LiteralPath $famDir -PathType Container)) { continue }

        $subDirs = @(Get-ChildItem -LiteralPath $famDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { -not $_.Name.StartsWith('.') } |
            Sort-Object -Property @{ Expression = { $_.Name.ToLowerInvariant() } }, @{ Expression = { $_.Name } })

        $recs = [System.Collections.Generic.List[object]]::new()
        $mdFiles = @(Get-ChildItem -LiteralPath $famDir -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue |
            Sort-Object -Property { Get-MiRelPosix $_.FullName $famDir })

        foreach ($f in $mdFiles) {
            $rel = Get-MiRelPosix $f.FullName $famDir
            $parts = $rel -split '/'
            if ($parts | Where-Object { $_.StartsWith('.') }) { continue }
            if ($SkipFilenames.Contains($f.Name) -or $f.Name.Equals("$fam.md", [System.StringComparison]::OrdinalIgnoreCase)) { continue }

            $dirSub = if ($parts.Count -gt 1) { $parts[0] } else { $null }
            $rawText = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
            $parsed = ConvertFrom-OkfFrontmatter -Text $rawText
            $fm = $parsed.Frontmatter
            $body = $parsed.Body

            $stem = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
            $recId = if ($fm['id']) { ([string]$fm['id']).Trim() } elseif ($fm['cdr_ref']) { ([string]$fm['cdr_ref']).Trim() } else { $stem }
            $firstH1 = Get-MiFirstHeading $body
            $title = if ($fm['title']) { ([string]$fm['title']).Trim() } elseif ($firstH1) { $firstH1 } else { $recId }
            $rawStatus = if ($fm['status']) { ([string]$fm['status']).Trim() } else { 'active' }
            $supBy = if ($fm['superseded_by']) { ([string]$fm['superseded_by']).Trim() } else { '' }
            $isArch = $ArchivedStatuses.Contains($rawStatus) -or ([bool]$supBy)

            $fmSub = if ($fm['x-adlc-sub-system']) { $fm['x-adlc-sub-system'] } elseif ($fm['sub_system']) { $fm['sub_system'] } elseif ($fm['subsystem']) { $fm['subsystem'] } else { $null }
            $subSys = if ($fmSub -and ([string]$fmSub).Trim()) { ([string]$fmSub).Trim() } elseif ($dirSub) { $dirSub } else { 'general' }
            $useWhen = if ($fm['x-adlc-use-when']) { ([string]$fm['x-adlc-use-when']).Trim() }
                elseif ($fm['use_when']) { ([string]$fm['use_when']).Trim() }
                elseif ($fm['description']) { ([string]$fm['description']).Trim() }
                else { $title }
            $trust = Get-OkfTrustTier -Frontmatter $fm

            $recs.Add([pscustomobject]@{
                RecordId      = $recId
                Title         = $title
                Status        = $rawStatus
                SubSystem     = $subSys
                DirSubSystem  = $dirSub
                UseWhen       = $useWhen
                TrustTier     = $trust
                SupersededBy  = $supBy
                IsArchived    = $isArch
                RelFromFamily = $rel
                FullPath      = $f.FullName
                SortKey       = (Get-MiIdSortKey $recId $rel)
            })
        }

        $sortedRecs = @($recs | Sort-Object -Property SortKey)
        $familyStats[$fam] = @{ Records = $sortedRecs; SubDirs = $subDirs }
    }

    # 1. Root index.md
    $rootIdxPath = Join-Path $bundleRoot 'index.md'
    $rawFm = $null
    $rootTitle = 'Memory Index'
    if (Test-Path -LiteralPath $rootIdxPath -PathType Leaf) {
        $ex = [System.IO.File]::ReadAllText($rootIdxPath, [System.Text.Encoding]::UTF8)
        $p = ConvertFrom-OkfFrontmatter -Text $ex
        $rawFm = $p.RawFrontmatter
        if ($p.Frontmatter['title']) { $rootTitle = ([string]$p.Frontmatter['title']).Trim() }
    }
    if (-not $rawFm) {
        $rawFm = "---`nokf_version: `"0.3`"`ntitle: `"$rootTitle`"`ndescription: `"OKF v0.3 memory bundle index`"`n---`n"
    }

    $idxLines = [System.Collections.Generic.List[string]]::new()
    $idxLines.Add("# $rootTitle"); $idxLines.Add(''); $idxLines.Add('## Families'); $idxLines.Add('')
    $presentFams = @($BundleFamilies | Where-Object { $familyStats.Contains($_) })
    if ($presentFams.Count -eq 0) {
        $idxLines.Add('_No memory families present._')
    } else {
        foreach ($fam in $presentFams) {
            $recs = $familyStats[$fam].Records
            $sdirs = $familyStats[$fam].SubDirs
            $actC = @($recs | Where-Object { -not $_.IsArchived }).Count
            $arcC = @($recs | Where-Object { $_.IsArchived }).Count
            $ftitle = $FamilyTitles[$fam]
            $idxLines.Add("* [$ftitle]($fam/$fam.md) — $actC active, $arcC archived")
            $ordDirs = Get-MiOrderedSubsystems -Discovered @($sdirs | ForEach-Object { $_.Name }) -Canonical $canonicalSubsystems
            foreach ($sub in $ordDirs) {
                $sact = @($recs | Where-Object { $_.DirSubSystem -eq $sub -and -not $_.IsArchived }).Count
                $idxLines.Add("  * [$sub]($fam/$sub/index.md) ($sact active)")
            }
        }
    }
    $planned[$rootIdxPath] = $rawFm + "`n" + ($idxLines -join "`n") + "`n"

    # 2. MEMORY.md
    $memPath = Join-Path $bundleRoot 'MEMORY.md'
    $prefix = '# Memory'
    if (Test-Path -LiteralPath $memPath -PathType Leaf) {
        $ex = [System.IO.File]::ReadAllText($memPath, [System.Text.Encoding]::UTF8).Replace("`r`n", "`n").Replace("`r", "`n")
        $exLines = $ex -split "`n"
        $splitIdx = -1
        $inFence = $false
        for ($li = 0; $li -lt $exLines.Count; $li++) {
            $st = $exLines[$li].TrimStart()
            if ($st.StartsWith('```') -or $st.StartsWith('~~~')) { $inFence = -not $inFence; continue }
            if (-not $inFence -and $exLines[$li] -match '^##\s+Index\s*$') { $splitIdx = $li; break }
        }
        $kept = if ($splitIdx -ge 0) { ($exLines[0..($splitIdx - 1)] -join "`n").TrimEnd("`n") } else { $ex.TrimEnd("`n") }
        $prefix = if ($kept.Trim()) { $kept } else { '# Memory' }
    }
    $mLines = [System.Collections.Generic.List[string]]::new()
    $mLines.Add('## Index'); $mLines.Add('')
    if ($presentFams.Count -eq 0) {
        $mLines.Add('_No indexed families._')
    } else {
        foreach ($fam in $presentFams) {
            $recs = $familyStats[$fam].Records
            $sdirs = $familyStats[$fam].SubDirs
            $actC = @($recs | Where-Object { -not $_.IsArchived }).Count
            $arcC = @($recs | Where-Object { $_.IsArchived }).Count
            $mLines.Add("- [$($fam.ToUpperInvariant())]($fam/$fam.md): $actC active, $arcC archived")
            $ordDirs = Get-MiOrderedSubsystems -Discovered @($sdirs | ForEach-Object { $_.Name }) -Canonical $canonicalSubsystems
            foreach ($sub in $ordDirs) {
                $sact = @($recs | Where-Object { $_.DirSubSystem -eq $sub -and -not $_.IsArchived }).Count
                $mLines.Add("  - [$sub]($fam/$sub/index.md) ($sact active)")
            }
        }
    }
    $planned[$memPath] = $prefix + "`n`n" + ($mLines -join "`n") + "`n"

    # 3. Family & sub-system indexes
    $targetFams = if ($Family -eq 'all') { $presentFams } else { @($presentFams | Where-Object { $_ -eq $Family }) }
    foreach ($fam in $targetFams) {
        $recs = $familyStats[$fam].Records
        $sdirs = $familyStats[$fam].SubDirs
        $active = @($recs | Where-Object { -not $_.IsArchived })
        $archived = @($recs | Where-Object { $_.IsArchived })

        $discSubs = @($sdirs | ForEach-Object { $_.Name }) + @($recs | ForEach-Object { $_.SubSystem })
        $ordSubs = Get-MiOrderedSubsystems -Discovered $discSubs -Canonical $canonicalSubsystems
        $dirNameSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($d in $sdirs) { [void]$dirNameSet.Add($d.Name) }

        $fl = [System.Collections.Generic.List[string]]::new()
        $fl.Add("# $($FamilyTitles[$fam])"); $fl.Add(''); $fl.Add('## Sub-System Topic Map'); $fl.Add('')
        if ($ordSubs.Count -eq 0) {
            $fl.Add('_No sub-systems._')
        } else {
            $fl.Add('| Sub-System | Active | Archived | Index |')
            $fl.Add('|------------|--------|----------|-------|')
            foreach ($sub in $ordSubs) {
                $sa = @($active | Where-Object { $_.SubSystem -eq $sub }).Count
                $sr = @($archived | Where-Object { $_.SubSystem -eq $sub }).Count
                $il = if ($dirNameSet.Contains($sub)) { "[$sub/index.md]($sub/index.md)" } else { '—' }
                $fl.Add("| $(Escape-MiCell $sub) | $sa | $sr | $il |")
            }
        }
        $fl.Add(''); $fl.Add('## Active'); $fl.Add('')
        if ($active.Count -eq 0) {
            $fl.Add('_No active records._')
        } else {
            $fl.Add('| ID | Sub-System | Title | Status | Trust | Use When |')
            $fl.Add('|----|------------|-------|--------|-------|----------|')
            foreach ($rec in $active) {
                $idLink = "[$(Escape-MiCell $rec.RecordId)]($($rec.RelFromFamily))"
                $fl.Add("| $idLink | $(Escape-MiCell $rec.SubSystem) | $(Escape-MiCell $rec.Title) | $(Escape-MiCell $rec.Status) | $(Escape-MiCell $rec.TrustTier) | $(Escape-MiCell $rec.UseWhen) |")
            }
        }
        $fl.Add(''); $fl.Add('## Archived / Deprecated'); $fl.Add('')
        if ($archived.Count -eq 0) {
            $fl.Add('_None._')
        } else {
            $fl.Add('| ID | Sub-System | Title | Status | Superseded By |')
            $fl.Add('|----|------------|-------|--------|---------------|')
            foreach ($rec in $archived) {
                $idLink = "[$(Escape-MiCell $rec.RecordId)]($($rec.RelFromFamily))"
                $sup = if ($rec.SupersededBy) { Escape-MiCell $rec.SupersededBy } else { '—' }
                $fl.Add("| $idLink | $(Escape-MiCell $rec.SubSystem) | $(Escape-MiCell $rec.Title) | $(Escape-MiCell $rec.Status) | $sup |")
            }
        }
        $planned[(Join-Path $bundleRoot "$fam/$fam.md")] = ($fl -join "`n") + "`n"

        foreach ($sd in $sdirs) {
            $subRecs = @($active | Where-Object { $_.DirSubSystem -eq $sd.Name })
            $sl = [System.Collections.Generic.List[string]]::new()
            $sl.Add("# $($fam.ToUpperInvariant()) — $($sd.Name)"); $sl.Add('')
            if ($subRecs.Count -eq 0) {
                $sl.Add('_No active records._')
            } else {
                foreach ($rec in $subRecs) {
                    $relLink = Get-MiRelPosix $rec.FullPath $sd.FullName
                    if ($rec.UseWhen -and -not $rec.UseWhen.Equals($rec.Title, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $sl.Add("* [$($rec.RecordId)]($relLink) — $($rec.Title): $($rec.UseWhen)")
                    } else {
                        $sl.Add("* [$($rec.RecordId)]($relLink) — $($rec.Title)")
                    }
                }
            }
            $planned[(Join-Path $sd.FullName 'index.md')] = ($sl -join "`n") + "`n"
        }
    }
}

# ---------------------------------------------------------------------------
# Directives compilation
# ---------------------------------------------------------------------------

if ($directivesRoot) {
    $cmRoot = Join-Path $directivesRoot 'context_modules'
    if (Test-Path -LiteralPath $cmRoot -PathType Container) {
        $dRecs = [System.Collections.Generic.List[object]]::new()
        $mdFiles = @(Get-ChildItem -LiteralPath $cmRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue |
            Sort-Object -Property { Get-MiRelPosix $_.FullName $cmRoot })

        foreach ($f in $mdFiles) {
            $relCm = Get-MiRelPosix $f.FullName $cmRoot
            if (($relCm -split '/') | Where-Object { $_.StartsWith('.') }) { continue }
            if ($SkipFilenames.Contains($f.Name)) { continue }

            $rawText = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
            $p = ConvertFrom-OkfFrontmatter -Text $rawText
            $fm = $p.Frontmatter; $body = $p.Body
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
            $relDir = Get-MiRelPosix $f.FullName $directivesRoot

            $recId = if ($fm['cdr_ref']) { ([string]$fm['cdr_ref']).Trim() } elseif ($fm['id']) { ([string]$fm['id']).Trim() } else { $stem }
            $docType = if ($fm['type']) { ([string]$fm['type']).Trim() } else { 'Rule' }
            $firstH1 = Get-MiFirstHeading $body
            $title = if ($fm['title']) { ([string]$fm['title']).Trim() } elseif ($firstH1) { $firstH1 } else { $stem }
            $desc = if ($fm['description']) { ([string]$fm['description']).Trim() } else { $title }
            $uw = if ($fm['x-adlc-use-when']) { ([string]$fm['x-adlc-use-when']).Trim() } elseif ($fm['use_when']) { ([string]$fm['use_when']).Trim() } else { '' }

            $genRaw = if ($fm['generated'] -is [System.Collections.IDictionary]) { $fm['generated']['at'] } else { $fm['generated'] }
            $genDate = Format-MiDate $genRaw
            $latestV = Get-MiLatestVerifiedDate $fm
            $verDate = if ($null -ne $latestV) { $latestV.UtcDateTime.ToString('yyyy-MM-dd') } else { '—' }

            $rawStatus = if ($fm['status']) { ([string]$fm['status']).Trim() } else { 'stable' }
            $isArch = $ArchivedStatuses.Contains($rawStatus) -or ([bool]$fm['superseded_by'])
            $isStale = $false
            if (-not $isArch -and $null -ne $fm['stale_after'] -and $null -ne $latestV) {
                $staleDays = ConvertTo-McStaleAfterDays $fm['stale_after']
                if ($null -ne $staleDays -and ($todayUtc - $latestV.UtcDateTime.Date).Days -gt $staleDays) {
                    $isStale = $true
                }
            }
            $trust = Get-OkfTrustTier -Frontmatter $fm

            $dRecs.Add([pscustomobject]@{
                RecordId      = $recId
                RelPath       = $relDir
                DocType       = $docType
                Title         = $title
                Description   = $desc
                GeneratedDate = $genDate
                VerifiedDate  = $verDate
                Status        = $rawStatus
                IsStale       = $isStale
                IsArchived    = $isArch
                TrustTier     = $trust
                UseWhen       = $uw
                FullPath      = $f.FullName
                ParentDir     = $f.DirectoryName
                FileName      = $f.Name
                SortKey       = (Get-MiIdSortKey $recId $relDir)
            })
        }

        $sortedD = @($dRecs | Sort-Object -Property SortKey)
        $activeD = @($sortedD | Where-Object { -not $_.IsArchived })
        $archivedD = @($sortedD | Where-Object { $_.IsArchived })

        $cl = [System.Collections.Generic.List[string]]::new()
        $cl.Add('# Context Directive Records (Derived Index)')
        $cl.Add('')
        $cl.Add('> Auto-generated by `memory-index`. Do not edit manually.')
        $cl.Add('> Source of truth: `context_modules/` module frontmatter.')
        $cl.Add('')
        $cl.Add('## CDR Index')
        $cl.Add('')
        if ($activeD.Count -eq 0) {
            $cl.Add('_No active directives._')
        } else {
            $cl.Add('| ID | Path | Type | Description | Generated | Verified | Status | Trust | Use When |')
            $cl.Add('|----|------|------|-------------|-----------|----------|--------|-------|----------|')
            foreach ($rec in $activeD) {
                $stCell = if ($rec.IsStale) { "$($rec.Status) ``stale``" } else { $rec.Status }
                $cl.Add("| $(Escape-MiCell $rec.RecordId) | $(Escape-MiCell $rec.RelPath) | $(Escape-MiCell $rec.DocType) | $(Escape-MiCell $rec.Description) | $(Escape-MiCell $rec.GeneratedDate) | $(Escape-MiCell $rec.VerifiedDate) | $(Escape-MiCell $stCell) | $(Escape-MiCell $rec.TrustTier) | $(Escape-MiCell $rec.UseWhen) |")
            }
        }
        if ($archivedD.Count -gt 0) {
            $cl.Add(''); $cl.Add('## Archived / Deprecated'); $cl.Add('')
            $cl.Add('| ID | Path | Type | Description | Status |')
            $cl.Add('|----|------|------|-------------|--------|')
            foreach ($rec in $archivedD) {
                $cl.Add("| $(Escape-MiCell $rec.RecordId) | $(Escape-MiCell $rec.RelPath) | $(Escape-MiCell $rec.DocType) | $(Escape-MiCell $rec.Description) | $(Escape-MiCell $rec.Status) |")
            }
        }
        $planned[(Join-Path $directivesRoot 'CDR.md')] = ($cl -join "`n") + "`n"

        # context_modules/**/index.md
        $allDirs = [System.Collections.Generic.List[string]]::new()
        $allDirs.Add($cmRoot)
        foreach ($d in (Get-ChildItem -LiteralPath $cmRoot -Recurse -Directory -ErrorAction SilentlyContinue | Sort-Object -Property { Get-MiRelPosix $_.FullName $cmRoot })) {
            $rel = Get-MiRelPosix $d.FullName $cmRoot
            if (($rel -split '/') | Where-Object { $_.StartsWith('.') }) { continue }
            $allDirs.Add($d.FullName)
        }

        foreach ($curDir in $allDirs) {
            $childDirs = @(Get-ChildItem -LiteralPath $curDir -Directory -ErrorAction SilentlyContinue |
                Where-Object { -not $_.Name.StartsWith('.') } |
                Sort-Object -Property @{ Expression = { $_.Name.ToLowerInvariant() } }, @{ Expression = { $_.Name } })
            $dirRecs = @($activeD | Where-Object { $_.ParentDir -eq $curDir } |
                Sort-Object -Property @{ Expression = { $_.Title.ToLowerInvariant() } }, @{ Expression = { $_.FileName } })

            $isCmRoot = ($curDir -eq $cmRoot)
            $prefixFm = ''
            $heading = if ($isCmRoot) { 'Context Modules' } else { Get-MiHumanizeDirName (Split-Path -Leaf $curDir) }
            if ($isCmRoot) {
                $idxFile = Join-Path $curDir 'index.md'
                if (Test-Path -LiteralPath $idxFile -PathType Leaf) {
                    $ex = [System.IO.File]::ReadAllText($idxFile, [System.Text.Encoding]::UTF8)
                    $p = ConvertFrom-OkfFrontmatter -Text $ex
                    if ($p.RawFrontmatter -and $p.Frontmatter['okf_version']) { $prefixFm = $p.RawFrontmatter + "`n" }
                    if ($p.Frontmatter['title']) { $heading = ([string]$p.Frontmatter['title']).Trim() }
                }
            }

            $lines = [System.Collections.Generic.List[string]]::new()
            $lines.Add("# $heading"); $lines.Add('')
            foreach ($cd in $childDirs) {
                $lines.Add("* [$(Get-MiHumanizeDirName $cd.Name)]($($cd.Name)/index.md)")
            }
            foreach ($rec in $dirRecs) {
                $summary = if ($rec.Description) { $rec.Description } else { $rec.UseWhen }
                if ($summary -and -not $summary.Equals($rec.Title, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $lines.Add("* [$($rec.Title)]($($rec.FileName)) - $summary")
                } else {
                    $lines.Add("* [$($rec.Title)]($($rec.FileName))")
                }
            }
            if ($childDirs.Count -eq 0 -and $dirRecs.Count -eq 0) {
                $lines.Add('_No active modules._')
            }
            $planned[(Join-Path $curDir 'index.md')] = $prefixFm + ($lines -join "`n") + "`n"
        }
    }
}

# ---------------------------------------------------------------------------
# Layer 5 policy compilation: x-adlc-policy clauses -> policies/memory-guard.yml
# (Contract 3: compiled only — never hand-edited; deterministic output.)
# ---------------------------------------------------------------------------

if ($Family -eq 'all' -and $bundleRoot) {
    function Convert-PolicyFlowMatch {
        param([string]$Flow, [System.Collections.Generic.List[string]]$Acc)
        $body = $Flow.Trim()
        if ($body.StartsWith('{')) { $body = $body.Substring(1) }
        if ($body.EndsWith('}')) { $body = $body.Substring(0, $body.Length - 1) }
        foreach ($pair in ($body -split ',')) {
            $kv = $pair.Trim()
            if (-not $kv) { continue }
            $cpos = $kv.IndexOf(':')
            if ($cpos -lt 1) { continue }
            $k = $kv.Substring(0, $cpos).Trim().Trim('"').Trim("'")
            $v = $kv.Substring($cpos + 1).Trim()
            # Match bash unquote_scalar: strip ONE matched outer quote pair.
            if ($v.Length -ge 2) {
                $q0 = $v.Substring(0, 1)
                if (($q0 -eq '"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
                elseif (($q0 -eq "'") -and $v.EndsWith("'")) { $v = $v.Substring(1, $v.Length - 2) }
            }
            if ($k -in @('path_glob', 'command_glob', 'tool', 'attended')) {
                $Acc.Add("$k=$v")
            }
        }
    }

    function Format-PolicyClause {
        param([string]$Id, [string[]]$Match, [string]$Action, [string]$Reason, [string]$Record)
        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add("  - id: $Id")
        if ($Match.Count -gt 0) {
            $lines.Add('    match:')
            foreach ($m in $Match) {
                $eq = $m.IndexOf('=')
                $mk = $m.Substring(0, $eq)
                $mv = $m.Substring($eq + 1)
                if ($mk -eq 'attended') { $lines.Add("      ${mk}: $mv") }
                else { $lines.Add("      ${mk}: `"$mv`"") }
            }
        }
        $lines.Add("    action: $Action")
        if ($Reason) { $lines.Add("    reason: `"$Reason`"") }
        if ($Record) { $lines.Add("    record: $Record") }
        return $lines
    }

    $clauseRows = [System.Collections.Generic.List[object]]::new()
    $skipNotes = [System.Collections.Generic.List[string]]::new()

    $carrierFams = @('adr', 'pdr', 'chdr', 'cdr')
    foreach ($fam in $carrierFams) {
        if (-not $familyStats.Contains($fam)) { continue }
        foreach ($rec in $familyStats[$fam].Records) {
            if ($rec.IsArchived) { continue }
            $rawText = [System.IO.File]::ReadAllText($rec.FullPath, [System.Text.Encoding]::UTF8)
            $parsed = ConvertFrom-OkfFrontmatter -Text $rawText
            $fm = $parsed.Frontmatter
            if (-not ($fm -is [System.Collections.IDictionary]) -or -not $fm.Contains('x-adlc-policy')) { continue }
            $policies = $fm['x-adlc-policy']
            if ($policies -is [string] -or -not ($policies -is [System.Collections.IEnumerable])) {
                $policies = @($policies)
            }
            foreach ($clause in $policies) {
                if (-not ($clause -is [System.Collections.IDictionary])) { continue }
                $cid = ''
                if ($clause.Contains('id')) { $cid = ([string]$clause['id']).Trim() }
                if ($cid) { $cid = ($cid -replace '[^A-Za-z0-9._-]', '-') }
                $matchFields = [System.Collections.Generic.List[string]]::new()
                if ($clause.Contains('match')) {
                    $mv = $clause['match']
                    if ($mv -is [System.Collections.IDictionary]) {
                        # Canonical emission order — lockstep with the bash twin.
                        foreach ($mk in @('path_glob', 'command_glob', 'tool', 'attended')) {
                            if ($mv.Contains($mk)) {
                                $matchFields.Add("$mk=$([string]$mv[$mk])")
                            }
                        }
                    } elseif ($mv -is [string] -and $mv.Trim()) {
                        Convert-PolicyFlowMatch -Flow $mv -Acc $matchFields
                    }
                }
                $action = if ($clause.Contains('action')) { ([string]$clause['action']).Trim() } else { '' }
                $reason = if ($clause.Contains('reason')) { ([string]$clause['reason']).Trim() } else { '' }
                $recOverride = if ($clause.Contains('record')) { ([string]$clause['record']).Trim() } else { '' }
                if (-not $cid) {
                    if ($action) { $skipNotes.Add("$fam/$([System.IO.Path]::GetFileName($rec.FullPath))`tunnamed-prose-clause") }
                    continue
                }
                if ($matchFields.Count -eq 0) {
                    $skipNotes.Add("$fam/$([System.IO.Path]::GetFileName($rec.FullPath))`t$cid")
                    continue
                }
                $clauseRows.Add([pscustomobject]@{
                    Id = $cid; Match = $matchFields.ToArray(); Action = $action; Reason = $reason
                    Record = if ($recOverride) { $recOverride } else { "$fam/$([System.IO.Path]::GetFileName($rec.FullPath))" }
                })
            }
        }
    }

    $pl = [System.Collections.Generic.List[string]]::new()
    $pl.Add('# Compiled policy bundle — do not hand-edit (source of truth: x-adlc-policy frontmatter).')
    $pl.Add('# Compiled by memory-index. mode lives in .hooks.json, never here (Contract 3).')
    foreach ($note in $skipNotes) {
        if ($note) { $pl.Add("# skipped (judgment-heavy, not mechanical): $note") }
    }
    $pl.Add('version: 1')
    if ($clauseRows.Count -gt 0) {
        $pl.Add('clauses:')
        foreach ($row in ($clauseRows | Sort-Object -Property Id)) {
            foreach ($line in (Format-PolicyClause -Id $row.Id -Match $row.Match -Action $row.Action -Reason $row.Reason -Record $row.Record)) {
                $pl.Add([string]$line)
            }
        }
    } else {
        $pl.Add('clauses: []')
    }
    $planned[(Join-Path $bundleRoot 'policies/memory-guard.yml')] = ($pl -join "`n") + "`n"
}

# ---------------------------------------------------------------------------
# Apply or --check planned outputs
# ---------------------------------------------------------------------------

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$changed = [System.Collections.Generic.List[string]]::new()

foreach ($targetPath in ($planned.Keys | Sort-Object)) {
    $desired = $planned[$targetPath]
    $desiredBytes = $utf8NoBom.GetBytes($desired)
    $isSame = $false
    if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
        $curBytes = [System.IO.File]::ReadAllBytes($targetPath)
        if ($curBytes.Length -eq $desiredBytes.Length) {
            $isSame = $true
            for ($bi = 0; $bi -lt $curBytes.Length; $bi++) {
                if ($curBytes[$bi] -ne $desiredBytes[$bi]) { $isSame = $false; break }
            }
        }
    }
    if (-not $isSame) {
        $changed.Add($targetPath)
        if (-not $CheckMode) {
            Write-McAtomicUtf8 -Path $targetPath -Content $desired
        }
    }
}

if ($CheckMode -and $changed.Count -gt 0) {
    foreach ($p in $changed) {
        [Console]::Error.WriteLine("stale: $p")
    }
    exit 1
}

exit 0
