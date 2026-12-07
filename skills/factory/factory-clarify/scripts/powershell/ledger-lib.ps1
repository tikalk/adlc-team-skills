# ledger-lib.ps1 — the one record vocabulary every factory-clarify script uses (adlc-workspace#33).
# PowerShell twin of bash/ledger-lib.sh. Dot-sourced, never run; keep in lockstep.
#
# Record files: <PREFIX>-<slug>.md per class (ADR-, PDR-, CDR-, ChDR-, EVAL-);
# indexes and other files in a class dir are not records.
# Status (first word of frontmatter `status:`, lowercased, comment dropped):
#   pending  — proposed, draft, discovered (no status is not pending)
#   accepted — accepted, completed (legacy), published (ChDR after publish)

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

function Get-RecordStatus([string]$Path) {
    $v = (Get-FrontmatterField $Path 'status').Trim()
    if (-not $v) { return '' }
    return (($v -split '\s+')[0].ToLower() -replace '[^a-z-]', '')
}

function Test-PendingStatus([string]$Status) {
    return @('proposed', 'draft', 'discovered') -contains $Status
}

function Test-AcceptedStatus([string]$Status) {
    return @('accepted', 'completed', 'published') -contains $Status
}
