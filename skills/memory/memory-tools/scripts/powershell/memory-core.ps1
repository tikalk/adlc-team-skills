#Requires -Version 7.0
<#
.SYNOPSIS
    Pure PowerShell OKF v0.3 core library for ADLC memory-tools.
    Zero Python dependencies; zero skills -> adlc-cli coupling.

    Can be dot-sourced by sibling scripts OR invoked directly as a CLI:
      memory-core.ps1 resolve-root <cwd>
      memory-core.ps1 parse-frontmatter <file|->
      memory-core.ps1 trust-tier <file|->
      memory-core.ps1 resolve-path <ref> <source_file> <bundle_root> [okf_version]
      memory-core.ps1 load-subsystems <bundle_root>
#>

if (-not (Get-Variable -Name '_McCoreLoaded' -Scope Script -ErrorAction SilentlyContinue)) {
$script:_McCoreLoaded = $true

$script:McDecisionFamilies = @('adr', 'pdr', 'chdr')
$script:McCanonicalFamilies = @('adr', 'pdr', 'chdr', 'cdr')
$script:McExternalSchemes = @('http://', 'https://', 'mailto:', 'ftp://', 'tel:')

function Resolve-McRealPath {
    param([string]$Path)
    if (-not $Path) { return $null }
    try {
        $resolved = Resolve-Path -LiteralPath $Path -ErrorAction Stop
        $p = $resolved.ProviderPath
        # Resolve symlinks on POSIX/Windows via .NET if available
        if (Test-Path -LiteralPath $p -PathType Container) {
            $di = [System.IO.DirectoryInfo]::new($p)
            if ($di.LinkTarget) {
                $target = $di.ResolveLinkTarget($true)
                if ($target) { return $target.FullName }
            }
            return $di.FullName.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
        } else {
            $fi = [System.IO.FileInfo]::new($p)
            if ($fi.LinkTarget) {
                $target = $fi.ResolveLinkTarget($true)
                if ($target) { return $target.FullName }
            }
            return $fi.FullName
        }
    } catch {
        return $null
    }
}

function Test-McMemoryDirHasMarker {
    param([string]$MemDir, [string]$Kind)
    if (-not (Test-Path -LiteralPath $MemDir -PathType Container)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $MemDir 'index.md') -PathType Leaf) { return $true }
    if ($Kind -eq 'canonical' -and (Test-Path -LiteralPath (Join-Path $MemDir 'subsystems.yml') -PathType Leaf)) {
        return $true
    }
    $families = if ($Kind -eq 'canonical') { $script:McCanonicalFamilies } else { $script:McDecisionFamilies }
    foreach ($fam in $families) {
        if ((Test-Path -LiteralPath (Join-Path $MemDir $fam) -PathType Container) -or
            (Test-Path -LiteralPath (Join-Path $MemDir "$fam.md") -PathType Leaf) -or
            (Test-Path -LiteralPath (Join-Path (Join-Path $MemDir $fam) "$fam.md") -PathType Leaf)) {
            return $true
        }
    }
    return $false
}

function Find-McMemoryDir {
    param([string]$RootDir)
    $candidates = @(
        @{ Dir = (Join-Path $RootDir 'docs/memory'); Kind = 'canonical' },
        @{ Dir = (Join-Path $RootDir 'docs/adlc/memory'); Kind = 'transition' },
        @{ Dir = (Join-Path $RootDir '.adlc/memory'); Kind = 'legacy' }
    )
    foreach ($c in $candidates) {
        if (Test-McMemoryDirHasMarker -MemDir $c.Dir -Kind $c.Kind) {
            return @{ Root = (Resolve-McRealPath $c.Dir); Kind = $c.Kind }
        }
    }
    return $null
}

function Test-McIsWorkspaceRoot {
    param([string]$Dir)
    return (Test-Path -LiteralPath (Join-Path $Dir '.gitmodules') -PathType Leaf) -or
           (Test-Path -LiteralPath (Join-Path $Dir '.adlc/workspace.yml') -PathType Leaf)
}

