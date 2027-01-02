#Requires -Version 7.0
<#
.SYNOPSIS
  Layer 4 federated workspace index (PowerShell twin of memory-workspace-index.sh).
  Merges per-repo memory-graph.json files, applies the seam overlay, compiles
  docs/adlc/memory/workspace-index.md + .adlc/workspace-graph.json. Zero Python.
  Drift alerts are advisory; exit code is never affected by findings.
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

function Show-MgwsUsage {
    [Console]::Error.WriteLine('usage: memory-workspace-index.ps1 --workspace <dir> [--include-root]')
    exit 2
}

function Resolve-MgwsRealPath {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    } catch {
        return $null
    }
    $rp = Get-Command realpath -ErrorAction SilentlyContinue
    if ($rp) {
        $out = & $rp.Source $item.FullName 2>$null
        if ($LASTEXITCODE -eq 0 -and $out) {
            return ($out | Select-Object -First 1).TrimEnd("`r", "`n")
        }
        return $null
    }
    # Fallback when `realpath` is unavailable (e.g. default Windows pwsh):
    # walk every segment from root downward so intermediate symlinks/junctions
    # are resolved as well as the final segment. Fail closed on error or loop.
    $maxHops = 32
    $hops = 0
    try {
        $current = [System.IO.Path]::GetFullPath($item.FullName)
    } catch {
        return $null
    }
    while ($true) {
        try {
            $root = [System.IO.Path]::GetPathRoot($current)
            if (-not $root) { return $null }
            $rest = $current.Substring($root.Length)
            $parts = @($rest.Split([char[]]@('/', '\'), [System.StringSplitOptions]::RemoveEmptyEntries))
            $built = $root
            $restarted = $false
            for ($idx = 0; $idx -lt $parts.Count; $idx++) {
                $built = Join-Path $built $parts[$idx]
                $seg = Get-Item -LiteralPath $built -Force -ErrorAction Stop
                $target = $seg.ResolveLinkTarget($true)
                if ($target) {
                    $hops++
                    if ($hops -gt $maxHops) { return $null }
                    $resolvedSeg = $target.FullName
                    if ($idx + 1 -lt $parts.Count) {
                        $remaining = ($parts[($idx + 1)..($parts.Count - 1)] -join [System.IO.Path]::DirectorySeparatorChar)
                        $current = [System.IO.Path]::GetFullPath((Join-Path $resolvedSeg $remaining))
                    } else {
                        $current = [System.IO.Path]::GetFullPath($resolvedSeg)
                    }
                    $restarted = $true
                    break
                }
            }
            if (-not $restarted) {
                return $current
            }
        } catch {
            return $null
        }
    }
}

function Sort-MgwsOrdinal {
    param([string[]]$Items, [switch]$Unique)
    if ($null -eq $Items -or $Items.Count -eq 0) { return }
    if ($Unique) {
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($it in $Items) { $null = $set.Add($it) }
        $list = [System.Collections.Generic.List[string]]::new($set)
    } else {
        $list = [System.Collections.Generic.List[string]]::new($Items)
    }
    $list.Sort([System.StringComparer]::Ordinal)
    return $list
}

function ConvertTo-MgwsMdCell {
    param([object]$Value)
    if ($null -eq $Value) { return '' }
    return ([string]$Value).Replace('|', '\|').Replace("`r`n", ' ').Replace("`r", ' ').Replace("`n", ' ')
}

function Test-MgwsSafeSubpath {
    param([string]$Ws, [string]$Rel)
    if (-not $Rel) { return $false }
    if ($Rel.StartsWith('/') -or $Rel.StartsWith('\') -or $Rel -match '^[A-Za-z]:') { return $false }
    $norm = '/' + $Rel.Replace('\', '/') + '/'
    if ($norm -like '*/../*') { return $false }
    $candidate = Join-Path $Ws $Rel
    if (Test-Path -LiteralPath $candidate) {
        if (-not (Test-Path -LiteralPath $candidate -PathType Container)) { return $false }
        $resolved = Resolve-MgwsRealPath -Path $candidate
        if (-not $resolved) { return $false }
        $wsPrefix = $Ws.TrimEnd('/', '\') + [System.IO.Path]::DirectorySeparatorChar
        $cmp = if ($IsWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
        if (-not $resolved.StartsWith($wsPrefix, $cmp)) { return $false }
    }
    return $true
}

function Get-MgwsRepos {
    param([string]$Ws)
    $names = [System.Collections.Generic.List[string]]::new()
    if (Test-Path -LiteralPath (Join-Path $Ws '.gitmodules')) {
        $git = Get-Command git -ErrorAction SilentlyContinue
        if ($git) {
            $psi = [System.Diagnostics.ProcessStartInfo]::new()
            $psi.FileName = $git.Source
            foreach ($a in @('-C', $Ws, 'config', '--file', '.gitmodules', '-z', '--get-regexp', '^submodule\..*\.path$')) {
                $psi.ArgumentList.Add($a)
            }
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.UseShellExecute = $false
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $proc = $null
            try {
                $proc = [System.Diagnostics.Process]::Start($psi)
                if ($proc) {
                    $errTask = $proc.StandardError.ReadToEndAsync()
                    $rawOut = $proc.StandardOutput.ReadToEnd()
                    $null = $errTask.GetAwaiter().GetResult()
                    $proc.WaitForExit()
                    if ($proc.ExitCode -eq 0 -and $rawOut) {
                        foreach ($rec in $rawOut.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) {
                            $nl = $rec.IndexOf("`n")
                            if ($nl -lt 0) { continue }  # valueless boolean key (no value line)
                            $key = $rec.Substring(0, $nl)
                            $val = $rec.Substring($nl + 1)
                            if ($key -notmatch '^submodule\..*\.path$') { continue }
                            if (-not $val) { continue }
                            if (-not (Test-MgwsSafeSubpath -Ws $Ws -Rel $val)) {
                                [Console]::Error.WriteLine("warning: skipping unsafe .gitmodules path '$val' (invalid, not a directory, or escapes workspace)")
                                continue
                            }
                            $names.Add($val)
                        }
                    }
                }
            } finally {
                if ($null -ne $proc) { $proc.Dispose() }
            }
        }
    }
    if ($names.Count -eq 0) {
        $names.Clear()
        foreach ($d in (Get-ChildItem -LiteralPath $Ws -Directory)) {
            if ((Test-Path -LiteralPath (Join-Path $d.FullName '.git')) -or
                (Test-Path -LiteralPath (Join-Path $d.FullName 'docs/adlc/memory/graph'))) {
                $names.Add($d.Name)
            }
        }
    }
    $unique = [System.Collections.Generic.HashSet[string]]::new($names, [System.StringComparer]::Ordinal)
    $sorted = [System.Collections.Generic.List[string]]::new($unique)
    $sorted.Sort([System.StringComparer]::Ordinal)
    return $sorted
}

function ConvertTo-MgwsGraph {
    param([string]$Ws, [string[]]$RepoNames, [switch]$IncludeRoot)
    $candidates = [System.Collections.Generic.List[object]]::new()
    $seenNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($name in $RepoNames) {
        if (-not $name) { continue }
        if (-not (Test-MgwsSafeSubpath -Ws $Ws -Rel $name)) {
            [Console]::Error.WriteLine("warning: skipping unsafe repo path '$name' (invalid, not a directory, or escapes workspace)")
            continue
        }
        $dir = Join-Path $Ws $name
        $f = Join-Path $dir 'docs/adlc/memory/graph/memory-graph.json'
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { continue }
        if ($seenNames.Add($name)) {
            $candidates.Add([PSCustomObject]@{ repo = $name; dir = $dir; mgPath = $f })
        }
    }
    if ($IncludeRoot) {
        $rootMg = Join-Path $Ws 'docs/adlc/memory/graph/memory-graph.json'
        if (Test-Path -LiteralPath $rootMg -PathType Leaf) {
            $trimmed = $Ws.TrimEnd('/', '\')
            $rootName = if ($trimmed) { Split-Path -Leaf $trimmed } else { 'root' }
            if (-not $rootName) { $rootName = 'root' }
            if ($seenNames.Contains($rootName)) {
                [Console]::Error.WriteLine("note: skipping --include-root because child repo '$rootName' already exists")
            } else {
                $null = $seenNames.Add($rootName)
                $candidates.Add([PSCustomObject]@{ repo = $rootName; dir = $Ws; mgPath = $rootMg })
            }
        }
    }
    $candidates.Sort([System.Comparison[object]]{ param($a, $b) [System.StringComparer]::Ordinal.Compare($a.repo, $b.repo) })
    $entries = [System.Collections.Generic.List[object]]::new()
    $idx = 0
    foreach ($c in $candidates) {
        $mg = Get-Content -LiteralPath $c.mgPath -Raw | ConvertFrom-Json
        $sfMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
        $gf = Join-Path $c.dir 'docs/adlc/memory/graph/graph.json'
        if (Test-Path -LiteralPath $gf -PathType Leaf) {
            try {
                $gObj = Get-Content -LiteralPath $gf -Raw | ConvertFrom-Json -ErrorAction Stop
                foreach ($gn in @($gObj.nodes)) {
                    if (($gn.id -is [string]) -and ($gn.source_file -is [string]) -and $gn.source_file) {
                        $sfMap[$gn.id] = $gn.source_file
                    }
                }
            } catch { }
        }
        $entries.Add([PSCustomObject]@{ repo = $c.repo; idx = $idx; mg = $mg; sf = $sfMap })
        $idx++
    }
    if ($entries.Count -eq 0) {
        [Console]::Error.WriteLine("error: no repo graphs found under $Ws (expected <repo>/docs/adlc/memory/graph/memory-graph.json)")
        exit 1
    }

    # Communities: offset ids by 1000 * repo index; prefix node ids "<repo>__".
    $commSrc = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $entries) {
        $off = $e.idx * 1000
        foreach ($c in @($e.mg.communities)) {
            $commSrc.Add([PSCustomObject]@{
                repo = $e.repo; off = $off; sf = $e.sf; cid = [int]$c.id
                label = [string]$c.label; nids = @($c.node_ids)
            })
        }
    }
    $nodes = [System.Collections.Generic.List[object]]::new()
    $communities = [System.Collections.Generic.List[object]]::new()
    foreach ($c in $commSrc) {
        foreach ($nid in $c.nids) {
            $nidStr = [string]$nid
            $nodeProps = [ordered]@{
                id              = ($c.repo + '__' + $nidStr)
                community       = ($c.cid + $c.off)
                local_community = $c.cid
                community_name  = $c.label
                repo            = $c.repo
            }
            if ($c.sf.ContainsKey($nidStr) -and $c.sf[$nidStr]) {
                $nodeProps['source_file'] = [string]$c.sf[$nidStr]
            }
            $null = $nodes.Add([PSCustomObject]$nodeProps)
        }
        $null = $communities.Add([PSCustomObject]@{
            id = ($c.cid + $c.off)
            local_community = $c.cid
            label = $c.label
            repo = $c.repo
            node_ids = [string[]]@($c.nids | ForEach-Object { $c.repo + '__' + [string]$_ })
        })
    }

    # Records: repos list = repos where the record id appears, plus explicit
    # non-empty repos frontmatter. repos: [] (workspace-wide) attaches to ALL.
    $allRepos = @(Sort-MgwsOrdinal -Items @($entries | ForEach-Object { $_.repo }) -Unique)
    $recById = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    $recRepos = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.HashSet[string]]]::new([System.StringComparer]::Ordinal)
    foreach ($e in $entries) {
        foreach ($r in @($e.mg.records)) {
            $id = [string]$r.id
            if (-not $recById.ContainsKey($id)) {
                $recById[$id] = $r
                $recRepos[$id] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            }
            $null = $recRepos[$id].Add($e.repo)
        }
    }
    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($id in @(Sort-MgwsOrdinal -Items @($recById.Keys))) {
        $r = $recById[$id]
        $explicit = @($r.repos | ForEach-Object { [string]$_ })
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        if ($explicit.Count -eq 0) {
            foreach ($x in $allRepos) { $null = $set.Add($x) }
        } else {
            foreach ($x in ($recRepos[$id] + $explicit)) { $null = $set.Add($x) }
        }
        $null = $records.Add([PSCustomObject]@{
            id = $id
            family = [string]$r.family
            sub_system = [string]$r.sub_system
            status = [string]$r.status
            repos = @(Sort-MgwsOrdinal -Items @($set))
            paths = @($r.paths | ForEach-Object { [string]$_ })
            symbols = @($r.symbols | ForEach-Object { [string]$_ })
        })
    }

    # Decision bridges: records governing >= 2 repos.
    $bridges = [System.Collections.Generic.List[object]]::new()
    foreach ($r in $records) {
        if (@($r.repos).Count -ge 2) {
            $null = $bridges.Add([PSCustomObject]@{
                record = $r.id; family = $r.family; repos = @($r.repos)
            })
        }
    }

    # Drift alerts (advisory): record symbols matching no workspace node id
    # (after prefix strip) or source file.
    $knownIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $knownFiles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($n in $nodes) {
        $null = $knownIds.Add(($n.id -replace '^.*__', ''))
        if ($n.PSObject.Properties.Match('source_file').Count -gt 0 -and $n.source_file) {
            $null = $knownFiles.Add([string]$n.source_file)
        }
    }
    $drift = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $entries) {
        foreach ($r in @($e.mg.records)) {
            foreach ($s in @($r.symbols)) {
                $sym = [string]$s
                if ($sym -and -not $knownIds.Contains($sym) -and -not $knownFiles.Contains($sym)) {
                    $null = $drift.Add([PSCustomObject]@{
                        repo = $e.repo; record = [string]$r.id; symbol = $sym
                    })
                }
            }
        }
    }

    [PSCustomObject]@{
        repos        = @($entries | ForEach-Object { [PSCustomObject]@{ repo = $_.repo; community_offset = ($_.idx * 1000) } })
        nodes        = $nodes
        communities  = $communities
        records      = $records
        bridges      = $bridges
        drift_alerts = $drift
    }
}

function ConvertTo-MgwsMarkdown {
    param([object]$G)
    $sb = [System.Text.StringBuilder]::new()
    $null = $sb.Append("# Workspace Memory Index`n`n")
    $null = $sb.Append("_Compiled by memory-workspace-index from per-repo memory-graph.json files. Do not hand-edit._`n`n")
    $null = $sb.Append("## Repo Catalog`n`n")
    $null = $sb.Append("| Repo | Communities | Nodes |`n|---|---|---|`n")
    foreach ($r in $G.repos) {
        $nc = @($G.communities | Where-Object { $_.repo -ceq $r.repo }).Count
        $nn = @($G.nodes | Where-Object { $_.repo -ceq $r.repo }).Count
        $null = $sb.Append("| $(ConvertTo-MgwsMdCell $r.repo) | $nc | $nn |`n")
    }
    $null = $sb.Append("`n## Decision-to-Repo Routing Matrix`n`n")
    $null = $sb.Append("| Record | Family | Repos |`n|---|---|---|`n")
    foreach ($r in $G.records) {
        $reposJoined = (@(Sort-MgwsOrdinal -Items @($r.repos)) | ForEach-Object { ConvertTo-MgwsMdCell $_ }) -join ', '
        $null = $sb.Append("| $(ConvertTo-MgwsMdCell $r.id) | $(ConvertTo-MgwsMdCell $r.family) | $reposJoined |`n")
    }
    $null = $sb.Append("`n## Cross-Repo Findings`n`n")
    $null = $sb.Append("### Decision Bridges`n`n")
    if (@($G.bridges).Count -eq 0) {
        $null = $sb.Append("_None._`n")
    } else {
        $null = $sb.Append("| Record | Repos |`n|---|---|`n")
        foreach ($b in $G.bridges) {
            $reposJoined = (@(Sort-MgwsOrdinal -Items @($b.repos)) | ForEach-Object { ConvertTo-MgwsMdCell $_ }) -join ', '
            $null = $sb.Append("| $(ConvertTo-MgwsMdCell $b.record) | $reposJoined |`n")
        }
    }
    $null = $sb.Append("`n### Polyglot Seams`n`n")
    $null = $sb.Append("_Seam detection runs on the merged workspace graph; node-level cross-repo`nlinks live in ``.adlc/workspace-graph.json`` (community/``local_community`` mapping)._`n")
    $null = $sb.Append("`n### Drift Alerts`n`n")
    if (@($G.drift_alerts).Count -eq 0) {
        $null = $sb.Append("_None._`n")
    } else {
        $null = $sb.Append("| Repo | Record | Missing symbol |`n|---|---|---|`n")
        foreach ($d in $G.drift_alerts) {
            $null = $sb.Append("| $(ConvertTo-MgwsMdCell $d.repo) | $(ConvertTo-MgwsMdCell $d.record) | $(ConvertTo-MgwsMdCell $d.symbol) |`n")
        }
    }
    return $sb.ToString()
}

function Invoke-MgwsBuild {
    param([string]$Ws, [string[]]$RepoNames, [switch]$IncludeRoot)
    $outJson = Join-Path $Ws '.adlc/workspace-graph.json'
    $outMd = Join-Path $Ws 'docs/adlc/memory/workspace-index.md'

    $g = ConvertTo-MgwsGraph -Ws $Ws -RepoNames $RepoNames -IncludeRoot:$IncludeRoot

    # Byte-deterministic JSON: sorted keys, no timestamps.
    function Sort-Value([object]$v) {
        if ($null -eq $v) { return $null }
        if ($v -is [System.Management.Automation.PSCustomObject]) {
            $out = [ordered]@{}
            $props = [System.Collections.Generic.List[System.Management.Automation.PSPropertyInfo]]::new()
            foreach ($prop in $v.PSObject.Properties) { $props.Add($prop) }
            $props.Sort([System.Comparison[System.Management.Automation.PSPropertyInfo]]{
                param($a, $b) [System.StringComparer]::Ordinal.Compare($a.Name, $b.Name)
            })
            foreach ($p in $props) {
                $out[$p.Name] = Sort-Value $p.Value
            }
            return [PSCustomObject]$out
        }
        if ($v -is [System.Collections.IEnumerable] -and $v -isnot [string]) {
            $arr = [object[]]@($v | ForEach-Object { Sort-Value $_ })
            return ,$arr
        }
        return $v
    }
    $jsonSorted = (Sort-Value $g) | ConvertTo-Json -Depth 10

    $parentJson = Split-Path -Parent $outJson
    if ($parentJson) { New-Item -ItemType Directory -Force -Path $parentJson | Out-Null }
    [System.IO.File]::WriteAllText($outJson, $jsonSorted + "`n")

    $parentMd = Split-Path -Parent $outMd
    if ($parentMd) { New-Item -ItemType Directory -Force -Path $parentMd | Out-Null }
    [System.IO.File]::WriteAllText($outMd, (ConvertTo-MgwsMarkdown -G $g))
}

$wsArg = ''
$includeRoot = $false
$i = 0
while ($i -lt $args.Count) {
    switch ($args[$i]) {
        '--workspace' {
            if ($i + 1 -ge $args.Count) { Show-MgwsUsage }
            $wsArg = $args[$i + 1]
            $i += 2
        }
        { $_ -in @('--include-root', '-IncludeRoot') } {
            $includeRoot = $true
            $i += 1
        }
        default { Show-MgwsUsage }
    }
}
if (-not $wsArg) { Show-MgwsUsage }
$ws = $null
if (Test-Path -LiteralPath $wsArg -PathType Container) {
    $ws = Resolve-MgwsRealPath -Path $wsArg
}
if (-not $ws) {
    [Console]::Error.WriteLine("error: --workspace dir not found: $wsArg")
    exit 2
}
$repos = @(Get-MgwsRepos -Ws $ws)
Invoke-MgwsBuild -Ws $ws -RepoNames $repos -IncludeRoot:$includeRoot
