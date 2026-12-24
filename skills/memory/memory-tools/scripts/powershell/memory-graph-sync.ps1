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
        # body: backticked refs
        $parts = $line -split '`'
        for ($j = 1; $j -lt $parts.Count; $j += 2) { Add-Symbol $parts[$j] }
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

function Show-MgUsage {
    [Console]::Error.WriteLine('usage: memory-graph-sync.ps1 scan-records --repo <dir>')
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
    default { Show-MgUsage }
}
