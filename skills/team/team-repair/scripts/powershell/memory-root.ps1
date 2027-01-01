#!/usr/bin/env pwsh
# memory-root.ps1 - print where this working directory's decision records are.
# PowerShell twin of bash/memory-root.sh. Read-only: creates nothing.
#
# The three resolver functions are vendored byte-identical from change-clarify's
# chdr-lib.ps1; tests/unit/test_resolve_memory_root.py pins the copies.

function Test-MemoryRootMarker {
    param([string]$Root)
    foreach ($mem in @("docs/adlc/memory", ".adlc/memory")) {
        if (-not (Test-Path (Join-Path $Root $mem))) { continue }
        foreach ($fam in @("adr", "pdr", "chdr")) {
            if ((Test-Path (Join-Path $Root "$mem/$fam")) -or 
                (Test-Path (Join-Path $Root "$mem/$fam.md")) -or 
                (Test-Path (Join-Path $Root "$mem/$fam/$fam.md"))) {
                return $true
            }
        }
    }
    return $false
}

function Test-WorkspaceRootAbove {
    param([string]$Dir)
    $up = Split-Path $Dir -Parent
    while ($up -and $up -ne [System.IO.Path]::GetPathRoot($up)) {
        if ((Test-Path (Join-Path $up ".gitmodules")) -or (Test-Path (Join-Path $up ".adlc/workspace.yml"))) {
            return $true
        }
        $up = Split-Path $up -Parent
    }
    return $false
}

function Resolve-MemoryRoot {
    $dir = (Get-Location).Path
    $toplevel = (git -C $dir rev-parse --show-toplevel 2>$null)
    while ($dir -ne [System.IO.Path]::GetPathRoot($dir)) {
        if (Test-MemoryRootMarker -Root $dir) {
            return $dir
        }
        if ((Test-Path (Join-Path $dir ".gitmodules")) -or (Test-Path (Join-Path $dir ".adlc/workspace.yml"))) {
            return $dir
        }
        if ($toplevel -and ($dir -eq $toplevel) -and -not (Test-WorkspaceRootAbove -Dir $dir)) {
            return $dir
        }
        $dir = Split-Path $dir -Parent
    }
    if ($toplevel) { return $toplevel }
    return (Get-Location).Path
}

$root = if ($env:MEMORY_ROOT) { $env:MEMORY_ROOT } else { Resolve-MemoryRoot }
Write-Output "memory_root=$root"
$found = $false
foreach ($fam in @("adr", "pdr", "chdr")) {
    # every existing path, canonical layout first, then legacy .adlc/memory
    foreach ($path in @("$root/docs/adlc/memory/$fam", "$root/docs/adlc/memory/$fam.md",
                        "$root/.adlc/memory/$fam", "$root/.adlc/memory/$fam.md")) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if (Test-Path -LiteralPath $path -PathType Container) {
            $count = @(Get-ChildItem -LiteralPath $path -Recurse -File -Force |
                    Where-Object { $_.Name -like "$fam-*.md" }).Count
            Write-Output "${fam}: $path ($count record files)"
        } else {
            Write-Output "${fam}: $path (index file)"
        }
        $found = $true
    }
}
if (-not $found) { Write-Output "0 records — no store found" }
