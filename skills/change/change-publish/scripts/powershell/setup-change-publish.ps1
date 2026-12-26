#!/usr/bin/env pwsh
# setup-change-publish.ps1 — Setup for change-publish (self-contained)
$ErrorActionPreference = "Stop"

# Layout roots (.adlc/ machine pipeline; docs/adlc/ human-facing deliverables)
$ADLC_DIR = if ($env:ADLC_DIR) { $env:ADLC_DIR } else { ".adlc" }
$DOCS_ADLC_DIR = if ($env:DOCS_ADLC_DIR) { $env:DOCS_ADLC_DIR } else { "docs/adlc" }
$DOCS_ADLC_MEMORY = if ($env:DOCS_ADLC_MEMORY) { $env:DOCS_ADLC_MEMORY } else { "docs/adlc/memory" }
$DOCS_ADLC_PRODUCT = if ($env:DOCS_ADLC_PRODUCT) { $env:DOCS_ADLC_PRODUCT } else { "docs/adlc/product" }
$DOCS_ADLC_ARCHITECT = if ($env:DOCS_ADLC_ARCHITECT) { $env:DOCS_ADLC_ARCHITECT } else { "docs/adlc/architect" }
$ADLC_DRAFTS = if ($env:ADLC_DRAFTS) { $env:ADLC_DRAFTS } else { ".adlc/drafts" }

# Sibling library — chdr-lib.ps1 sits next to this script (each skill vendors
# its own copy).
. (Join-Path $PSScriptRoot "chdr-lib.ps1")

function Resolve-ProjectRoot {
    # Parity with the bash twin: resolve from the CALLER's cwd, not the
    # script location — the script lives in the skills tree, the project
    # is wherever the user (or a test) invoked it.
    $dir = (Get-Location).Path
    while ($dir -ne "") {
        if (Test-Path (Join-Path $dir ".adlc")) { return $dir }
        $parent = Split-Path $dir -Parent
        if ($parent -eq $dir) { break }
        $dir = $parent
    }
    $gitRoot = git rev-parse --show-toplevel 2>$null
    if ($gitRoot) { return $gitRoot }
    return (Get-Location).Path
}

$ProjectRoot = Resolve-ProjectRoot
$ChdrDraftsDir = Join-Path $projectRoot ".adlc/drafts/chdr"
#  published ChDRs live under docs/adlc/memory at the resolved store root
# (ADR-514) — promotion writes the new path only; legacy .adlc/memory/chdr
# stays read-compatible (dual-read).
$MemoryRoot = Resolve-MemoryRoot
$MemoryDir = Join-Path $MemoryRoot "docs/adlc/memory/chdr"
$MemoryIndex = Join-Path $MemoryRoot "docs/adlc/memory/chdr/chdr.md"
$LegacyMemoryDir = Join-Path $MemoryRoot ".adlc/memory/chdr"

# ID allocation: slugify(title) + collision check.
$IdAllocation = "slug"

# publish is a record-promotion write path: the store is created loudly when
# the resolved root has none (the store dir is the opt-in marker).
Ensure-MemoryStore -Root $MemoryRoot -Family chdr

$AcceptedChdrs = @()
$AcceptedCount = 0
$PublishedCount = 0
$draftFiles = @(Get-ChildItem -Path $ChdrDraftsDir -Filter "ChDR-*.md" -ErrorAction SilentlyContinue)
foreach ($f in $draftFiles) {
    $content = Get-Content $f.FullName -Raw
    if ($content -match '### Status: \*\*Accepted\*\*') {
        $AcceptedChdrs += ($f.BaseName -replace '\.md$','')
        $AcceptedCount++
    } elseif ($content -match '### Status: \*\*Published\*\*') {
        $PublishedCount++
    }
}
# Dual-read: count records in both the new and the legacy root.
$MemoryCount = @(Get-ChildItem -Path $MemoryDir -Filter "ChDR-*.md" -ErrorAction SilentlyContinue).Count + @(Get-ChildItem -Path $LegacyMemoryDir -Filter "ChDR-*.md" -ErrorAction SilentlyContinue).Count
$MemoryIndexExists = Test-Path $MemoryIndex

$output = @{
    REPO_ROOT = $projectRoot
    CHDR_DRAFTS_DIR = $ChdrDraftsDir
    MEMORY_DIR = $MemoryDir
    MEMORY_INDEX = $MemoryIndex
    id_allocation = $IdAllocation
    ACCEPTED_CHDRS = $AcceptedChdrs
    ACCEPTED_COUNT = $AcceptedCount
    PUBLISHED_COUNT = $PublishedCount
    MEMORY_COUNT = $MemoryCount
    MEMORY_INDEX_EXISTS = $MemoryIndexExists
}
$output | ConvertTo-Json -Compress