function Test-McWorkspaceRootAbove {
    param([string]$Dir)
    $cur = $Dir
    while ($true) {
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { return $false }
        if (Test-McIsWorkspaceRoot -Dir $parent) { return $true }
        $cur = $parent
    }
}

function Find-McGitToplevel {
    param([string]$StartDir)
    if (Get-Command git -ErrorAction SilentlyContinue) {
        try {
            $top = & git -C $StartDir rev-parse --show-toplevel 2>$null
            if ($LASTEXITCODE -eq 0 -and $top -and (Test-Path -LiteralPath $top.Trim() -PathType Container)) {
                return (Resolve-McRealPath $top.Trim())
            }
        } catch {}
    }
    $cur = $StartDir
    while ($true) {
        if (Test-Path -LiteralPath (Join-Path $cur '.git')) {
            return $cur
        }
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { return $null }
        $cur = $parent
    }
}

function Resolve-MemoryRoot {
    param([string]$Cwd = '.')
    $cur = Resolve-McRealPath $Cwd
    if (-not $cur) { return @{ Root = ''; Kind = 'none' } }
    $toplevel = Find-McGitToplevel -StartDir $cur

    while ($true) {
        $found = Find-McMemoryDir -RootDir $cur
        if ($null -ne $found) { return $found }
        if (Test-McIsWorkspaceRoot -Dir $cur) { return @{ Root = ''; Kind = 'none' } }
        if ($toplevel -and $cur -eq $toplevel -and -not (Test-McWorkspaceRootAbove -Dir $cur)) {
            return @{ Root = ''; Kind = 'none' }
        }
        $parent = Split-Path -Parent $cur
        if (-not $parent -or $parent -eq $cur) { return @{ Root = ''; Kind = 'none' } }
        $cur = $parent
    }
}

# ---------------------------------------------------------------------------
# Minimal YAML 1.2 parser (OKF v0.3 frontmatter & subsystems.yml)
# ---------------------------------------------------------------------------

