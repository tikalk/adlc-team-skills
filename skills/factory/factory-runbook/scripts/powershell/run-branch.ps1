#!/usr/bin/env pwsh
# run-branch.ps1 — check out the intent or mission run branch in the project root
# (PowerShell twin of run-branch.sh; ADR-431-amendment §1, adlc-workspace#26;
# --kind code under ADR-473).
#
# Usage: run-branch.ps1 [--kind <intent|code>] (default intent).
#
# Factory run context (ADLC_RUN_ID, ADR-444; in a raw lane run the lane's
# WORKFLOW_INPUTS.run_id, adopted through run-context.ps1): check out
# factory/intent/<repo>-<iid> from ADLC_ISSUE_REF (<group>/<repo>#<iid>), or
# factory/intent/run-<run_id> without an issue (intent, the default);
# factory/mission/<repo>-<iid> from ADLC_ISSUE_REF, or
# factory/mission/run-<run_id> without an issue (with --kind code), reusing the local branch or
# continuing from origin (local copy fast-forwarded; diverged halts), else
# creating it — a new intent branch from HEAD, a new code branch from origin's
# default branch (never from the checked-out intent branch, SF-SKILL-08).
# The branch is shared by both intent lanes and by re-dispatches
# of the same issue. Without a run context: no-op (interactive sessions never
# switch branches). Prints the branch name on stdout.
#
# Target branch (SF-FIX-23): when the run was dispatched against a branch
# other than the default one (ADLC_TARGET_BRANCH, else
# WORKFLOW_INPUTS.target_branch; resolved by target-branch.ps1), that branch
# takes the default branch's place here: a new run branch (code or intent)
# starts from origin/<target>, and an existing intent branch is caught up with
# origin/<target>. A target that is invalid or missing on origin stops the
# helper (exit 2): it never falls back to the default branch. Without a
# target nothing changes.
#
# Origin that does not answer (factory-sandbox#20): a runner pod can lose DNS
# or the network for a few seconds, and one unanswered call used to end the
# run ("target branch ... was not found on origin"). A call that asks origin
# whether a branch exists, and each fetch, is tried again after 5, 15 and 30
# seconds before the helper gives up (ADLC_ORIGIN_RETRY_DELAYS: the waits in
# seconds, space separated; "" = one try only). Only origin's own "no such
# branch" answer (git ls-remote exit 2) is taken as "not there" at once.
# After the last try the helper does what it did before: a missing target
# stops it, a run branch it cannot see is treated as new.

$ErrorActionPreference = 'Stop'
$script:ErrorView = 'ConciseView'

function Die([string]$Message) {
    [Console]::Error.WriteLine("run-branch: $Message")
    exit 2
}

$originDelays = @(5, 15, 30)
if ($null -ne $env:ADLC_ORIGIN_RETRY_DELAYS) {
    $tokens = @($env:ADLC_ORIGIN_RETRY_DELAYS -split '\s+' | Where-Object { $_ -ne '' })
    if (@($tokens | Where-Object { $_ -notmatch '^[0-9]+$' }).Count -gt 0) {
        [Console]::Error.WriteLine("run-branch: ignoring ADLC_ORIGIN_RETRY_DELAYS ($($env:ADLC_ORIGIN_RETRY_DELAYS)): not whole seconds")
    } else {
        $originDelays = @($tokens | ForEach-Object { [int]$_ })
    }
}

# Does origin have refs/heads/<name>? 0 yes; 1 no (origin answered); 3 origin
# did not answer, after every try.
function Test-OriginHead([string]$Ref) {
    $rc = 0
    foreach ($d in @($null) + $originDelays) {
        if ($null -ne $d) {
            [Console]::Error.WriteLine("run-branch: origin did not answer (git exit $rc) — trying again in ${d}s")
            Start-Sleep -Seconds $d
        }
        git ls-remote --exit-code --heads origin $Ref *> $null
        $rc = $LASTEXITCODE
        if ($rc -eq 0) { return 0 }
        if ($rc -eq 2) { return 1 }
    }
    return 3
}

# git fetch -q origin <refspec>, tried again after each wait. -Quiet hides
# git's and the retry's messages (as the callers' 2>$null did).
function Invoke-OriginFetch([string]$Refspec, [switch]$Quiet) {
    foreach ($d in @($null) + $originDelays) {
        if ($null -ne $d) {
            if (-not $Quiet) { [Console]::Error.WriteLine("run-branch: fetch from origin failed — trying again in ${d}s") }
            Start-Sleep -Seconds $d
        }
        if ($Quiet) { git fetch -q origin $Refspec *> $null } else { git fetch -q origin $Refspec }
        if ($LASTEXITCODE -eq 0) { return $true }
    }
    return $false
}

