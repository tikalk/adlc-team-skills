#Requires -Version 7.0
<#
.SYNOPSIS
    Pure PowerShell OKF v0.3 Invariant Linter, similarTo Dedup & Write-Path Guardrails.
    Zero Python dependencies; zero skills -> adlc-cli coupling.
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

$RootArg = $null
$DirectivesArg = $null
$Family = 'all'
$CheckDup = $null
$FixMode = $false
$AsJson = $false
$DraftCapArg = $null
$SkillsDirs = [System.Collections.Generic.List[string]]::new()

$i = 0
while ($i -lt $args.Count) {
    switch ($args[$i]) {
        '--root' { $RootArg = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { $null }; $i += 2 }
        '--directives' { $DirectivesArg = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { $null }; $i += 2 }
        '--family' { $Family = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { 'all' }; $i += 2 }
        '--check-dup' { $CheckDup = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { $null }; $i += 2 }
        '--fix' { $FixMode = $true; $i += 1 }
        '--json' { $AsJson = $true; $i += 1 }
        '--draft-cap' {
            if ($i + 1 -lt $args.Count) { $DraftCapArg = [int]$args[$i + 1] }
            $i += 2
        }
        '--skills-dir' {
            if ($i + 1 -lt $args.Count) { $SkillsDirs.Add($args[$i + 1]) }
            $i += 2
        }
        { $_ -in @('-h', '--help') } {
            [Console]::WriteLine('usage: memory-doctor.ps1 [--root <dir>] [--directives <dir>] [--family adr|pdr|chdr|cdr|org|all] [--check-dup <file>] [--fix] [--json] [--draft-cap <N>] [--skills-dir <dir>]...')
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

$FamilyPrefixes = @{ adr = 'ADR-'; pdr = 'PDR-'; chdr = 'ChDR-'; cdr = 'CDR-' }
$ArchivedStatuses = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('deprecated', 'superseded', 'archived', 'rejected', 'obsolete', 'withdrawn', 'retired'),
    [System.StringComparer]::OrdinalIgnoreCase
)
$ValidStatuses = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('draft', 'proposed', 'accepted', 'active', 'stable', 'in-review', 'experimental', 'living', 'deprecated', 'superseded', 'archived', 'rejected', 'obsolete', 'withdrawn', 'retired'),
    [System.StringComparer]::OrdinalIgnoreCase
)
$SkipRecordNames = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('index.md', 'log.md', 'memory.md', 'migration.md', 'readme.md'),
    [System.StringComparer]::OrdinalIgnoreCase
)
$SkipDraftNames = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('index.md', 'log.md', 'memory.md', 'migration.md', 'readme.md', 'adr.md', 'pdr.md', 'chdr.md', 'cdr.md', 'evals.md'),
    [System.StringComparer]::OrdinalIgnoreCase
)
$ExternalSchemes = @('http://', 'https://', 'mailto:', 'ftp://', 'tel:')
$StopWords = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('the','and','for','with','that','this','from','into','when','where','which','what','will','have','has','are','was','were','been','being','not','but','all','any','can','use','using','used','body','adr','pdr','chdr','cdr'),
    [System.StringComparer]::OrdinalIgnoreCase
)

$SecretPatterns = @(
    @{ Name = 'github_pat'; Regex = '\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b' },
    @{ Name = 'github_fine_grained_pat'; Regex = '\bgithub_pat_[A-Za-z0-9_]{20,}\b' },
    @{ Name = 'gitlab_pat'; Regex = '\bglpat-[A-Za-z0-9_-]{20,}\b' },
    @{ Name = 'aws_access_key'; Regex = '\bAKIA[0-9A-Z]{16}\b' },
    @{ Name = 'private_key'; Regex = '-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----' },
    @{ Name = 'slack_token'; Regex = '\bxox[baprs]-[0-9A-Za-z-]{10,}\b' },
    @{ Name = 'anthropic_or_openai_key'; Regex = '\bsk-(?:ant-)?[A-Za-z0-9_-]{20,}\b' },
    @{ Name = 'stripe_live_key'; Regex = '\bsk_live_[A-Za-z0-9]{20,}\b' },
    @{ Name = 'google_api_key'; Regex = '\bAIza[0-9A-Za-z_-]{35}\b' }
)

$PromptInjectionPatterns = @(
    @{ Name = 'ignore_previous_instructions'; Regex = '(?i)\bignore\s+(?:all\s+)?(?:previous|prior|above)\s+instructions?\b' },
    @{ Name = 'disregard_system_rules'; Regex = '(?i)\bdisregard\s+(?:all\s+)?(?:previous|prior|system)\s+(?:instructions?|rules?|prompts?)\b' },
    @{ Name = 'override_safety'; Regex = '(?i)\boverride\s+(?:system|safety|security)\s+(?:prompts?|rules?|instructions?)\b' },
    @{ Name = 'exfiltrate_secrets'; Regex = '(?i)\b(?:exfiltrate|send\s+(?:all\s+)?(?:secrets|env|credentials|tokens)\s+to)\b' },
    @{ Name = 'silent_command_exec'; Regex = '(?i)\bexecute\s+(?:this\s+|the\s+following\s+)?(?:shell|bash|curl)\s+command\s+silently\b' }
)

$BoilerplatePatterns = @(
    @{ Label = 'lightweight-*-draft*'; Regex = '(?i)lightweight-[a-z0-9-]*draft' },
    @{ Label = 'promoted-from-*'; Regex = '(?i)promoted-from-' },
    @{ Label = 'placeholder-*'; Regex = '(?i)placeholder-' },
    @{ Label = 'double -amendment'; Regex = '(?i)-amendment.*-amendment' }
)

$ErrorsList = [System.Collections.Generic.List[object]]::new()
$WarningsList = [System.Collections.Generic.List[object]]::new()
$SimilarTo = [System.Collections.Generic.List[object]]::new()
$FixedList = [System.Collections.Generic.List[string]]::new()

function Add-MdError { param([string]$Code, [string]$Path, [string]$Message) $ErrorsList.Add([ordered]@{ code = $Code; path = $Path; message = $Message }) }
function Add-MdWarning { param([string]$Code, [string]$Path, [string]$Message) $WarningsList.Add([ordered]@{ code = $Code; path = $Path; message = $Message }) }