function Strip-McYamlComment {
    param([string]$Line)
    $inS = $false; $inD = $false; $n = $Line.Length; $i = 0
    while ($i -lt $n) {
        $ch = $Line[$i]
        if ($ch -eq '\' -and $inD) { $i += 2; continue }
        if ($ch -eq "'" -and -not $inD) {
            if ($inS -and ($i + 1) -lt $n -and $Line[$i + 1] -eq "'") { $i += 2; continue }
            $inS = -not $inS
        } elseif ($ch -eq '"' -and -not $inS) {
            $inD = -not $inD
        } elseif ($ch -eq '#' -and -not $inS -and -not $inD) {
            if ($i -eq 0 -or $Line[$i - 1] -eq ' ' -or $Line[$i - 1] -eq "`t") {
                return $Line.Substring(0, $i).TrimEnd()
            }
        }
        $i++
    }
    return $Line.TrimEnd()
}

function Split-McTopLevel {
    param([string]$Text, [char]$Sep)
    $parts = [System.Collections.Generic.List[string]]::new()
    $sb = [System.Text.StringBuilder]::new()
    $inS = $false; $inD = $false; $db = 0; $dk = 0; $i = 0; $n = $Text.Length
    while ($i -lt $n) {
        $ch = $Text[$i]
        if ($ch -eq '\' -and $inD -and ($i + 1) -lt $n) {
            [void]$sb.Append($ch)
            [void]$sb.Append($Text[$i + 1])
            $i += 2; continue
        }
        if ($ch -eq "'" -and -not $inD) {
            if ($inS -and ($i + 1) -lt $n -and $Text[$i + 1] -eq "'") {
                [void]$sb.Append("''"); $i += 2; continue
            }
            $inS = -not $inS
            [void]$sb.Append($ch)
        } elseif ($ch -eq '"' -and -not $inS) {
            $inD = -not $inD
            [void]$sb.Append($ch)
        } elseif (-not $inS -and -not $inD) {
            if ($ch -eq '{') { $db++; [void]$sb.Append($ch) }
            elseif ($ch -eq '}') { if ($db -gt 0) { $db-- }; [void]$sb.Append($ch) }
            elseif ($ch -eq '[') { $dk++; [void]$sb.Append($ch) }
            elseif ($ch -eq ']') { if ($dk -gt 0) { $dk-- }; [void]$sb.Append($ch) }
            elseif ($ch -eq $Sep -and $db -eq 0 -and $dk -eq 0) {
                $parts.Add($sb.ToString())
                [void]$sb.Clear()
            } else { [void]$sb.Append($ch) }
        } else { [void]$sb.Append($ch) }
        $i++
    }
    $parts.Add($sb.ToString())
    return ,$parts.ToArray()
}

function Find-McKeyColon {
    param([string]$Text)
    $inS = $false; $inD = $false; $db = 0; $dk = 0; $i = 0; $n = $Text.Length
    while ($i -lt $n) {
        $ch = $Text[$i]
        if ($ch -eq '\' -and $inD) { $i += 2; continue }
        if ($ch -eq "'" -and -not $inD) {
            if ($inS -and ($i + 1) -lt $n -and $Text[$i + 1] -eq "'") { $i += 2; continue }
            $inS = -not $inS
        } elseif ($ch -eq '"' -and -not $inS) {
            $inD = -not $inD
        } elseif (-not $inS -and -not $inD) {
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

function Unescape-McDoubleQuoted {
    param([string]$Raw)
    $sb = [System.Text.StringBuilder]::new()
    $i = 0; $n = $Raw.Length
    while ($i -lt $n) {
        if ($Raw[$i] -eq '\' -and ($i + 1) -lt $n) {
            $nxt = $Raw[$i + 1]
            switch ($nxt) {
                '"'  { [void]$sb.Append('"') }
                '\'  { [void]$sb.Append('\') }
                'n'  { [void]$sb.Append("`n") }
                'r'  { [void]$sb.Append("`r") }
                't'  { [void]$sb.Append("`t") }
                '/'  { [void]$sb.Append('/') }
                default { [void]$sb.Append('\'); [void]$sb.Append($nxt) }
            }
            $i += 2
        } else {
            [void]$sb.Append($Raw[$i])
            $i++
        }
    }
    return $sb.ToString()
}

function Parse-McScalarOrFlow {
    param([string]$Raw)
    $val = $Raw.Trim()
    if (-not $val) { return $null }

    if ($val.Length -ge 2 -and $val[0] -eq '"' -and $val[$val.Length - 1] -eq '"') {
        return (Unescape-McDoubleQuoted $val.Substring(1, $val.Length - 2))
    }
    if ($val.Length -ge 2 -and $val[0] -eq "'" -and $val[$val.Length - 1] -eq "'") {
        return $val.Substring(1, $val.Length - 2).Replace("''", "'")
    }
    if ($val.StartsWith('{') -and $val.EndsWith('}')) {
        $inner = $val.Substring(1, $val.Length - 2).Trim()
        $res = [ordered]@{}
        if (-not $inner) { return $res }
        foreach ($entry in (Split-McTopLevel -Text $inner -Sep ',')) {
            $e = $entry.Trim()
            if (-not $e) { continue }
            $ci = Find-McKeyColon $e
            if ($ci -eq -1) { $ci = $e.IndexOf(':') }
            if ($ci -eq -1) { continue }
            $k = [string](Parse-McScalarOrFlow $e.Substring(0, $ci))
            $res[$k] = Parse-McScalarOrFlow $e.Substring($ci + 1)
        }
        return $res
    }
    if ($val.StartsWith('[') -and $val.EndsWith(']')) {
        $inner = $val.Substring(1, $val.Length - 2).Trim()
        $items = [System.Collections.Generic.List[object]]::new()
        if ($inner) {
            foreach ($entry in (Split-McTopLevel -Text $inner -Sep ',')) {
                $e = $entry.Trim()
                if ($e) { $items.Add((Parse-McScalarOrFlow $e)) }
            }
        }
        return ,$items.ToArray()
    }
    if ($val -cin @('null', 'Null', 'NULL', '~')) { return $null }
    if ($val -cin @('true', 'True', 'TRUE')) { return $true }
    if ($val -cin @('false', 'False', 'FALSE')) { return $false }
    if ($val -match '^-?[0-9]+$') { return [long]$val }
    if ($val -match '^-?[0-9]+\.[0-9]+$') { return [double]$val }
    return $val
}

function Get-McIndent {
    param([string]$Line)
    $i = 0
    while ($i -lt $Line.Length -and $Line[$i] -eq ' ') { $i++ }
    return $i
}

function Skip-McBlank {
    param([string[]]$Lines, [int]$Idx)
    while ($Idx -lt $Lines.Length) {
        if ((Strip-McYamlComment $Lines[$Idx]).Trim()) { return $Idx }
        $Idx++
    }
    return $Lines.Length
}

function Parse-McYamlNode {
    param([string[]]$Lines, [int]$Idx, [int]$MinIndent)
    $Idx = Skip-McBlank $Lines $Idx
    if ($Idx -ge $Lines.Length) { return @{ Val = $null; Next = $Idx } }
    $ci = Get-McIndent $Lines[$Idx]
    if ($ci -lt $MinIndent) { return @{ Val = $null; Next = $Idx } }
    $st = (Strip-McYamlComment $Lines[$Idx]).TrimStart(' ')
    if ($st -eq '-' -or $st.StartsWith('- ')) {
        return (Parse-McYamlList $Lines $Idx $ci)
    }
    if ((Find-McKeyColon $st) -ne -1) {
        return (Parse-McYamlMap $Lines $Idx $ci)
    }
    return @{ Val = (Parse-McScalarOrFlow $st); Next = ($Idx + 1) }
}

function Parse-McYamlList {
    param([string[]]$Lines, [int]$Idx, [int]$ListIndent)
    $items = [System.Collections.Generic.List[object]]::new()
    while ($true) {
        $Idx = Skip-McBlank $Lines $Idx
        if ($Idx -ge $Lines.Length) { break }
        $ci = Get-McIndent $Lines[$Idx]
        if ($ci -ne $ListIndent) { break }
        $rl = Strip-McYamlComment $Lines[$Idx]
        $st = $rl.Substring($ci)
        if ($st -ne '-' -and -not $st.StartsWith('- ')) { break }

        $ad = $st.Substring(1).TrimStart(' ')
        if (-not $ad) {
            $r = Parse-McYamlNode $Lines ($Idx + 1) ($ListIndent + 1)
            $items.Add($r.Val)
            $Idx = $r.Next
            continue
        }
        $cpos = Find-McKeyColon $ad
        if ($cpos -ne -1 -and -not $ad.StartsWith('{') -and -not $ad.StartsWith('[')) {
            $itemIndent = $ci + $st.Length - $ad.Length
            $virt = [string[]]$Lines.Clone()
            $virt[$Idx] = (' ' * $itemIndent) + $ad
            $r = Parse-McYamlMap $virt $Idx $itemIndent
            $items.Add($r.Val)
            $Idx = $r.Next
        } else {
            $items.Add((Parse-McScalarOrFlow $ad))
            $Idx++
        }
    }
    return @{ Val = $items.ToArray(); Next = $Idx }
}

function Parse-McYamlMap {
    param([string[]]$Lines, [int]$Idx, [int]$MapIndent)
    $map = [ordered]@{}
    while ($true) {
        $Idx = Skip-McBlank $Lines $Idx
        if ($Idx -ge $Lines.Length) { break }
        $ci = Get-McIndent $Lines[$Idx]
        if ($ci -ne $MapIndent) { break }
        $rl = Strip-McYamlComment $Lines[$Idx]
        $st = $rl.Substring($ci)
        if ($st -eq '-' -or $st.StartsWith('- ')) { break }
        $cpos = Find-McKeyColon $st
        if ($cpos -eq -1) { break }

        $k = [string](Parse-McScalarOrFlow $st.Substring(0, $cpos))
        $vr = $st.Substring($cpos + 1).Trim()

        if ($vr -in @('|', '>', '|-', '>-')) {
            $blk = [System.Collections.Generic.List[string]]::new()
            $Idx++
            $bi = -1
            while ($Idx -lt $Lines.Length) {
                $ln = $Lines[$Idx]
                if (-not $ln.Trim()) { $blk.Add(''); $Idx++; continue }
                $ind = Get-McIndent $ln
                if ($ind -le $MapIndent) { break }
                if ($bi -eq -1) { $bi = $ind }
                $blk.Add($ln.Substring($bi))
                $Idx++
            }
            if ($vr.StartsWith('>')) {
                $map[$k] = (($blk | ForEach-Object { $_.Trim() }) -join ' ').Trim()
            } else {
                $map[$k] = ($blk -join "`n")
            }
        } elseif ($vr) {
            $map[$k] = Parse-McScalarOrFlow $vr
            $Idx++
        } else {
            $nidx = Skip-McBlank $Lines ($Idx + 1)
            if ($nidx -lt $Lines.Length) {
                $nind = Get-McIndent $Lines[$nidx]
                $nst = (Strip-McYamlComment $Lines[$nidx]).TrimStart(' ')
                if ($nind -gt $MapIndent) {
                    $r = Parse-McYamlNode $Lines $nidx $nind
                    $map[$k] = $r.Val
                    $Idx = $r.Next
                } elseif ($nind -eq $MapIndent -and ($nst -eq '-' -or $nst.StartsWith('- '))) {
                    $r = Parse-McYamlList $Lines $nidx $nind
                    $map[$k] = $r.Val
                    $Idx = $r.Next
                } else {
                    $map[$k] = $null
                    $Idx++
                }
            } else {
                $map[$k] = $null
                $Idx++
            }
        }
    }
    return @{ Val = $map; Next = $Idx }
}

function ConvertFrom-McYaml {
    param([string]$YamlText)
    if (-not $YamlText) { return $null }
    $lines = $YamlText -split "\r?\n"
    $r = Parse-McYamlNode $lines 0 0
    return $r.Val
}

function ConvertFrom-OkfFrontmatter {
    param([string]$Text)
    if (-not $Text) { return @{ Frontmatter = [ordered]@{}; Body = ''; RawFrontmatter = $null; HasFrontmatter = $false } }
    $cleaned = $Text.TrimStart([char]0xFEFF)
    $mOpen = [regex]::Match($cleaned, '^---[ \t]*\r?\n')
    if (-not $mOpen.Success) {
        return @{ Frontmatter = [ordered]@{}; Body = $Text; RawFrontmatter = $null; HasFrontmatter = $false }
    }
    $rest = $cleaned.Substring($mOpen.Length)
    $mClose = [regex]::Match($rest, '^(?:---|\.\.\.)[ \t]*(?:\r?\n|$)', [System.Text.RegularExpressions.RegexOptions]::Multiline)
    if (-not $mClose.Success) {
        return @{ Frontmatter = [ordered]@{}; Body = $Text; RawFrontmatter = $null; HasFrontmatter = $false }
    }
    $yamlBlock = $rest.Substring(0, $mClose.Index)
    $body = $rest.Substring($mClose.Index + $mClose.Length)
    $rawFm = $cleaned.Substring(0, $mOpen.Length + $mClose.Index + $mClose.Length).Replace("`r`n", "`n").Replace("`r", "`n")
    if (-not $rawFm.EndsWith("`n")) { $rawFm += "`n" }

    $parsed = ConvertFrom-McYaml $yamlBlock
    if (-not ($parsed -is [System.Collections.IDictionary])) {
        $parsed = [ordered]@{}
    }
    return @{ Frontmatter = $parsed; Body = $body; RawFrontmatter = $rawFm; HasFrontmatter = $true }
}

# ---------------------------------------------------------------------------
# OKF v0.3 §5.3 Trust tier computation
# ---------------------------------------------------------------------------

function ConvertTo-McIsoDateTimeOffset {
    param($Value)
    if ($Value -is [DateTimeOffset]) { return $Value }
    if ($Value -is [DateTime]) {
        return [DateTimeOffset]::new([DateTime]::SpecifyKind($Value, [DateTimeKind]::Utc))
    }
    if (-not ($Value -is [string])) { return $null }
    $raw = $Value.Trim()
    if (-not $raw) { return $null }
    if ($raw -notmatch '^\d{4}-\d{2}-\d{2}') { return $null }
    $dto = [DateTimeOffset]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ([DateTimeOffset]::TryParse($raw, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$dto)) {
        return $dto
    }
    return $null
}

function Get-OkfTrustTier {
    param($Frontmatter)
    if (-not ($Frontmatter -is [System.Collections.IDictionary])) { return 'unverified' }

    $genAt = $null
    if ($Frontmatter.Contains('generated') -and ($Frontmatter['generated'] -is [System.Collections.IDictionary])) {
        $gen = $Frontmatter['generated']
        if ($gen.Contains('at') -and $null -ne $gen['at']) {
            $genAt = ConvertTo-McIsoDateTimeOffset $gen['at']
            if ($null -eq $genAt) { return 'unverified' }
        }
    }

    if (-not $Frontmatter.Contains('verified')) { return 'unverified' }
    $verified = $Frontmatter['verified']
    if (-not ($verified -is [System.Collections.IEnumerable]) -or ($verified -is [string]) -or ($verified -is [System.Collections.IDictionary])) {
        return 'unverified'
    }

    $hasHuman = $false
    $hasProcess = $false
    foreach ($entry in $verified) {
        if (-not ($entry -is [System.Collections.IDictionary])) { continue }
        $actor = $entry['by']
        if (-not ($actor -is [string])) { continue }
        $actor = $actor.Trim()
        if ($null -ne $genAt) {
            $vAt = ConvertTo-McIsoDateTimeOffset $entry['at']
            if ($null -eq $vAt -or $vAt -lt $genAt) { continue }
        }
        if ($actor.StartsWith('human:') -and $actor.Length -gt 6) { $hasHuman = $true }
        elseif ($actor.StartsWith('process:') -and $actor.Length -gt 8) { $hasProcess = $true }
    }

    if ($hasHuman) { return 'human-reviewed' }
    if ($hasProcess) { return 'machine-confirmed' }
    return 'unverified'
}

# ---------------------------------------------------------------------------
# OKF v0.3 §6.2 + §12.1 Path resolution
# ---------------------------------------------------------------------------

function Test-McWithinBundle {
    param([string]$Candidate, [string]$BundleRes)
    $cNorm = $Candidate.Replace('\', '/')
    $bNorm = $BundleRes.Replace('\', '/').TrimEnd('/')
    return ($cNorm -eq $bNorm) -or $cNorm.StartsWith("$bNorm/")
}

function Resolve-OkfPath {
    param(
        [string]$Ref,
        [string]$SourceFile,
        [string]$BundleRoot,
        [string]$OkfVersion = ''
    )
    if (-not $Ref) { return $null }
    $raw = $Ref.Trim()
    if (-not $raw -or $raw.StartsWith('#')) { return $null }
    foreach ($scheme in $script:McExternalSchemes) {
        if ($raw.StartsWith($scheme)) { return $null }
    }

    $bundleRes = Resolve-McRealPath $BundleRoot
    if (-not $bundleRes) { return $null }

    if ($raw.StartsWith('[[') -and $raw.EndsWith(']]')) {
        $inner = $raw.Substring(2, $raw.Length - 4).Trim()
        if ($inner.Contains('|')) { $inner = $inner.Substring(0, $inner.IndexOf('|')).Trim() }
        if ($inner.Contains('#')) { $inner = $inner.Substring(0, $inner.IndexOf('#')).Trim() }
        $inner = $inner.TrimStart('/')
        if (-not $inner) { return $null }

        $cand = Resolve-McRealPath (Join-Path $bundleRes $inner)
        if ($cand -and (Test-McWithinBundle $cand $bundleRes) -and (Test-Path -LiteralPath $cand -PathType Leaf)) {
            return $cand
        }
        if (-not $inner.EndsWith('.md')) {
            $mdCand = Resolve-McRealPath (Join-Path $bundleRes "$inner.md")
            if ($mdCand -and (Test-McWithinBundle $mdCand $bundleRes) -and (Test-Path -LiteralPath $mdCand -PathType Leaf)) {
                return $mdCand
            }
        }
        return $null
    }

    $clean = $raw
    if ($clean.Contains('#')) { $clean = $clean.Substring(0, $clean.IndexOf('#')) }
    if ($clean.Contains('?')) { $clean = $clean.Substring(0, $clean.IndexOf('?')) }
    $clean = $clean.Trim()
    if (-not $clean) { return $null }

    if ($clean.StartsWith('/')) {
        $cand = Resolve-McRealPath (Join-Path $bundleRes $clean.TrimStart('/'))
        if ($cand -and (Test-McWithinBundle $cand $bundleRes) -and (Test-Path -LiteralPath $cand -PathType Leaf)) {
            return $cand
        }
        return $null
    }

    $srcParent = Resolve-McRealPath (Split-Path -Parent $SourceFile)
    if ($srcParent) {
        $cand = Resolve-McRealPath (Join-Path $srcParent $clean)
        if ($cand -and (Test-McWithinBundle $cand $bundleRes) -and (Test-Path -LiteralPath $cand -PathType Leaf)) {
            return $cand
        }
    }

    if ($OkfVersion -in @('', '0.2', '0.1', 'None', 'null')) {
        $fb = Resolve-McRealPath (Join-Path $bundleRes $clean)
        if ($fb -and (Test-McWithinBundle $fb $bundleRes) -and (Test-Path -LiteralPath $fb -PathType Leaf)) {
            return $fb
        }
    }

    return $null
}

# ---------------------------------------------------------------------------
# Subsystems loader & atomic write helper
# ---------------------------------------------------------------------------

function Get-OkfSubsystems {
    param([string]$BundleRoot)
    $subFile = Join-Path $BundleRoot 'subsystems.yml'
    if (-not (Test-Path -LiteralPath $subFile -PathType Leaf)) { return ,@() }
    $text = [System.IO.File]::ReadAllText($subFile, [System.Text.Encoding]::UTF8)
    $parsed = ConvertFrom-McYaml $text
    if ($null -eq $parsed) { return ,@() }

    $rawItems = $parsed
    if ($parsed -is [System.Collections.IDictionary]) {
        if ($parsed.Contains('subsystems')) { $rawItems = $parsed['subsystems'] }
        else { $rawItems = @($parsed.Keys) }
    }

    $names = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $addName = {
        param($n)
        if ($n -is [string]) {
            $c = $n.Trim()
            if ($c -and $seen.Add($c)) { $names.Add($c) }
        }
    }

    if ($rawItems -is [System.Collections.IDictionary]) {
        foreach ($k in $rawItems.Keys) { & $addName $k }
    } elseif ($rawItems -is [System.Collections.IEnumerable] -and -not ($rawItems -is [string])) {
        foreach ($item in $rawItems) {
            if ($item -is [string]) { & $addName $item }
            elseif ($item -is [System.Collections.IDictionary]) {
                foreach ($k in @('name', 'slug', 'id')) {
                    if ($item.Contains($k)) { & $addName $item[$k]; break }
                }
            }
        }
    }
    return ,$names.ToArray()
}

function ConvertTo-McStaleAfterDays {
    param($Value)
    if ($Value -is [int] -or $Value -is [long]) {
        if ($Value -ge 0) { return [int]$Value }
        return $null
    }
    if (-not ($Value -is [string])) { return $null }
    $raw = $Value.Trim().ToLowerInvariant()
    if ($raw -match '^(\d+)\s*([dwmy])?$') {
        $amt = [int]$Matches[1]
        $unit = if ($Matches[2]) { $Matches[2] } else { 'd' }
        $mult = switch ($unit) { 'd' { 1 } 'w' { 7 } 'm' { 30 } 'y' { 365 } }
        return $amt * $mult
    }
    return $null
}

function Write-McAtomicUtf8 {
    param([string]$Path, [string]$Content)
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        [void](New-Item -ItemType Directory -Path $parent -Force)
    }
    $base = Split-Path -Leaf $Path
    $tmp = Join-Path $parent ".$base.$([System.Guid]::NewGuid().ToString('N').Substring(0,8)).tmp"
    try {
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($tmp, $Content, $utf8NoBom)
        if (-not $IsWindows) {
            try { & chmod 0644 $tmp 2>$null } catch {}
        }
        [System.IO.File]::Move($tmp, $Path, $true)
    } catch {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        throw
    }
}

} # end guard

# ---------------------------------------------------------------------------
# Direct CLI dispatch (when executed rather than dot-sourced)
# ---------------------------------------------------------------------------

if ($MyInvocation.InvocationName -ne '.') {
    $cmd = if ($args.Count -ge 1) { $args[0] } else { '' }
    switch ($cmd) {
        'resolve-root' {
            $cwd = if ($args.Count -ge 2) { $args[1] } else { '.' }
            $res = Resolve-MemoryRoot -Cwd $cwd
            [Console]::WriteLine("$($res.Root)`t$($res.Kind)")
            exit 0
        }
        'parse-frontmatter' {
            $src = if ($args.Count -ge 2) { $args[1] } else { '-' }
            $text = if ($src -eq '-') { [Console]::In.ReadToEnd() } else { [System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8) }
            $res = ConvertFrom-OkfFrontmatter -Text $text
            $out = [ordered]@{ frontmatter = $res.Frontmatter; body = $res.Body }
            [Console]::WriteLine(($out | ConvertTo-Json -Depth 10 -Compress))
            exit 0
        }
        'trust-tier' {
            $src = if ($args.Count -ge 2) { $args[1] } else { '-' }
            $text = if ($src -eq '-') { [Console]::In.ReadToEnd() } else { [System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8) }
            $res = ConvertFrom-OkfFrontmatter -Text $text
            [Console]::WriteLine((Get-OkfTrustTier -Frontmatter $res.Frontmatter))
            exit 0
        }
        'resolve-path' {
            if ($args.Count -lt 4) { exit 2 }
            $ver = if ($args.Count -ge 5) { $args[4] } else { '' }
            $res = Resolve-OkfPath -Ref $args[1] -SourceFile $args[2] -BundleRoot $args[3] -OkfVersion $ver
            if ($res) {
                [Console]::WriteLine($res)
                exit 0
            }
            exit 1
        }
        'load-subsystems' {
            $b = if ($args.Count -ge 2) { $args[1] } else { '.' }
            foreach ($s in (Get-OkfSubsystems -BundleRoot $b)) {
                [Console]::WriteLine($s)
            }
            exit 0
        }
        default {
            [Console]::Error.WriteLine("usage: memory-core.ps1 <resolve-root|parse-frontmatter|trust-tier|resolve-path|load-subsystems> [args...]")
            exit 2
        }
    }
}
