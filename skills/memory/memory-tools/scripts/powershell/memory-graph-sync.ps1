#Requires -Version 7.0
<#
.SYNOPSIS
  Layer 4: record-side scanner + deterministic memory-graph.json compiler.
  Pure PowerShell twin of memory-graph-sync.sh. Zero Python.
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

$script:OkfVersion = '0.3'

function Get-MgRepoName {
    param([string]$Dir)
    $top = Find-McGitToplevel -StartDir $Dir
    if ($top) { return (Split-Path -Leaf $top) }
    return (Split-Path -Leaf $Dir)
}

function Get-MgFamilyOfFile {
    param([string]$Path)
    $name = (Split-Path -Leaf $Path).ToLowerInvariant()
    if ($name -like 'adr-*.md') { return 'adr' }
    if ($name -like 'pdr-*.md') { return 'pdr' }
    if ($name -like 'chdr-*.md') { return 'chdr' }
    if ($name -like 'cdr-*.md') { return 'cdr' }
    return ''
}

function ConvertFrom-MgRecordFile {
    param([string]$Path, [string]$Family, [string]$Repo)
    $lines = Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $lines) { $lines = @() }

    $archived = @('deprecated', 'superseded', 'archived', 'rejected', 'obsolete', 'withdrawn', 'retired')
    $status = ''
    $subSystem = ''
    $repos = [System.Collections.Generic.List[string]]::new()
    $paths = [System.Collections.Generic.List[string]]::new()
    $symbols = [System.Collections.Generic.List[string]]::new()
    $symSeen = [System.Collections.Generic.HashSet[string]]::new()
    $hasReposKey = $false

    function Add-Symbol([string]$s) {
        $s = $s.Trim()
        if (-not $s) { return }
        if ($symSeen.Add($s)) { $null = $symbols.Add($s) }
    }

    function Unquote([string]$s) {
        $s = $s.Trim()
        if ($s.Length -ge 2) {
            if (($s[0] -eq "'" -and $s[-1] -eq "'")) {
                return $s.Substring(1, $s.Length - 2).Replace("''", "'")
            }
            if (($s[0] -eq '"' -and $s[-1] -eq '"')) {
                return $s.Substring(1, $s.Length - 2)
            }
        }
        if ($s -in @('null', '~')) { return '' }
        return $s
    }

    function Split-FmList([string]$Inner) {
        # split flow list on commas outside quotes
        $out = [System.Collections.Generic.List[string]]::new()
        $buf = ''
        $inS = $false; $inD = $false
        for ($i = 0; $i -lt $Inner.Length; $i++) {
            $ch = $Inner[$i]
            if ($ch -eq "'" -and -not $inD) { $inS = -not $inS; $buf += $ch }
            elseif ($ch -eq '"' -and -not $inS) { $inD = -not $inD; $buf += $ch }
            elseif ($ch -eq ',' -and -not $inS -and -not $inD) { $out.Add($buf.Trim()); $buf = '' }
            else { $buf += $ch }
        }
        if ($buf.Trim()) { $out.Add($buf.Trim()) }
        return $out
    }

    $inFm = $false; $fmDone = $false; $listKey = ''
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($i -eq 0 -and $line.Trim() -eq '---') { $inFm = $true; continue }
        if ($inFm) {
            if ($line -match '^(---|\.\.\.)\s*$') { $fmDone = $true; $inFm = $false; continue }
            # block list item
            if ($listKey -and $line -match '^\s*-\s') {
                $item = (Unquote ($line -replace '^\s*-\s+', ''))
                if ($item) {
                    if ($listKey -eq 'repos') { $repos.Add($item) } else { $paths.Add($item) }
                }
                continue
            } elseif ($listKey) {
                $listKey = ''
            }
            $pos = $line.IndexOf(':')
            if ($pos -gt 0) {
                $key = $line.Substring(0, $pos).Trim().ToLowerInvariant()
                $val = $line.Substring($pos + 1).Trim()
                switch ($key) {
                    'status' { $status = (Unquote $val).ToLowerInvariant() }
                    'x-adlc-sub-system' { $subSystem = Unquote $val }
                    'repos' {
                        $hasReposKey = $true
                        if ($val -match '^\[.*\]$') {
                            foreach ($e in (Split-FmList ($val.Substring(1, $val.Length - 2)))) {
                                $e2 = Unquote $e
                                if ($e2) { $repos.Add($e2) }
                            }
                        } elseif ($val -eq '') { $listKey = 'repos' }
                        else { $r = Unquote $val; if ($r) { $repos.Add($r) } }
                    }
                    'paths' {
                        if ($val -match '^\[.*\]$') {
                            foreach ($e in (Split-FmList ($val.Substring(1, $val.Length - 2)))) {
                                $e2 = Unquote $e
                                if ($e2) { $paths.Add($e2) }
                            }
                        } elseif ($val -eq '') { $listKey = 'paths' }
                        else { $p = Unquote $val; if ($p) { $paths.Add($p) } }
                    }
                }
            }
            continue
        }
        if (-not $fmDone) { continue }
        # body: backticked refs.
        # Outside a span: \\ is an escaped backslash, \` is a literal backtick.
        # Inside a span: \\ is preserved verbatim so a following ` still closes;
        # a standalone `\` emits a single backslash; \` after non-empty content
        # is kept as a literal backtick (PR #255).
        if ($line.IndexOf('`') -ge 0) {
            $len = $line.Length
            $inBt = $false
            $buf = [System.Text.StringBuilder]::new()
            $p = 0
            while ($p -lt $len) {
                $ch = $line[$p]
                $pair = if ($p + 1 -lt $len) { $line.Substring($p, 2) } else { '' }
                if (-not $inBt) {
                    if ($pair -eq '\\' -or $pair -eq '\`') {
                        $p += 2
                        continue
                    }
                    if ($ch -eq '`') {
                        $inBt = $true
                        $null = $buf.Clear()
                    }
                    $p++
                } else {
                    if ($pair -eq '\\') {
                        $null = $buf.Append('\\')
                        $p += 2
                        continue
                    }
                    if ($pair -eq '\`') {
                        if ($buf.Length -eq 0) {
                            Add-Symbol '\'
                            $inBt = $false
                            $null = $buf.Clear()
                        } else {
                            $null = $buf.Append('`')
                        }
                        $p += 2
                        continue
                    }
                    if ($ch -eq '`') {
                        Add-Symbol $buf.ToString()
                        $inBt = $false
                        $null = $buf.Clear()
                    } else {
                        $null = $buf.Append($ch)
                    }
                    $p++
                }
            }
        }
        # body: wikilinks
        $rest = $line
        while ($rest -match '\[\[([^\]]+)\]\]') {
            $wl = $Matches[1]
            $wl = ($wl -split '\|')[0]
            $wl = ($wl -split '#')[0]
            Add-Symbol $wl.Trim()
            $idx = $rest.IndexOf(']]')
            if ($idx -lt 0) { break }
            $rest = $rest.Substring($idx + 2)
        }
    }

    if ($status -in $archived) { return $null }  # superseded excluded entirely
    $id = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    if (-not $hasReposKey -and $repos.Count -eq 0) { $repos.Add($Repo) }

    [PSCustomObject]@{
        id         = $id
        family     = $Family
        sub_system = $subSystem
        status     = $status
        repos      = $repos
        paths      = $paths
        symbols    = $symbols
    }
}

