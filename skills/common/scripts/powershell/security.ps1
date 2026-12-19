# security.ps1 — Shared security validation library for skill scripts (PowerShell)
# Implements path traversal prevention, command injection guards, and URL validation.

function Test-SafeFilename {
    <#
    .SYNOPSIS
        Validates that a string is a safe plain filename.
    .DESCRIPTION
        Rejects path separators, parent directory references, absolute paths,
        Windows drive letters, null bytes, and shell metacharacters.
    .PARAMETER Name
        The filename to validate.
    .OUTPUTS
        Boolean — $true if safe, $false otherwise.
    #>
    param([string]$Name)

    # Must be non-empty
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }

    # Cannot be . or ..
    if ($Name -eq '.' -or $Name -eq '..') { return $false }

    # Cannot contain path separators
    if ($Name -match '[/\\]') { return $false }

    # Cannot contain Windows drive letters (C:, D:, etc.)
    if ($Name -match '^[A-Za-z]:') { return $false }

    # Cannot contain shell metacharacters
    if ($Name -match '[`$;|&<>()]') { return $false }

    # Cannot contain .. traversal anywhere
    if ($Name -match '\.\.') { return $false }

    # Cannot be absolute path
    if ($Name -match '^/') { return $false }

    # Must match safe character set: alphanumeric, dot, underscore, hyphen
    if ($Name -notmatch '^[A-Za-z0-9._-]+$') { return $false }

    return $true
}

function Resolve-SafePath {
    <#
    .SYNOPSIS
        Resolves a relative path against a repo root and validates containment.
    .DESCRIPTION
        Verifies that resolving RELATIVE_PATH against REPO_ROOT does not escape
        REPO_ROOT boundary. Returns the resolved absolute path or $null.
        Uses [System.IO.Path]::GetFullPath() so paths do not need to exist yet,
        matching bash realpath -m behavior.
    .PARAMETER RepoRoot
        The repository root directory.
    .PARAMETER RelativePath
        The relative path to resolve.
    .OUTPUTS
        String — the resolved absolute path if safe, $null otherwise.
    #>
    param(
        [string]$RepoRoot,
        [string]$RelativePath
    )

    # Reject absolute target paths
    if ($RelativePath -match '^/') { return $null }
    if ($RelativePath -match '^[A-Za-z]:') { return $null }

    # Reject traversal sequences
    if ($RelativePath -match '\.\.') { return $null }

    # Resolve paths (using GetFullPath to allow non-existent paths, matching bash realpath -m)
    try {
        $absRepo = [System.IO.Path]::GetFullPath($RepoRoot)
        $combined = [System.IO.Path]::Combine($absRepo, $RelativePath)
        $absTarget = [System.IO.Path]::GetFullPath($combined)
    } catch {
        return $null
    }

    # Verify target starts with repo root (case-insensitive on Windows)
    if (-not $absTarget.StartsWith($absRepo, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }

    return $absTarget
}

function Test-SafeUrl {
    <#
    .SYNOPSIS
        Validates that a URL is safe for use in skill scripts.
    .DESCRIPTION
        Ensures URL uses HTTPS scheme and has an allowed host.
        Rejects HTTP, IP addresses, localhost, and file:// schemes.
        Supports ADLC_ALLOWED_HOSTS environment variable for custom hosts.
    .PARAMETER Url
        The URL to validate.
    .OUTPUTS
        Boolean — $true if safe, $false otherwise.
    #>
    param([string]$Url)

    # Must start with https://
    if ($Url -notmatch '^https://') { return $false }

    # Extract hostname
    $hostName = $Url -replace '^https://([^/:]+).*', '$1'

    # Reject IP addresses
    if ($hostName -match '^\d+\.\d+\.\d+\.\d+$') { return $false }

    # Reject localhost variants
    if ($hostName -eq 'localhost' -or $hostName -eq '127.0.0.1') { return $false }

    # Check environment variable allowlist first
    if ($env:ADLC_ALLOWED_HOSTS) {
        $customHosts = $env:ADLC_ALLOWED_HOSTS -split ','
        foreach ($pattern in $customHosts) {
            $pattern = $pattern.Trim()
            if ([string]::IsNullOrWhiteSpace($pattern)) { continue }
            $regex = $pattern -replace '\*', '.*'
            if ($hostName -match "^$regex`$") {
                return $true
            }
        }
    }

    # Must match allowed hosts
    $allowedHosts = @(
        'github.com',
        'gitlab.com',
        '*.github.com',
        '*.gitlab.com',
        '*.atlassian.net',
        'linear.app'
    )

    foreach ($pattern in $allowedHosts) {
        $regex = $pattern -replace '\*', '.*'
        if ($hostName -match "^$regex`$") {
            return $true
        }
    }

    return $false
}

# Export functions only if running inside a module context
if ($MyInvocation.MyCommand.CommandType -eq [System.Management.Automation.CommandTypes]::Module) {
    Export-ModuleMember -Function Test-SafeFilename, Resolve-SafePath, Test-SafeUrl
}