# origin's default branch name, as origin reports it (empty when it does not).
function Get-OriginDefault {
    foreach ($line in @(git ls-remote --symref origin HEAD 2>$null)) {
        if ($line -match '^ref: refs/heads/(\S+)\s+HEAD$') { return $Matches[1] }
    }
    return ''
}

$kind = 'intent'
for ($i = 0; $i -lt $args.Count; $i++) {
    switch -Regex ($args[$i]) {
        '^--kind$' { $i++; if ($i -ge $args.Count) { Die 'missing --kind value' }; $kind = [string]$args[$i]; continue }
        default    { Die "unknown argument: $($args[$i])" }
    }
}
if ($kind -notin @('intent', 'code')) { Die "unsupported --kind: $kind (expected 'intent' or 'code')" }

# Raw lane runs (reviews, autonomous missions) carry the run id only in
# WORKFLOW_INPUTS; adopt it before deciding there is no run context.
$AdlcRunContextSource = ''
if (-not $env:ADLC_RUN_ID) { . (Join-Path $PSScriptRoot 'run-context.ps1') }
# A review run is a lane run too, but it has no issue (the lane's issue_ref is
# the MR ref) and nothing to publish: stay a no-op there (SF-FIX-11).
if ($env:ADLC_RUN_ID -and $AdlcRunContextSource -eq 'lane' -and -not $env:ADLC_ISSUE_REF) {
    [Console]::Error.WriteLine('run-branch: review run (a lane run id and no issue) — skipped')
    exit 0
}
if (-not $env:ADLC_RUN_ID) {
    [Console]::Error.WriteLine("run-branch: no run context (ADLC_RUN_ID unset, no run_id in WORKFLOW_INPUTS) — skipped")
    exit 0
}
if ($env:ADLC_RUN_ID -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { Die "invalid ADLC_RUN_ID" }

# The branch this run works against, when it is not the default branch
# (SF-FIX-23). Empty = the default branch, as always.
$AdlcTargetBranchError = ''
. (Join-Path $PSScriptRoot 'target-branch.ps1')
if ($AdlcTargetBranchError) { Die $AdlcTargetBranchError }
$target = if ($env:ADLC_TARGET_BRANCH) { $env:ADLC_TARGET_BRANCH } else { '' }

$root = git rev-parse --show-toplevel 2>$null
if ($LASTEXITCODE -ne 0 -or -not $root) { Die "not inside a git work tree" }
Set-Location $root.Trim()

$branch = $null
$prefix = if ($kind -eq 'code') { 'factory/mission' } else { 'factory/intent' }
if ($env:ADLC_ISSUE_REF) {
    # Never build anything but a plain <path>#<number>
    # (same rule as open-mr.ps1).
    if ($env:ADLC_ISSUE_REF -like '*..*') { Die "invalid ADLC_ISSUE_REF" }
    if ($env:ADLC_ISSUE_REF -match '^(([A-Za-z0-9_][A-Za-z0-9._-]*/)+([A-Za-z0-9_][A-Za-z0-9._-]*))#([0-9]+)$') {
        $branch = "$prefix/$($Matches[3])-$($Matches[4])"
    } else { Die "invalid ADLC_ISSUE_REF" }
} else {
    $branch = "$prefix/run-$($env:ADLC_RUN_ID)"
}

git check-ref-format "refs/heads/$branch" 2>$null
if ($LASTEXITCODE -ne 0) { Die "invalid ref name: $branch" }

# A target branch must be on origin before anything is switched or created:
# the run is cut from it and its merge request goes into it.
if ($target) {
    $rc = Test-OriginHead "refs/heads/$target"
    if ($rc -eq 1) { Die "target branch '$target' was not found on origin (it does not exist) — refusing to fall back to the default branch" }
    if ($rc -ne 0) { Die "target branch '$target' was not found on origin (origin did not answer after every try) — refusing to fall back to the default branch" }
    if (-not (Invoke-OriginFetch "+refs/heads/${target}:refs/remotes/origin/${target}" -Quiet)) { Die "fetch of target branch origin/$target failed — refusing to fall back to the default branch" }
}

$onOrigin = $false
$rc = Test-OriginHead $branch
if ($rc -eq 0) {
    if (-not (Invoke-OriginFetch "+refs/heads/${branch}:refs/remotes/origin/${branch}")) { Die "fetch of origin/$branch failed" }
    $onOrigin = $true
} elseif ($rc -eq 3) {
    [Console]::Error.WriteLine("run-branch: origin did not answer — going on as if $branch were not on origin")
}

$localExists = $false
git show-ref --verify --quiet "refs/heads/$branch" *> $null
if ($LASTEXITCODE -eq 0) { $localExists = $true }

if ($localExists) {
    if ($onOrigin) {
        git merge-base --is-ancestor "refs/heads/$branch" "refs/remotes/origin/$branch" *> $null
        $a = $LASTEXITCODE
        git merge-base --is-ancestor "refs/remotes/origin/$branch" "refs/heads/$branch" *> $null
        $b = $LASTEXITCODE
        if ($a -ne 0 -and $b -ne 0) { Die "local $branch and origin have diverged — resolve by hand" }
    }
    git switch -q $branch
    if ($LASTEXITCODE -ne 0) { Die "git switch failed" }
    # Continue from origin: fast-forward when origin is ahead (no-op otherwise).
    if ($onOrigin) {
        git merge -q --ff-only "origin/$branch" *> $null
        if ($LASTEXITCODE -ne 0) { Die "fast-forward from origin/$branch failed (diverged?)" }
    }
} elseif ($onOrigin) {
    # No --track: a single-branch clone (the runner's `git clone --branch main
    # --single-branch`) has no fetch refspec covering the run branch, and git
    # refuses to track a ref outside it. Nothing needs the upstream: open-mr
    # pushes with an explicit refspec.
    git switch -q -c $branch "refs/remotes/origin/$branch"
    if ($LASTEXITCODE -ne 0) { Die "git switch -c from origin/$branch failed" }
} elseif ($kind -eq 'code') {
    # A new code branch starts from origin's default branch, never from whatever
    # is checked out: after the intent step HEAD is the intent run branch, and
    # its planning drafts (.adlc/drafts/**, docs/adlc/**) rode into every code MR
    # (SF-SKILL-08; octopus-next !1308, !1312, !1315). Those records stay on the
    # intent MR. Files the mission wrote but has not committed are untracked and
    # move along with the switch.
    $start = ''
    $default = ''
    if ($target) {
        # Target-branch run: origin/<target> (fetched above) is the only start.
        $start = "refs/remotes/origin/$target"
    } else {
        $default = Get-OriginDefault
    }
    if ($default) {
        git check-ref-format "refs/heads/$default" 2>$null
        if ($LASTEXITCODE -eq 0) {
            if (Invoke-OriginFetch "+refs/heads/${default}:refs/remotes/origin/${default}" -Quiet) { $start = "refs/remotes/origin/$default" }
        }
    }
    if (-not $start) {
        # origin did not answer: the default branch this clone already knows
        # (the same order open-mr uses for its base).
        foreach ($b in @((git symbolic-ref -q --short refs/remotes/origin/HEAD 2>$null), 'origin/main', 'origin/master')) {
            $b = if ($b) { $b.Trim() } else { '' }
            if ($b) {
                git rev-parse -q --verify "$b^{commit}" *> $null
                if ($LASTEXITCODE -eq 0) { $start = $b; break }
            }
        }
    }
    if ($start) {
        git switch -q -c $branch $start
        if ($LASTEXITCODE -ne 0) { Die "git switch -c from $start failed" }
    } else {
        [Console]::Error.WriteLine("run-branch: no origin default branch found — $branch starts from HEAD")
        git switch -q -c $branch
        if ($LASTEXITCODE -ne 0) { Die "git switch -c failed" }
    }
} elseif ($target) {
    # Target-branch run: a new intent branch starts from origin/<target> too
    # (in the runner pod that is what HEAD already is).
    git switch -q -c $branch "refs/remotes/origin/$target"
    if ($LASTEXITCODE -ne 0) { Die "git switch -c from origin/$target failed" }
} else {
    git switch -q -c $branch
    if ($LASTEXITCODE -ne 0) { Die "git switch -c failed" }
}

# An existing intent branch (e.g. created at capture by /adlc open) may be
# behind the default branch: catch it up with one merge commit — never a
# rebase, never --force (merge-commit rule). Code branches are left alone.
if (($localExists -or $onOrigin) -and $kind -eq 'intent') {
    if ($target) {
        # Target-branch run: catch up with origin/<target> (fetched above),
        # never with the default branch — that would pull it into the test
        # branch's run.
        $default = $target
    } else {
        $default = Get-OriginDefault
        if (-not $default) { $default = 'main' }
        git check-ref-format "refs/heads/$default" 2>$null
        if ($LASTEXITCODE -ne 0) { Die "invalid default branch name: $default" }
        if (-not (Invoke-OriginFetch "+refs/heads/${default}:refs/remotes/origin/${default}")) { Die "fetch of origin/$default failed" }
    }
    git merge-base --is-ancestor "refs/remotes/origin/$default" HEAD *> $null
    if ($LASTEXITCODE -ne 0) {
        git merge -q --no-edit "refs/remotes/origin/$default" *> $null
        if ($LASTEXITCODE -ne 0) {
            git merge --abort *> $null
            Die "$branch is behind origin/$default and merging it conflicts — resolve $branch by hand"
        }
    }
}
Write-Output $branch
