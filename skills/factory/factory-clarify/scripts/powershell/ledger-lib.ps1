# ledger-lib.ps1 — the one record vocabulary every factory-clarify script uses (adlc-workspace#33).
# PowerShell twin of bash/ledger-lib.sh. Dot-sourced, never run; keep in lockstep.
#
# Record files: <PREFIX>-<slug>.md per class (ADR-, PDR-, CDR-, ChDR-, EVAL-);
# indexes and other files in a class dir are not records.
# Status: decision status semantics per record format:
#   - OKF v0.3 records: frontmatter `x-adlc-status` (first word, lowercased;
#     `Accepted (merged into ...)` -> accepted) is the decision status;
#     lifecycle `status:` (stable/deprecated) is not. A retired lifecycle
#     (deprecated, superseded, archived, obsolete, withdrawn, retired,
#     rejected) still wins over a legacy x-adlc-status saying Accepted.
#   - legacy records: a `### Status: **X**` heading for ChDR, else the first
#     word of frontmatter `status:`; lowercased, comment dropped.
#   pending (ADR/PDR/ChDR/Eval) — proposed, draft, discovered (no status is not pending)
#   pending (CDR) — open-only, matching team-boot/memory-stats: proposed, draft,
#              raw, captured, clarified, discovered, pending, handed off, or no status
#   accepted — accepted, completed (legacy), published (ChDR after publish)
#   anything else (rejected, superseded, deprecated, …) is neither.

$LedgerClasses = @('adr', 'pdr', 'cdr', 'chdr', 'evals')
$LedgerPrefixes = @{ adr = 'ADR-'; pdr = 'PDR-'; cdr = 'CDR-'; chdr = 'ChDR-'; evals = 'EVAL-' }

function Get-RecordGlob([string]$Class) {
    return ".adlc/drafts/$Class/$($LedgerPrefixes[$Class])*.md"
}

function Test-RecordFile([string]$Class, [string]$Name) {
    $p = $LedgerPrefixes[$Class]
    if (-not $p) { return $false }
    # -cmatch: case-sensitive like the bash glob (ChDR- is not CHDR-).
    return $Name -cmatch ('^' + [regex]::Escape($p) + '.*\.md$')
}

function Get-FrontmatterField([string]$Path, [string]$Key) {
    # Reads the whole leading --- block, no line cap (bash twin parity).
    $first = $true
    foreach ($line in [System.IO.File]::ReadLines($Path)) {
        $l = $line.TrimEnd("`r")
        if ($first) {
            if ($l -ne '---') { return '' }
            $first = $false
            continue
        }
        if ($l -eq '---') { return '' }
        if ($l.StartsWith("${Key}:")) {
            $v = $l.Substring($Key.Length + 1) -replace '#.*$', ''
            return $v.Trim().Trim('"').Trim()
        }
    }
    return ''
}

function Get-StatusHeading([string]$Path) {
    foreach ($line in [System.IO.File]::ReadLines($Path)) {
        $m = [regex]::Match($line, '^### Status: \*\*([A-Za-z-]+)\*\*')
        if ($m.Success) { return $m.Groups[1].Value }
    }
    return ''
}

function Get-RecordStatus([string]$Path, [string]$Class = '') {
    # OKF v0.3: x-adlc-status is the decision status unless the lifecycle is retired.
    # Legacy: ChDR heading wins; every other class frontmatter wins (bash twin parity).
    $fm = (Get-FrontmatterField $Path 'status').Trim()
    $xs = (Get-FrontmatterField $Path 'x-adlc-status').Trim()
    if ($xs) {
        $lifecycle = (($fm -split '\s+')[0]).ToLower() -replace '[^a-z-]', ''
        if (@('deprecated', 'superseded', 'archived', 'obsolete', 'withdrawn', 'retired', 'rejected') -contains $lifecycle) {
            $v = $lifecycle
        } else {
            $v = $xs
        }
    } elseif ($Class -eq 'chdr') {
        $v = Get-StatusHeading $Path
        if (-not $v) { $v = $fm }
    } else {
        $v = $fm
        if (-not $v) { $v = Get-StatusHeading $Path }
    }
    if (-not $v) { return '' }
    return (($v -split '\s+')[0].ToLower() -replace '[^a-z-]', '')
}

function Test-PendingStatus([string]$Status, [string]$Class = '') {
    # CDR: team-boot/memory-stats open-only rule (bash twin parity).
    if ($Class -eq 'cdr') {
        return @('', 'proposed', 'draft', 'raw', 'captured', 'clarified', 'discovered', 'pending', 'handed', 'handed-off', 'handedoff') -contains $Status
    }
    return @('proposed', 'draft', 'discovered') -contains $Status
}

function Test-AcceptedStatus([string]$Status) {
    return @('accepted', 'completed', 'published') -contains $Status
}