function Get-MgRecords {
    param([string]$MemoryRoot, [string]$RepoName)
    $recs = [System.Collections.Generic.List[object]]::new()
    if (Test-Path -LiteralPath $MemoryRoot -PathType Container) {
        $files = Get-ChildItem -LiteralPath $MemoryRoot -Recurse -Filter *.md -File -ErrorAction SilentlyContinue |
            Sort-Object -Property FullName
        foreach ($f in $files) {
            $fam = Get-MgFamilyOfFile $f.FullName
            if (-not $fam) { continue }
            $rec = ConvertFrom-MgRecordFile -Path $f.FullName -Family $fam -Repo $RepoName
            if ($rec) { $recs.Add($rec) }
        }
    }
    return $recs
}

function ConvertFrom-MgGlobRe {
    param([string]$Glob)
    $r = $Glob
    foreach ($ch in @('\', '[', ']', '{', '}', '(', ')', '+', '^', '$', '|', '.')) {
        $r = $r.Replace($ch, '\' + $ch)
    }
    $r = $r.Replace('**', "`u{0001}")
    $r = $r.Replace('*', '[^/]*')
    $r = $r.Replace([string][char]1, '.*')
    $r = $r.Replace('?', '[^/]')
    return $r
}

function Test-MgPathMatch {
    param([string]$Pattern, [string]$File)
    if (-not $File) { return $false }
    $re = '^' + (ConvertFrom-MgGlobRe $Pattern) + '$'
    return ($File -match $re)
}

function ConvertTo-MgOverlay {
    param([object]$Graph, [object]$RecordsJson)

    $nodes = @($Graph.nodes)
    if (-not $nodes) { $nodes = @() }
    $recs = @($RecordsJson.records)
    if (-not $recs) { $recs = @() }

    $outRecs = [System.Collections.Generic.List[object]]::new()
    foreach ($r in $recs) {
        $pats = @($r.paths)
        $syms = @($r.symbols)
        $nids = [System.Collections.Generic.List[string]]::new()
        foreach ($n in $nodes) {
            $match = $false
            foreach ($p in $pats) {
                if (Test-MgPathMatch -Pattern $p -File $n.source_file) { $match = $true; break }
            }
            if (-not $match) {
                foreach ($s in $syms) {
                    if (-not ($s -is [string]) -or $s -eq '') { continue }
                    if ($s -ceq $n.label -or $s -ceq $n.id) { $match = $true; break }
                }
            }
            if (-not $match -and $n.source_file) {
                foreach ($s in $syms) {
                    if (-not ($s -is [string]) -or $s -eq '') { continue }
                    if ($s -ceq $n.source_file) { $match = $true; break }
                }
            }
            if ($match) { $null = $nids.Add($n.id) }
        }
        $outRecs.Add([PSCustomObject]@{
            id         = [string]$r.id
            family     = [string]$r.family
            sub_system = [string]$r.sub_system
            status     = [string]$r.status
            repos      = @(($r.repos | ForEach-Object { [string]$_ }))
            paths      = @($r.paths | ForEach-Object { [string]$_ })
            symbols    = @($r.symbols | ForEach-Object { [string]$_ })
            node_ids   = [string[]]@($nids.ToArray())
        })
    }

    $allAttached = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($r in $outRecs) { foreach ($n in $r.node_ids) { $null = $allAttached.Add($n) } }

    $commTuples = [System.Collections.Generic.List[object]]::new()
    foreach ($n in $nodes) {
        if ($allAttached.Contains($n.id)) {
            $commTuples.Add([PSCustomObject]@{
                cid = [int]$n.community
                label = if ($n.community_name) { $n.community_name } else { '' }
                nid = $n.id
            })
        }
    }
    $comms = [System.Collections.Generic.List[object]]::new()
    foreach ($g in ($commTuples | Sort-Object -Property cid)) {
        # already sorted; group by cid
    }
    $grouped = $commTuples | Group-Object -Property cid | Sort-Object -Property Name
    foreach ($grp in $grouped) {
        $comms.Add([PSCustomObject]@{
            id       = [int]$grp.Name
            label    = ($grp.Group | Select-Object -First 1).label
            node_ids = @($grp.Group | ForEach-Object { [string]$_.nid })
        })
    }

    [PSCustomObject]@{
        okf_version = $RecordsJson.okf_version
        repo        = $RecordsJson.repo
        records     = $outRecs
        communities = $comms
    }
}

function Invoke-MgCompileOverlay {
    param([string]$GraphPath, [string]$RecordsPath, [string]$RepoName, [string]$OutPath, [object]$RecordsObj)

    if (-not (Test-Path -LiteralPath $GraphPath)) {
        [Console]::Error.WriteLine("error: malformed graph.json: $GraphPath")
        exit 1
    }
    try {
        $graph = Get-Content -LiteralPath $GraphPath -Raw | ConvertFrom-Json -ErrorAction Stop
    } catch {
        [Console]::Error.WriteLine("error: malformed graph.json: $GraphPath")
        exit 1
    }
    if ($null -eq $graph.PSObject.Properties['nodes'] -or $graph.nodes -isnot [System.Collections.IEnumerable] -or $graph.nodes -is [string]) {
        [Console]::Error.WriteLine("error: malformed graph.json: $GraphPath")
        exit 1
    }
    foreach ($n in @($graph.nodes)) {
        if (-not $n.id -or $null -eq $n.community) {
            [Console]::Error.WriteLine("error: malformed graph.json: $GraphPath")
            exit 1
        }
    }

    if ($null -eq $RecordsObj) {
        $RecordsObj = Get-Content -LiteralPath $RecordsPath -Raw | ConvertFrom-Json
    }
    $recordsJson = $RecordsObj
    if (-not $RepoName) { $RepoName = $recordsJson.repo }
    $overlay = ConvertTo-MgOverlay -Graph $graph -RecordsJson $recordsJson
    $overlay.okf_version = $recordsJson.okf_version
    $overlay.repo = if ($RepoName) { $RepoName } else { $recordsJson.repo }

    # Byte-deterministic output: sorted keys, no timestamps.
    $sorted = Mg-SortJsonKeys ($overlay | ConvertTo-Json -Depth 10)
    $parent = Split-Path -Parent $OutPath
    if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    [System.IO.File]::WriteAllText($OutPath, $sorted + "`n")
}

# Recursively rewrite JSON with sorted object keys (parity with jq -S).
function Mg-SortJsonKeys {
    param([string]$JsonText)
    $obj = $JsonText | ConvertFrom-Json
    function Sort-Value([object]$v) {
        if ($null -eq $v) { return $null }
        if ($v -is [System.Management.Automation.PSCustomObject]) {
            $out = [ordered]@{}
            foreach ($p in ($v.PSObject.Properties | Sort-Object -Property Name)) {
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
    (Sort-Value $obj) | ConvertTo-Json -Depth 10
}

function Invoke-MgScanRecords {
    param([string]$RepoDir)
    $resolved = Resolve-MemoryRoot -Cwd $RepoDir

    $repoName = Get-MgRepoName $RepoDir
    if (-not $resolved.Root) {
        [PSCustomObject]@{ okf_version = $script:OkfVersion; repo = $repoName; records = @() } |
            ConvertTo-Json -Depth 10 -Compress
        return
    }
    $recs = Get-MgRecords -MemoryRoot $resolved.Root -RepoName $repoName
    [PSCustomObject]@{
        okf_version = $script:OkfVersion
        repo        = $repoName
        records     = @($recs)
    } | ConvertTo-Json -Depth 10 -Compress
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

function Invoke-MgSyncRepo {
    param(
        [string]$RepoDir,
        [string]$GraphFile = '',
        [string]$Provider = ''
    )
    $primaryCache = Join-Path $RepoDir '.adlc/code-graph/graph.json'
    $legacyCache = Join-Path $RepoDir '.adlc/graphify-cache/graph.json'
    $out = Join-Path $RepoDir 'docs/adlc/memory/graph/memory-graph.json'
    $resolvedGraph = ''

    if (-not $GraphFile -and $env:ADLC_CODE_GRAPH_FILE) { $GraphFile = $env:ADLC_CODE_GRAPH_FILE }
    if (-not $Provider -and $env:ADLC_CODE_GRAPH_PROVIDER) { $Provider = $env:ADLC_CODE_GRAPH_PROVIDER }

    if ($Provider -and ($Provider -notin @('auto', 'graphify', 'none'))) {
        [Console]::Error.WriteLine("error: invalid --provider '$Provider' (expected: auto, graphify, none)")
        exit 2
    }

    if ($GraphFile) {
        if (-not (Test-Path -LiteralPath $GraphFile -PathType Leaf)) {
            [Console]::Error.WriteLine("error: --graph-file not found: $GraphFile")
            exit 1
        }
        $resolvedGraph = $GraphFile
    } else {
        if (-not $Provider) {
            $Provider = if ($env:MG_NO_GRAPHIFY -eq '1') { 'none' } else { 'auto' }
        }

        $producerRan = $false
        $hasGraphify = [bool](Get-Command graphify -ErrorAction SilentlyContinue)
        if ($Provider -ne 'none' -and $hasGraphify) {
            $producerRan = $true
            Push-Location -LiteralPath $RepoDir
            try { graphify update . 2>$null | Out-Null } catch { } finally { Pop-Location }
            $preferred = Join-Path $RepoDir 'graphify-out/graph.json'
            $gtopPath = ''
            if (Test-Path -LiteralPath $preferred -PathType Leaf) {
                $gtopPath = $preferred
            } else {
                $gtop = Get-ChildItem -LiteralPath $RepoDir -Depth 1 -Filter 'graph.json' -File -ErrorAction SilentlyContinue |
                    Where-Object { [System.IO.Path]::GetRelativePath($RepoDir, $_.FullName) -like '*graphify*' } |
                    Select-Object -First 1
                if ($gtop) { $gtopPath = $gtop.FullName }
            }
            $cacheParent = Split-Path -Parent $primaryCache
            if ($gtopPath -and $gtopPath -ne $primaryCache) {
                New-Item -ItemType Directory -Force -Path $cacheParent | Out-Null
                Copy-Item -LiteralPath $gtopPath -Destination $primaryCache -Force
            } elseif (Test-Path -LiteralPath (Join-Path $RepoDir 'graph.json') -PathType Leaf) {
                New-Item -ItemType Directory -Force -Path $cacheParent | Out-Null
                Copy-Item -LiteralPath (Join-Path $RepoDir 'graph.json') -Destination $primaryCache -Force
            }
        } elseif ($Provider -eq 'graphify') {
            [Console]::Error.WriteLine("note: provider 'graphify' not available on PATH; checking cached graphs")
        }

        if (Test-Path -LiteralPath $primaryCache -PathType Leaf) {
            $resolvedGraph = $primaryCache
            if (-not $producerRan) {
                [Console]::Error.WriteLine("note: code-graph producer skipped/unavailable; reusing cached $primaryCache")
            }
        } elseif (Test-Path -LiteralPath $legacyCache -PathType Leaf) {
            $resolvedGraph = $legacyCache
            if (-not $producerRan) {
                [Console]::Error.WriteLine("note: code-graph producer skipped/unavailable; reusing legacy cached $legacyCache")
            }
        } elseif ($producerRan) {
            [Console]::Error.WriteLine("error: graphify ran but produced no graph.json, and no cache exists at $primaryCache (or legacy $legacyCache)")
            exit 1
        } else {
            [Console]::Error.WriteLine("error: no code-graph producer available and no cached graph.json at $primaryCache (or legacy $legacyCache)")
            exit 1
        }
    }

    $repoName = Get-MgRepoName $RepoDir
    $resolved = Resolve-MemoryRoot -Cwd $RepoDir
    if (-not $resolved.Root) {
        [Console]::Error.WriteLine("error: no memory root under $RepoDir")
        exit 1
    }
    $recs = Get-MgRecords -MemoryRoot $resolved.Root -RepoName $repoName
    $recordsObj = [PSCustomObject]@{
        okf_version = $script:OkfVersion
        repo        = $repoName
        records     = @($recs)
    }
    Invoke-MgCompileOverlay -GraphPath $resolvedGraph -RecordsPath '' -RepoName $repoName -OutPath $out -RecordsObj $recordsObj
}

function Show-MgUsage {
    [Console]::Error.WriteLine('usage: memory-graph-sync.ps1 scan-records --repo <dir> | compile-overlay <graph.json> <records.json> --repo <name> --out <path> | --repo <dir> [--graph-file <path>] [--provider <auto|graphify|none>]')
    exit 2
}

$cmd = $args[0]
$rest = @()
if ($args.Count -gt 1) { $rest = $args[1..($args.Count - 1)] }

switch ($cmd) {
    'scan-records' {
        $repo = ''
        $i = 0
        while ($i -lt $rest.Count) {
            switch ($rest[$i]) {
                '--repo' {
                    if ($i + 1 -lt $rest.Count) { $repo = $rest[$i + 1] }
                    $i += 2
                }
                default { Show-MgUsage }
            }
        }
        if (-not $repo) { Show-MgUsage }
        if (-not (Test-Path -LiteralPath $repo -PathType Container)) {
            [Console]::Error.WriteLine("error: --repo dir not found: $repo")
            exit 2
        }
        Invoke-MgScanRecords -RepoDir $repo
    }
    'compile-overlay' {
        $graph = ''; $records = ''; $repo = ''; $out = ''
        $i = 0
        while ($i -lt $rest.Count) {
            switch ($rest[$i]) {
                '--repo' { $repo = $rest[$i + 1]; $i += 2 }
                '--out' { $out = $rest[$i + 1]; $i += 2 }
                default {
                    if (-not $graph) { $graph = $rest[$i] }
                    elseif (-not $records) { $records = $rest[$i] }
                    else { Show-MgUsage }
                    $i += 1
                }
            }
        }
        if (-not $graph -or -not $records -or -not $out) { Show-MgUsage }
        Invoke-MgCompileOverlay -GraphPath $graph -RecordsPath $records -RepoName $repo -OutPath $out
    }
    '--repo' {
        $repo = ''; $graphFile = ''; $provider = ''
        $all = @('--repo') + $rest
        $i = 0
        while ($i -lt $all.Count) {
            switch ($all[$i]) {
                '--repo' {
                    if ($i + 1 -ge $all.Count) { Show-MgUsage }
                    $repo = $all[$i + 1]; $i += 2
                }
                '--graph-file' {
                    if ($i + 1 -ge $all.Count) { Show-MgUsage }
                    $graphFile = $all[$i + 1]; $i += 2
                }
                '--provider' {
                    if ($i + 1 -ge $all.Count) { Show-MgUsage }
                    $provider = $all[$i + 1]; $i += 2
                }
                default { Show-MgUsage }
            }
        }
        if (-not $repo) { Show-MgUsage }
        if (-not (Test-Path -LiteralPath $repo -PathType Container)) {
            [Console]::Error.WriteLine("error: --repo dir not found: $repo")
            exit 2
        }
        Invoke-MgSyncRepo -RepoDir $repo -GraphFile $graphFile -Provider $provider
    }
    default { Show-MgUsage }
}