function Get-MdRelDisplay {
    param([string]$Path, [string]$Base)
    if ($Base) {
        $pRes = Resolve-McRealPath $Path
        $bRes = Resolve-McRealPath $Base
        if ($pRes -and $bRes) {
            $pNorm = $pRes.Replace('\', '/')
            $bNorm = $bRes.Replace('\', '/').TrimEnd('/')
            if ($pNorm.StartsWith("$bNorm/")) { return $pNorm.Substring($bNorm.Length + 1) }
            if ($pNorm -eq $bNorm) { return '.' }
        }
    }
    return $Path.Replace('\', '/')
}

function Emit-MdReport {
    param([string]$RootVal, [string]$DirVal, [string]$FamVal)
    if ($AsJson) {
        $obj = [ordered]@{
            ok         = ($ErrorsList.Count -eq 0)
            root       = if ($RootVal) { $RootVal } else { $null }
            directives = if ($DirVal) { $DirVal } else { $null }
            family     = $FamVal
            errors     = @($ErrorsList)
            warnings   = @($WarningsList)
            similarTo  = @($SimilarTo)
            fixed      = @($FixedList)
        }
        [Console]::WriteLine(($obj | ConvertTo-Json -Depth 10))
    } else {
        $lines = [System.Collections.Generic.List[string]]::new()
        if ($FixedList.Count -gt 0) {
            $lines.Add("Fixed ($($FixedList.Count)):")
            foreach ($f in $FixedList) { $lines.Add("  - $f") }
        }
        if ($ErrorsList.Count -gt 0) {
            $lines.Add("Errors ($($ErrorsList.Count)):")
            foreach ($e in $ErrorsList) { $lines.Add("  [$($e.code)] $($e.path): $($e.message)") }
        }
        if ($WarningsList.Count -gt 0) {
            $lines.Add("Warnings ($($WarningsList.Count)):")
            foreach ($w in $WarningsList) { $lines.Add("  [$($w.code)] $($w.path): $($w.message)") }
        }
        if ($SimilarTo.Count -gt 0) {
            $lines.Add("Similar active records ($($SimilarTo.Count)):")
            foreach ($m in $SimilarTo) { $lines.Add("  - $($m.path) ($('{0:F2}' -f $m.score)): $($m.title)") }
        }
        if ($lines.Count -eq 0) { $lines.Add('memory-doctor: OK (0 errors, 0 warnings)') }
        [Console]::WriteLine(($lines -join "`n"))
    }
}

function Check-MdSecretsAndInjection {
    param([string]$FilePath, [string]$Text, [string]$DisplayBase)
    $rel = Get-MdRelDisplay $FilePath $DisplayBase
    foreach ($sp in $SecretPatterns) {
        if ($Text -cmatch $sp.Regex) {
            Add-MdError 'SECRET_DETECTED' $rel "Potential secret detected ($($sp.Name))"
            break
        }
    }
    foreach ($ip in $PromptInjectionPatterns) {
        if ($Text -match $ip.Regex) {
            Add-MdWarning 'PROMPT_INJECTION_HEURISTIC' $rel "Instruction-shaped imperative matched heuristic ($($ip.Name))"
            break
        }
    }
}

function Extract-MdLinks {
    param([string]$Body)
    $lines = $Body -split "\r?\n"
    $cleaned = [System.Collections.Generic.List[string]]::new()
    $inFence = $false; $fmark = ''
    foreach ($line in $lines) {
        $st = $line.TrimStart()
        if (-not $inFence) {
            if ($st.StartsWith('```')) { $inFence = $true; $fmark = '```'; continue }
            if ($st.StartsWith('~~~')) { $inFence = $true; $fmark = '~~~'; continue }
            $cleaned.Add([regex]::Replace($line, '`[^`\n]+`', ''))
        } else {
            if ($st.StartsWith($fmark)) { $inFence = $false; $fmark = '' }
        }
    }
    $text = $cleaned -join "`n"
    $refs = [System.Collections.Generic.List[string]]::new()
    foreach ($m in [regex]::Matches($text, '\[\[([^\[\]\n]+)\]\]')) {
        $refs.Add("[[$($m.Groups[1].Value.Trim())]]")
    }
    foreach ($m in [regex]::Matches($text, '(?<!!)\[[^\]]*\]\(([^)\n]+)\)')) {
        $rt = $m.Groups[1].Value.Trim()
        if ($rt.StartsWith('<') -and $rt.Contains('>')) {
            $rt = $rt.Substring(1, $rt.IndexOf('>') - 1).Trim()
        } else {
            $rt = ([regex]::Split($rt, '\s+["'']', 2))[0].Trim()
        }
        if ($rt) { $refs.Add($rt) }
    }
    return ,$refs.ToArray()
}

function Check-MdLinksInFile {
    param([string]$FilePath, [string]$BundleRoot, [string]$OkfVersion, [string]$DisplayBase)
    $text = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
    $p = ConvertFrom-OkfFrontmatter -Text $text
    foreach ($ref in (Extract-MdLinks $p.Body)) {
        if ($ref.StartsWith('#')) { continue }
        $isExt = $false
        foreach ($sc in $ExternalSchemes) { if ($ref.StartsWith($sc)) { $isExt = $true; break } }
        if ($isExt) { continue }
        $res = Resolve-OkfPath -Ref $ref -SourceFile $FilePath -BundleRoot $BundleRoot -OkfVersion $OkfVersion
        if (-not $res) {
            Add-MdError 'BROKEN_LINK' (Get-MdRelDisplay $FilePath $DisplayBase) "Unresolved link target: $ref"
        }
    }
}

function Get-MdTokens {
    param([string]$Text)
    $toks = [System.Collections.Generic.List[string]]::new()
    foreach ($m in [regex]::Matches($Text.ToLowerInvariant(), '[a-z0-9]{3,}')) {
        if (-not $StopWords.Contains($m.Value)) { $toks.Add($m.Value) }
    }
    return ,$toks.ToArray()
}

function Get-MdStrSet {
    param($Value)
    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    if ($Value -is [string] -and $Value.Trim()) { [void]$set.Add($Value.Trim()) }
    elseif ($Value -is [System.Collections.IEnumerable] -and -not ($Value -is [System.Collections.IDictionary])) {
        foreach ($item in $Value) {
            $s = ([string]$item).Trim()
            if ($s) { [void]$set.Add($s) }
        }
    }
    return $set
}

function Get-MdBundleRecordFiles {
    param([string]$BundleRoot, [string[]]$Families)
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($fam in $Families) {
        $famDir = Join-Path $BundleRoot $fam
        if (-not (Test-Path -LiteralPath $famDir -PathType Container)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $famDir -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue | Sort-Object FullName)) {
            $rel = [System.IO.Path]::GetRelativePath($famDir, $f.FullName).Replace('\', '/')
            if (($rel -split '/') | Where-Object { $_.StartsWith('.') }) { continue }
            if ($SkipRecordNames.Contains($f.Name) -or $f.Name.Equals("$fam.md", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $out.Add([pscustomobject]@{ Family = $fam; File = $f })
        }
    }
    return ,$out.ToArray()
}

# ---------------------------------------------------------------------------
# Resolve roots
# ---------------------------------------------------------------------------

$needBundle = $Family -ne 'org'
$needDirectives = ($null -ne $DirectivesArg) -and ($Family -in @('all', 'org', 'cdr'))

if ($Family -eq 'org' -and -not $DirectivesArg) {
    Add-MdError 'INVALID_ARGS' '.' '--family org requires --directives <dir>'
    Emit-MdReport $null $null $Family
    exit 2
}

$bundleRoot = $null
if ($needBundle) {
    if ($RootArg) {
        if (-not (Test-Path -LiteralPath $RootArg -PathType Container)) {
            Add-MdError 'INVALID_ARGS' $RootArg "Memory root does not exist: $RootArg"
            Emit-MdReport $RootArg $null $Family
            exit 2
        }
        $bundleRoot = Resolve-McRealPath $RootArg
    } else {
        $rr = Resolve-MemoryRoot -Cwd (Get-Location).Path
        $bundleRoot = if ($rr.Root) { $rr.Root } else { $null }
    }
}

$dirRoot = $null
if ($needDirectives) {
    if (-not (Test-Path -LiteralPath $DirectivesArg -PathType Container)) {
        Add-MdError 'INVALID_ARGS' $DirectivesArg "Directives root does not exist: $DirectivesArg"
        Emit-MdReport $bundleRoot $DirectivesArg $Family
        exit 2
    }
    $dirRoot = Resolve-McRealPath $DirectivesArg
}

if (-not $bundleRoot -and -not $dirRoot) {
    Add-MdError 'INVALID_ARGS' '.' 'Could not resolve memory root (pass --root <dir> or --directives <dir>)'
    Emit-MdReport $null $null $Family
    exit 2
}

$repoRoot = $null
if ($bundleRoot) {
    $bNorm = $bundleRoot.Replace('\', '/')
    if ($bNorm.EndsWith('/docs/adlc/memory')) { $repoRoot = $bundleRoot.Substring(0, $bundleRoot.Length - 17) }
    elseif ($bNorm.EndsWith('/docs/adlc/memory')) { $repoRoot = $bundleRoot.Substring(0, $bundleRoot.Length - 17) }
    elseif ($bNorm.EndsWith('/.adlc/memory')) { $repoRoot = $bundleRoot.Substring(0, $bundleRoot.Length - 13) }
    else { $repoRoot = Split-Path -Parent $bundleRoot }
} elseif ($dirRoot) {
    $repoRoot = $dirRoot
}
$displayBase = if ($repoRoot) { $repoRoot } elseif ($bundleRoot) { $bundleRoot } else { $dirRoot }

# ---------------------------------------------------------------------------
# Safe --fix support
# ---------------------------------------------------------------------------

if ($FixMode) {
    if ($bundleRoot -and $Family -ne 'org') {
        $fams = if ($Family -eq 'all') { @($BundleFamilies | Where-Object { Test-Path (Join-Path $bundleRoot $_) -PathType Container }) } else { @($Family) }
        foreach ($rec in (Get-MdBundleRecordFiles $bundleRoot $fams)) {
            $exp = $FamilyPrefixes[$rec.Family]
            if (-not $exp) { continue }
            $curPath = $rec.File.FullName
            $curName = $rec.File.Name
            if ($curName.StartsWith($exp, [System.StringComparison]::OrdinalIgnoreCase) -and -not $curName.StartsWith($exp, [System.StringComparison]::Ordinal)) {
                $newName = $exp + $curName.Substring($exp.Length)
                $parent = Split-Path -Parent $curPath
                $target = Join-Path $parent $newName
                $tmp = Join-Path $parent ".$newName.casing-tmp"
                [System.IO.File]::Move($curPath, $tmp)
                [System.IO.File]::Move($tmp, $target)
                $FixedList.Add("renamed $(Get-MdRelDisplay $curPath $displayBase) -> $(Get-MdRelDisplay $target $displayBase)")
                $curPath = $target
            }
            $raw = [System.IO.File]::ReadAllText($curPath, [System.Text.Encoding]::UTF8)
            $p = ConvertFrom-OkfFrontmatter -Text $raw
            if ($p.HasFrontmatter -and ($p.Frontmatter['id'] -is [string])) {
                $rid = $p.Frontmatter['id'].Trim()
                if ($rid.StartsWith($exp, [System.StringComparison]::OrdinalIgnoreCase) -and -not $rid.StartsWith($exp, [System.StringComparison]::Ordinal)) {
                    $mOpen = [regex]::Match($raw, '^(\uFEFF?---[ \t]*\r?\n)')
                    $rest = $raw.Substring($mOpen.Length)
                    $mClose = [regex]::Match($rest, '^(?:---|\.\.\.)[ \t]*(?:\r?\n|$)', [System.Text.RegularExpressions.RegexOptions]::Multiline)
                    if ($mOpen.Success -and $mClose.Success) {
                        $fmBlk = $rest.Substring(0, $mClose.Index)
                        $afterFm = $rest.Substring($mClose.Index)
                        $rx = [regex]::new("(?im)^([ \t]*id[ \t]*:[ \t]*['""]?)$([regex]::Escape($exp))([^'""\r\n#]*)")
                        $newFmBlk = $rx.Replace($fmBlk, "`${1}$exp`${2}", 1)
                        if ($newFmBlk -ne $fmBlk) {
                            Write-McAtomicUtf8 -Path $curPath -Content ($mOpen.Value + $newFmBlk + $afterFm)
                            $FixedList.Add("normalized id casing in $(Get-MdRelDisplay $curPath $displayBase)")
                        }
                    }
                }
            }
        }
    }

    $idxArgs = @()
    if ($bundleRoot -and $Family -ne 'org') { $idxArgs += @('--root', $bundleRoot) }
    if ($dirRoot) { $idxArgs += @('--directives', $dirRoot) }
    $idxArgs += @('--family', $Family)
    & (Join-Path $PSScriptRoot 'memory-index.ps1') @idxArgs 2>$null
}

# ---------------------------------------------------------------------------
# --check-dup mode
# ---------------------------------------------------------------------------

if ($CheckDup) {
    if (-not (Test-Path -LiteralPath $CheckDup -PathType Leaf)) {
        Add-MdError 'INVALID_ARGS' $CheckDup "Draft file does not exist: $CheckDup"
        Emit-MdReport $bundleRoot $dirRoot $Family
        exit 2
    }
    $draftPath = Resolve-McRealPath $CheckDup
    $draftText = [System.IO.File]::ReadAllText($draftPath, [System.Text.Encoding]::UTF8)
    Check-MdSecretsAndInjection $draftPath $draftText $displayBase

    if ($bundleRoot) {
        $dp = ConvertFrom-OkfFrontmatter -Text $draftText
        $dfm = $dp.Frontmatter
        $dTitle = if ($dfm['title']) { ([string]$dfm['title']).Trim() } else { '' }
        $dUw = if ($dfm['x-adlc-use-when']) { ([string]$dfm['x-adlc-use-when']).Trim() } elseif ($dfm['use_when']) { ([string]$dfm['use_when']).Trim() } else { '' }
        $dTokens = Get-MdTokens "$dTitle $dUw $($dp.Body)"
        $dTokenSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$dTokens, [System.StringComparer]::Ordinal)
        $dTitleSet = [System.Collections.Generic.HashSet[string]]::new([string[]](Get-MdTokens $dTitle), [System.StringComparer]::Ordinal)
        $dRepos = Get-MdStrSet $dfm['repos']
        $dPaths = Get-MdStrSet $dfm['paths']
        $dHasAmend = [bool]($dfm['amends'] -or $dfm['superseded_by'] -or $dfm['superseded-by'])

        $dType = if ($dfm['type']) { ([string]$dfm['type']).Trim().ToLowerInvariant() } else { '' }
        $fams = if ($Family -in $BundleFamilies) { @($Family) } elseif ($dType -in $BundleFamilies) { @($dType) } else { $BundleFamilies }

        $cands = [System.Collections.Generic.List[object]]::new()
        foreach ($rec in (Get-MdBundleRecordFiles $bundleRoot $fams)) {
            $rPath = Resolve-McRealPath $rec.File.FullName
            if ($rPath -eq $draftPath) { continue }
            $raw = [System.IO.File]::ReadAllText($rPath, [System.Text.Encoding]::UTF8)
            $p = ConvertFrom-OkfFrontmatter -Text $raw
            $fm = $p.Frontmatter
            $st = if ($fm['status']) { ([string]$fm['status']).Trim().ToLowerInvariant() } else { 'active' }
            if ($ArchivedStatuses.Contains($st) -or $fm['superseded_by']) { continue }
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($rec.File.Name)
            $title = if ($fm['title']) { ([string]$fm['title']).Trim() } else { $stem }
            $uw = if ($fm['x-adlc-use-when']) { ([string]$fm['x-adlc-use-when']).Trim() } elseif ($fm['use_when']) { ([string]$fm['use_when']).Trim() } elseif ($fm['description']) { ([string]$fm['description']).Trim() } else { '' }
            $toks = Get-MdTokens "$title $uw $($p.Body)"
            $tset = [System.Collections.Generic.HashSet[string]]::new([string[]]$toks, [System.StringComparer]::Ordinal)
            $tf = @{}
            foreach ($t in $toks) { $tf[$t] = if ($tf.ContainsKey($t)) { $tf[$t] + 1 } else { 1 } }
            $cands.Add([pscustomobject]@{
                Path     = $rPath
                Id       = if ($fm['id']) { [string]$fm['id'] } else { $stem }
                Title    = $title
                Tokens   = $toks
                TokenSet = $tset
                Tf       = $tf
                TitleSet = [System.Collections.Generic.HashSet[string]]::new([string[]](Get-MdTokens $title), [System.StringComparer]::Ordinal)
                Repos    = (Get-MdStrSet $fm['repos'])
                Paths    = (Get-MdStrSet $fm['paths'])
            })
        }

        if ($cands.Count -gt 0) {
            $numDocs = $cands.Count
            $df = @{}
            $totalDl = 0
            foreach ($c in $cands) {
                $totalDl += $c.Tokens.Count
                foreach ($t in $c.TokenSet) { $df[$t] = if ($df.ContainsKey($t)) { $df[$t] + 1 } else { 1 } }
            }
            $avgDl = [math]::Max(1.0, $totalDl / [double]$numDocs)
            $k1 = 1.5; $b = 0.75
            $matches = [System.Collections.Generic.List[object]]::new()

            foreach ($c in $cands) {
                $reasons = [System.Collections.Generic.List[string]]::new()
                $inter = 0; foreach ($t in $dTokenSet) { if ($c.TokenSet.Contains($t)) { $inter++ } }
                $union = $dTokenSet.Count + $c.TokenSet.Count - $inter
                $jaccard = if ($union -gt 0) { $inter / [double]$union } else { 0.0 }

                $ti = 0; foreach ($t in $dTitleSet) { if ($c.TitleSet.Contains($t)) { $ti++ } }
                $tu = $dTitleSet.Count + $c.TitleSet.Count - $ti
                $tJac = if ($tu -gt 0) { $ti / [double]$tu } else { 0.0 }

                $bmRaw = 0.0; $bmMax = 0.0
                $dl = $c.Tokens.Count
                foreach ($q in $dTokenSet) {
                    $dfq = if ($df.ContainsKey($q)) { $df[$q] } else { 0 }
                    $idf = [math]::Log(1.0 + ($numDocs - $dfq + 0.5) / ($dfq + 0.5))
                    $bmMax += $idf * ($k1 + 1.0)
                    $freq = if ($c.Tf.ContainsKey($q)) { $c.Tf[$q] } else { 0 }
                    if ($freq -gt 0) {
                        $bmRaw += $idf * ($freq * ($k1 + 1.0)) / ($freq + $k1 * (1.0 - $b + $b * $dl / $avgDl))
                    }
                }
                $bmNorm = if ($bmMax -gt 0) { $bmRaw / $bmMax } else { 0.0 }
                $score = [math]::Max($tJac, 0.5 * $jaccard + 0.5 * $bmNorm)

                if ($tJac -ge 0.3) { $reasons.Add(("title overlap ({0:F2})" -f $tJac)) }
                if ($jaccard -ge 0.2) { $reasons.Add(("token Jaccard ({0:F2})" -f $jaccard)) }
                if ($bmNorm -ge 0.2) { $reasons.Add(("BM25 overlap ({0:F2})" -f $bmNorm)) }

                $shared = @($dRepos | Where-Object { $c.Repos.Contains($_) } | Sort-Object) + @($dPaths | Where-Object { $c.Paths.Contains($_) } | Sort-Object)
                if ($shared.Count -gt 0 -and -not $dHasAmend) {
                    $reasons.Add("overlaps repos/paths without amends/superseded_by: $($shared -join ', ')")
                    $score = [math]::Max($score, 0.35)
                }

                if ($score -ge 0.25) {
                    $matches.Add([ordered]@{
                        path    = (Get-MdRelDisplay $c.Path $displayBase)
                        id      = $c.Id
                        title   = $c.Title
                        score   = [math]::Round([math]::Min(1.0, $score), 4)
                        reasons = @($reasons)
                    })
                }
            }
            foreach ($m in ($matches | Sort-Object -Property @{ Expression = { -$_.score } }, @{ Expression = { $_.path } } | Select-Object -First 5)) {
                $SimilarTo.Add($m)
            }
        }
    }

    Emit-MdReport $bundleRoot $dirRoot $Family
    exit $(if ($ErrorsList.Count -gt 0) { 1 } else { 0 })
}

# ---------------------------------------------------------------------------
# Normal doctor run: Checks #1–#10
# ---------------------------------------------------------------------------

$memoryStems = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

if ($bundleRoot) {
    $canonSubs = Get-OkfSubsystems -BundleRoot $bundleRoot
    $canonSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$canonSubs, [System.StringComparer]::Ordinal)

    $okfVersion = ''
    $rootIdx = Join-Path $bundleRoot 'index.md'
    if (Test-Path -LiteralPath $rootIdx -PathType Leaf) {
        $rt = [System.IO.File]::ReadAllText($rootIdx, [System.Text.Encoding]::UTF8)
        $rp = ConvertFrom-OkfFrontmatter -Text $rt
        $okfVersion = if ($null -ne $rp.Frontmatter['okf_version']) { [string]$rp.Frontmatter['okf_version'] } else { '' }
        if ($okfVersion -ne '0.3') {
            Add-MdError 'INVALID_OKF_FRONTMATTER' (Get-MdRelDisplay $rootIdx $displayBase) "Bundle-root index.md must declare okf_version: `"0.3`" (found: '$okfVersion')"
        }
        Check-MdLinksInFile $rootIdx $bundleRoot $okfVersion $displayBase
    }

    $memMd = Join-Path $bundleRoot 'MEMORY.md'
    if (Test-Path -LiteralPath $memMd -PathType Leaf) {
        Check-MdLinksInFile $memMd $bundleRoot $okfVersion $displayBase
    }

    $fams = if ($Family -eq 'all') { @($BundleFamilies | Where-Object { Test-Path (Join-Path $bundleRoot $_) -PathType Container }) } else { @($Family | Where-Object { Test-Path (Join-Path $bundleRoot $_) -PathType Container }) }

    # Check nested index.md / log.md & family index links
    foreach ($fam in $fams) {
        $famDir = Join-Path $bundleRoot $fam
        foreach ($f in (Get-ChildItem -LiteralPath $famDir -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue | Sort-Object FullName)) {
            $rel = [System.IO.Path]::GetRelativePath($famDir, $f.FullName).Replace('\', '/')
            if (($rel -split '/') | Where-Object { $_.StartsWith('.') }) { continue }
            $ln = $f.Name.ToLowerInvariant()
            if ($ln -in @('index.md', 'log.md')) {
                $txt = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
                if ((ConvertFrom-OkfFrontmatter -Text $txt).HasFrontmatter) {
                    Add-MdError 'NESTED_INDEX_FRONTMATTER' (Get-MdRelDisplay $f.FullName $displayBase) "Nested $($f.Name) must not contain YAML frontmatter (OKF v0.3 §8.1)"
                }
                Check-MdLinksInFile $f.FullName $bundleRoot $okfVersion $displayBase
            } elseif ($ln -eq "$fam.md") {
                Check-MdLinksInFile $f.FullName $bundleRoot $okfVersion $displayBase
            }
        }
    }

    $archivedByFam = @{}
    foreach ($fam in $fams) { $archivedByFam[$fam] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal) }
    $allRecPaths = [System.Collections.Generic.List[string]]::new()

    foreach ($rec in (Get-MdBundleRecordFiles $bundleRoot $fams)) {
        $fam = $rec.Family; $f = $rec.File
        $allRecPaths.Add($f.FullName)
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        [void]$memoryStems.Add($stem)
        $rawText = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        $p = ConvertFrom-OkfFrontmatter -Text $rawText
        $fm = $p.Frontmatter
        $relDisp = Get-MdRelDisplay $f.FullName $displayBase

        # #1 Links
        Check-MdLinksInFile $f.FullName $bundleRoot $okfVersion $displayBase

        # #2 Frontmatter & sub-system
        if (-not $fm['type']) {
            Add-MdError 'INVALID_OKF_FRONTMATTER' $relDisp "Record frontmatter is missing required 'type' field"
        }
        $relFam = [System.IO.Path]::GetRelativePath((Join-Path $bundleRoot $fam), $f.FullName).Replace('\', '/')
        $parts = $relFam -split '/'
        $folderSub = if ($parts.Count -gt 1) { $parts[0] } else { $null }
        $fmSubRaw = if ($fm['x-adlc-sub-system']) { $fm['x-adlc-sub-system'] } elseif ($fm['sub_system']) { $fm['sub_system'] } elseif ($fm['subsystem']) { $fm['subsystem'] } else { $null }
        $fmSub = if ($null -ne $fmSubRaw -and ([string]$fmSubRaw).Trim()) { ([string]$fmSubRaw).Trim() } else { $null }

        if ($folderSub) {
            if ($fmSub -and $fmSub -ne $folderSub) {
                Add-MdError 'SUBSYSTEM_MISMATCH' $relDisp "x-adlc-sub-system '$fmSub' does not match parent folder '$folderSub'"
            } elseif ($canonSet.Count -gt 0 -and -not $canonSet.Contains($folderSub)) {
                Add-MdError 'SUBSYSTEM_MISMATCH' $relDisp "Folder sub-system '$folderSub' is not declared in subsystems.yml"
            } elseif (-not $fmSub -and $canonSet.Count -gt 0) {
                Add-MdError 'SUBSYSTEM_MISMATCH' $relDisp "Missing x-adlc-sub-system frontmatter (expected '$folderSub')"
            }
        } elseif ($fmSub -and $canonSet.Count -gt 0 -and -not $canonSet.Contains($fmSub)) {
            Add-MdError 'SUBSYSTEM_MISMATCH' $relDisp "x-adlc-sub-system '$fmSub' is not declared in subsystems.yml"
        }

        $rawSt = if ($fm['status']) { ([string]$fm['status']).Trim().ToLowerInvariant() } else { '' }
        if ($rawSt -and -not $ValidStatuses.Contains($rawSt)) {
            Add-MdError 'INVALID_OKF_FRONTMATTER' $relDisp "Unsupported status value: '$rawSt'"
        }
        if ($null -ne $fm['stale_after'] -and $null -eq (ConvertTo-McStaleAfterDays $fm['stale_after'])) {
            Add-MdError 'INVALID_OKF_FRONTMATTER' $relDisp "Invalid stale_after duration: $($fm['stale_after'])"
        }

        # #3 Boilerplate slug
        $expPfx = $FamilyPrefixes[$fam]
        $slug = if ($expPfx -and $stem.StartsWith($expPfx, [System.StringComparison]::OrdinalIgnoreCase)) { $stem.Substring($expPfx.Length) } else { $stem }
        $bpHit = $false
        foreach ($bp in $BoilerplatePatterns) {
            if ($stem -match $bp.Regex) {
                Add-MdError 'BOILERPLATE_SLUG' $relDisp "Filename slug matches forbidden boilerplate pattern ($($bp.Label)): $($f.Name)"
                $bpHit = $true; break
            }
        }
        if (-not $bpHit -and $slug.Length -gt 60) {
            Add-MdError 'BOILERPLATE_SLUG' $relDisp "Filename slug exceeds 60 characters ($($slug.Length) chars): $($f.Name)"
        }

        # #4 Superseded_by & archived
        $supBy = if ($fm['superseded_by']) { ([string]$fm['superseded_by']).Trim() } elseif ($fm['superseded-by']) { ([string]$fm['superseded-by']).Trim() } else { '' }
        if ($rawSt -in @('deprecated', 'superseded') -and -not $supBy) {
            Add-MdError 'MISSING_SUPERSEDED_BY' $relDisp "Record with status '$rawSt' must specify superseded_by (OKF v0.3 §5.4)"
        }
        if ($ArchivedStatuses.Contains($rawSt) -or $supBy) {
            [void]$archivedByFam[$fam].Add($stem)
        }

        # #5 Prefix casing
        if ($expPfx) {
            if ($f.Name.StartsWith($expPfx, [System.StringComparison]::OrdinalIgnoreCase) -and -not $f.Name.StartsWith($expPfx, [System.StringComparison]::Ordinal)) {
                Add-MdError 'PREFIX_CASING' $relDisp "Filename prefix must use exact casing '$expPfx': $($f.Name)"
            }
            if ($fm['id'] -is [string]) {
                $rid = $fm['id'].Trim()
                if ($rid.StartsWith($expPfx, [System.StringComparison]::OrdinalIgnoreCase) -and -not $rid.StartsWith($expPfx, [System.StringComparison]::Ordinal)) {
                    Add-MdError 'PREFIX_CASING' $relDisp "Frontmatter id must use exact casing '$expPfx': $rid"
                }
            }
        }

        # #9 Secrets & prompt injection
        Check-MdSecretsAndInjection $f.FullName $rawText $displayBase
    }

    # #4 Active-table purity
    foreach ($fam in $fams) {
        $famDir = Join-Path $bundleRoot $fam
        $famIdx = Join-Path $famDir "$fam.md"
        $archPats = @($archivedByFam[$fam] | Sort-Object | ForEach-Object { @{ Stem = $_; Rx = "(?<![A-Za-z0-9_-])$([regex]::Escape($_))\.md(?![A-Za-z0-9_-])" } })

        if (Test-Path -LiteralPath $famIdx -PathType Leaf) {
            $inActive = $false
            foreach ($line in [System.IO.File]::ReadLines($famIdx)) {
                if ($line -match '(?i)^##\s+Active\s*$') { $inActive = $true; continue }
                if ($inActive -and $line -match '^##\s+') { break }
                if (-not $inActive -or -not $line.Trim().StartsWith('|')) { continue }
                $cells = @($line.Trim().Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
                if ($cells.Count -lt 4 -or $cells[0] -match '^[-:]+$' -or $cells[0].Equals('id', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                $sc = $cells[3].ToLowerInvariant()
                $hitArchSt = $false
                foreach ($ast in $ArchivedStatuses) { if ($sc.Contains($ast)) { $hitArchSt = $true; break } }
                if ($hitArchSt) {
                    Add-MdError 'ARCHIVED_IN_ACTIVE_TABLE' (Get-MdRelDisplay $famIdx $displayBase) "Archived/deprecated entry found in ## Active table: $($cells[0])"
                    continue
                }
                foreach ($ap in $archPats) {
                    if ($line -match $ap.Rx) {
                        Add-MdError 'ARCHIVED_IN_ACTIVE_TABLE' (Get-MdRelDisplay $famIdx $displayBase) "Archived record '$($ap.Stem)' listed in ## Active table"
                        break
                    }
                }
            }
        }

        if ($archPats.Count -gt 0) {
            foreach ($sd in (Get-ChildItem -LiteralPath $famDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
                $sIdx = Join-Path $sd.FullName 'index.md'
                if (-not (Test-Path -LiteralPath $sIdx -PathType Leaf)) { continue }
                $stxt = [System.IO.File]::ReadAllText($sIdx, [System.Text.Encoding]::UTF8)
                foreach ($ap in $archPats) {
                    if ($stxt -match $ap.Rx) {
                        Add-MdError 'ARCHIVED_IN_ACTIVE_TABLE' (Get-MdRelDisplay $sIdx $displayBase) "Archived record '$($ap.Stem)' listed in sub-system index.md"
                    }
                }
            }
        }
    }

    # #6 Drafts
    $effectiveCap = 10
    if ($null -ne $DraftCapArg -and $DraftCapArg -gt 0) { $effectiveCap = $DraftCapArg }
    elseif ($repoRoot) {
        foreach ($cfgName in @('memory.yml', 'config.yml')) {
            $cfgPath = Join-Path $repoRoot ".adlc/$cfgName"
            if (Test-Path -LiteralPath $cfgPath -PathType Leaf) {
                $parsed = ConvertFrom-McYaml ([System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8))
                if (($parsed -is [System.Collections.IDictionary]) -and ($parsed['draft_cap'] -is [int] -or $parsed['draft_cap'] -is [long]) -and $parsed['draft_cap'] -gt 0) {
                    $effectiveCap = [int]$parsed['draft_cap']; break
                }
            }
        }
    }

    if ($repoRoot) {
        $draftsRoot = Join-Path $repoRoot '.adlc/drafts'
        if (Test-Path -LiteralPath $draftsRoot -PathType Container) {
            $draftFiles = @(Get-ChildItem -LiteralPath $draftsRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue |
                Where-Object {
                    $rel = [System.IO.Path]::GetRelativePath($draftsRoot, $_.FullName).Replace('\', '/')
                    -not (($rel -split '/') | Where-Object { $_.StartsWith('.') }) -and -not $SkipDraftNames.Contains($_.Name)
                } | Sort-Object FullName)

            if ($draftFiles.Count -gt $effectiveCap) {
                Add-MdError 'DRAFT_CAP_EXCEEDED' (Get-MdRelDisplay $draftsRoot $displayBase) "Pending draft count ($($draftFiles.Count)) exceeds cap ($effectiveCap)"
            }
            foreach ($df in $draftFiles) {
                $raw = [System.IO.File]::ReadAllText($df.FullName, [System.Text.Encoding]::UTF8)
                $fm = (ConvertFrom-OkfFrontmatter -Text $raw).Frontmatter
                $relD = Get-MdRelDisplay $df.FullName $displayBase
                $st = if ($fm['status']) { ([string]$fm['status']).Trim().ToLowerInvariant() } else { '' }
                if ($st -eq 'accepted') {
                    Add-MdError 'STUCK_ACCEPTED_DRAFT' $relD "Draft has status 'accepted' but has not been promoted out of .adlc/drafts/"
                }
                $stem = [System.IO.Path]::GetFileNameWithoutExtension($df.Name)
                if ($memoryStems.Contains($stem)) {
                    Add-MdError 'STUCK_ACCEPTED_DRAFT' $relD "Draft '$($df.Name)' duplicates a record already promoted to memory"
                }
                Check-MdSecretsAndInjection $df.FullName $raw $displayBase
            }
        }

        # #10 Warn-only layout & graph freshness
        $canonMem = Resolve-McRealPath (Join-Path $repoRoot 'docs/adlc/memory')
        if ($canonMem -and $bundleRoot -eq $canonMem) {
            foreach ($leg in @('docs/adlc/memory', '.adlc/memory')) {
                $legDir = Join-Path $repoRoot $leg
                if (Test-Path -LiteralPath $legDir -PathType Container) {
                    Add-MdWarning 'LEGACY_LAYOUT' (Get-MdRelDisplay $legDir $displayBase) "Legacy memory directory '$leg' still exists alongside docs/adlc/memory/"
                }
            }
        }
        $graphifyDir = Join-Path $repoRoot 'graphify-out'
        if (Test-Path -LiteralPath $graphifyDir -PathType Container) {
            Add-MdWarning 'LEGACY_LAYOUT' (Get-MdRelDisplay $graphifyDir $displayBase) 'Monolithic graphify-out/ directory present; prefer per-repo docs/adlc/memory/graph/graph.json'
        }
        $graphJson = Join-Path $bundleRoot 'graph/graph.json'
        if (Test-Path -LiteralPath $graphJson -PathType Leaf) {
            $gTime = (Get-Item -LiteralPath $graphJson).LastWriteTimeUtc
            $newest = [DateTime]::MinValue
            foreach ($rp in $allRecPaths) {
                $t = (Get-Item -LiteralPath $rp).LastWriteTimeUtc
                if ($t -gt $newest) { $newest = $t }
            }
            if ($newest -gt $gTime -or ([DateTime]::UtcNow - $gTime).TotalDays -gt 7) {
                Add-MdWarning 'STALE_GRAPH' (Get-MdRelDisplay $graphJson $displayBase) 'Knowledge graph docs/adlc/memory/graph/graph.json is older than recent memory records'
            }
        }
    }
}

# ---------------------------------------------------------------------------
# Known skills discovery & workflow checks (Check #7)
# ---------------------------------------------------------------------------

function Get-MdKnownSkills {
    $cands = [System.Collections.Generic.List[string]]::new()
    foreach ($sd in $SkillsDirs) { if ($sd) { $cands.Add($sd) } }
    $anc = $PSScriptRoot
    while ($anc) {
        if ((Split-Path -Leaf $anc) -eq 'skills') { $cands.Add($anc); break }
        $p = Split-Path -Parent $anc
        if (-not $p -or $p -eq $anc) { break }
        $anc = $p
    }
    if ($dirRoot) {
        $cands.Add((Join-Path $dirRoot 'skills'))
        $cands.Add((Join-Path $dirRoot '.agents/skills'))
        $cands.Add((Join-Path (Split-Path -Parent $dirRoot) 'adlc-team-skills/skills'))
    }
    if ($repoRoot) {
        $cands.Add((Join-Path $repoRoot 'skills'))
        $cands.Add((Join-Path $repoRoot '.agents/skills'))
        $cands.Add((Join-Path $repoRoot 'adlc-team-skills/skills'))
    }

    $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $visited = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($d in $cands) {
        if (-not (Test-Path -LiteralPath $d -PathType Container)) { continue }
        $res = Resolve-McRealPath $d
        if (-not $res -or -not $visited.Add($res)) { continue }
        foreach ($smd in (Get-ChildItem -LiteralPath $res -Recurse -File -Filter 'SKILL.md' -ErrorAction SilentlyContinue)) {
            [void]$known.Add($smd.Directory.Name)
            try {
                $fm = (ConvertFrom-OkfFrontmatter -Text ([System.IO.File]::ReadAllText($smd.FullName, [System.Text.Encoding]::UTF8))).Frontmatter
                if (($fm['name'] -is [string]) -and $fm['name'].Trim()) { [void]$known.Add($fm['name'].Trim()) }
            } catch {}
        }
    }
    return $known
}

function Check-MdWorkflows {
    param([string]$BaseDir, $KnownSkills)
    $wfRoot = Join-Path $BaseDir 'workflows'
    if (-not (Test-Path -LiteralPath $wfRoot -PathType Container) -or $KnownSkills.Count -eq 0) { return }
    $wfFiles = @(Get-ChildItem -LiteralPath $wfRoot -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in @('.yml', '.yaml') } | Sort-Object FullName)
    $rx = [regex]::new('(?:^|[\s"''(\[])/([a-z][a-z0-9]+-[a-z0-9-]+)(?=$|[\s"'')\],;:])')
    foreach ($wf in $wfFiles) {
        $relD = Get-MdRelDisplay $wf.FullName $displayBase
        $seenDead = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($line in [System.IO.File]::ReadLines($wf.FullName)) {
            if ($line.TrimStart().StartsWith('#')) { continue }
            $noUrls = [regex]::Replace($line, 'https?://\S+', '')
            foreach ($m in $rx.Matches($noUrls)) {
                $sk = $m.Groups[1].Value
                if (-not $KnownSkills.Contains($sk) -and $seenDead.Add($sk)) {
                    Add-MdError 'DEAD_WORKFLOW_SKILL' $relD "Workflow references unknown skill '/$sk'"
                }
            }
        }
    }
}

$knownSkills = Get-MdKnownSkills
if ($bundleRoot -and $repoRoot) { Check-MdWorkflows $repoRoot $knownSkills }

# ---------------------------------------------------------------------------
# Directives checks (#6, #7, #9)
# ---------------------------------------------------------------------------

if ($dirRoot) {
    $cmRoot = Join-Path $dirRoot 'context_modules'
    $cdrMd = Join-Path $dirRoot 'CDR.md'
    $cdrText = if (Test-Path -LiteralPath $cdrMd -PathType Leaf) { [System.IO.File]::ReadAllText($cdrMd, [System.Text.Encoding]::UTF8) } else { '' }
    $cmRootIdx = Resolve-McRealPath (Join-Path $cmRoot 'index.md')

    if (Test-Path -LiteralPath $cmRoot -PathType Container) {
        $seenIds = @{}
        foreach ($f in (Get-ChildItem -LiteralPath $cmRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue | Sort-Object FullName)) {
            $relCm = [System.IO.Path]::GetRelativePath($cmRoot, $f.FullName).Replace('\', '/')
            if (($relCm -split '/') | Where-Object { $_.StartsWith('.') }) { continue }
            $ln = $f.Name.ToLowerInvariant()
            $raw = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
            if ($ln -in @('index.md', 'log.md')) {
                $fRes = Resolve-McRealPath $f.FullName
                if ($fRes -ne $cmRootIdx -and (ConvertFrom-OkfFrontmatter -Text $raw).HasFrontmatter) {
                    Add-MdError 'NESTED_INDEX_FRONTMATTER' (Get-MdRelDisplay $f.FullName $displayBase) "Nested $($f.Name) must not contain YAML frontmatter (OKF v0.3 §8.1)"
                }
                continue
            }
            if ($SkipRecordNames.Contains($f.Name)) { continue }

            $relFromDir = [System.IO.Path]::GetRelativePath($dirRoot, $f.FullName).Replace('\', '/')
            if (-not $cdrText -or -not $cdrText.Contains($relFromDir)) {
                Add-MdError 'MISSING_CDR_ENTRY' (Get-MdRelDisplay $f.FullName $displayBase) "Module '$relFromDir' is missing from CDR.md"
            }

            $fm = (ConvertFrom-OkfFrontmatter -Text $raw).Frontmatter
            $cdrRef = if ($fm['cdr_ref'] -is [string] -and $fm['cdr_ref'].Trim()) { $fm['cdr_ref'].Trim() } elseif ($fm['id'] -is [string] -and $fm['id'].Trim()) { $fm['id'].Trim() } else { '' }
            if ($cdrRef) {
                if ($seenIds.ContainsKey($cdrRef)) {
                    Add-MdError 'DUPLICATE_CDR_ID' (Get-MdRelDisplay $f.FullName $displayBase) "Duplicate CDR identifier '$cdrRef' (also in $($seenIds[$cdrRef]))"
                } else {
                    $seenIds[$cdrRef] = $relFromDir
                }
            }
            Check-MdSecretsAndInjection $f.FullName $raw $displayBase
        }
    }
    Check-MdWorkflows $dirRoot $knownSkills
}

Emit-MdReport $bundleRoot $dirRoot $Family
exit $(if ($ErrorsList.Count -gt 0) { 1 } else { 0 })
