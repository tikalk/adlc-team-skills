#!/usr/bin/env bash
# security.sh — Shared security validation library for skill scripts
# Implements path traversal prevention, command injection guards, and URL validation.

# is_safe_filename NAME — returns 0 if NAME is a safe plain filename, 1 otherwise
# Rejects path separators, .., absolute paths, Windows drive letters, null bytes,
# and shell metacharacters.
is_safe_filename() {
    local name="$1"

    # Must be non-empty
    [[ -z "$name" ]] && return 1

    # Cannot be . or ..
    [[ "$name" == "." || "$name" == ".." ]] && return 1

    # Cannot contain path separators (/ or \)
    [[ "$name" == *"/"* || "$name" == *"\\"* ]] && return 1

    # Cannot contain Windows drive letters (C:, D:, etc.)
    [[ "$name" =~ ^[A-Za-z]: ]] && return 1

    # Cannot contain shell metacharacters
    [[ "$name" =~ [\`\$\;\|\&\<\>\(\)] ]] && return 1

    # Cannot contain .. traversal anywhere
    [[ "$name" == *".."* ]] && return 1

    # Must not start with / (absolute path)
    [[ "$name" == /* ]] && return 1

    # Must match safe character set: alphanumeric, dot, underscore, hyphen
    [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || return 1

    return 0
}

# resolve_safe_path REPO_ROOT RELATIVE_PATH — prints absolute path if safe, exits 1 otherwise
# Verifies that resolving RELATIVE_PATH against REPO_ROOT does not escape REPO_ROOT.
resolve_safe_path() {
    local repo_root="$1"
    local rel_path="$2"

    # Reject absolute target paths
    [[ "$rel_path" == /* ]] && return 1
    [[ "$rel_path" =~ ^[A-Za-z]: ]] && return 1

    # Reject traversal sequences in the relative path
    [[ "$rel_path" == *".."* ]] && return 1

    # Resolve paths using realpath (more robust than cd/pwd)
    local abs_repo abs_target
    abs_repo=$(realpath -m "$repo_root" 2>/dev/null) || return 1
    abs_target=$(realpath -m "${repo_root}/${rel_path}" 2>/dev/null) || return 1

    # Verify target starts with repo root
    if [[ "$abs_target" != "$abs_repo"* ]]; then
        return 1
    fi

    printf '%s\n' "$abs_target"
    return 0
}

# is_safe_url URL — returns 0 if URL uses https and has an allowed host, 1 otherwise
# Allowed hosts: github.com, gitlab.com, *.github.com, *.gitlab.com, *.atlassian.net,
# linear.app, plus any host listed in the ADLC_ALLOWED_HOSTS environment variable
# (comma-separated). Self-hosted GitLab/GitHub instances should be added there.
is_safe_url() {
    local url="$1"

    # Must start with https://
    [[ "$url" =~ ^https:// ]] || return 1

    # Extract hostname
    local host
    host=$(echo "$url" | sed -E 's|^https://([^/:]+).*|\1|')

    # Reject IP addresses
    [[ "$host" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && return 1

    # Reject localhost
    [[ "$host" == "localhost" ]] && return 1

    # Check environment variable allowlist first
    if [[ -n "${ADLC_ALLOWED_HOSTS:-}" ]]; then
        local allowed
        IFS=',' read -ra allowed <<< "$ADLC_ALLOWED_HOSTS"
        for a in "${allowed[@]}"; do
            # Trim whitespace
            a="$(echo "$a" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
            [[ -z "$a" ]] && continue
            # Exact match
            if [[ "$host" == "$a" ]]; then
                return 0
            fi
            # Wildcard match (e.g., *.tikalk.dev)
            if [[ "$a" == \*.* ]]; then
                local suffix="${a:1}"
                if [[ "$host" == *"$suffix" ]]; then
                    return 0
                fi
            fi
        done
    fi

    # Must match default allowed hosts
    case "$host" in
        github.com|gitlab.com|*.github.com|*.gitlab.com|*.atlassian.net|linear.app)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}
