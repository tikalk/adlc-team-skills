#!/usr/bin/env python3
"""Unit tests for security hardening in adlc-team-skills scripts.

These tests verify that the shared security validation library correctly
rejects path traversal, command injection, and other malicious inputs.
"""

import subprocess
import sys
import os

# The shared security library is at:
SECURITY_SH = os.path.join(
    os.path.dirname(__file__),
    "../../skills/common/scripts/bash/security.sh"
)


def run_bash_function(func_name, arg):
    """Run a bash function from security.sh with the given argument."""
    # Use if/then/fi to preserve the function's exit code
    script = (
        f'source "{SECURITY_SH}"\n'
        f'if {func_name} "{arg}"; then\n'
        '  echo "OK"\n'
        'else\n'
        '  echo "FAIL"\n'
        '  exit 1\n'
        'fi'
    )
    cmd = ["bash", "-c", script]
    result = subprocess.run(cmd, capture_output=True, text=True)
    return result.stdout.strip(), result.returncode


class TestIsSafeFilename:
    """Tests for the is_safe_filename bash function."""

    def test_path_traversal_rejected(self):
        """AC1: Path traversal sequences must be rejected."""
        stdout, code = run_bash_function("is_safe_filename", "../../../etc/passwd")
        assert stdout == "FAIL", f"Expected FAIL for path traversal, got: {stdout}"
        assert code != 0

    def test_shell_metacharacters_rejected(self):
        """AC1: Shell metacharacters must be rejected."""
        stdout, code = run_bash_function("is_safe_filename", "foo;rm -rf /")
        assert stdout == "FAIL", f"Expected FAIL for shell metacharacters, got: {stdout}"
        assert code != 0

    def test_absolute_path_rejected(self):
        """AC1: Absolute paths must be rejected."""
        stdout, code = run_bash_function("is_safe_filename", "/etc/passwd")
        assert stdout == "FAIL", f"Expected FAIL for absolute path, got: {stdout}"
        assert code != 0

    def test_windows_drive_rejected(self):
        """AC1: Windows drive letters must be rejected."""
        stdout, code = run_bash_function("is_safe_filename", "C:\\windows")
        assert stdout == "FAIL", f"Expected FAIL for Windows drive, got: {stdout}"
        assert code != 0

    def test_null_byte_rejected(self):
        """AC1: Null bytes must be rejected.
        
        Note: Bash variables cannot contain null bytes, so this attack
        vector is not exploitable in bash. We test the regex with a
        literal backslash-x-0-0 string instead.
        """
        stdout, code = run_bash_function("is_safe_filename", "foo\\x00bar")
        assert stdout == "FAIL", f"Expected FAIL for null byte literal, got: {stdout}"
        assert code != 0

    def test_double_dot_rejected(self):
        """AC1: Double dot alone must be rejected."""
        stdout, code = run_bash_function("is_safe_filename", "..")
        assert stdout == "FAIL", f"Expected FAIL for double dot, got: {stdout}"
        assert code != 0

    def test_valid_filename_accepted(self):
        """AC1: Valid skill names must be accepted."""
        stdout, code = run_bash_function("is_safe_filename", "github-actions")
        assert stdout == "OK", f"Expected OK for valid filename, got: {stdout}"
        assert code == 0

    def test_valid_filename_with_underscores(self):
        """AC1: Valid names with underscores must be accepted."""
        stdout, code = run_bash_function("is_safe_filename", "my_skill_v2")
        assert stdout == "OK", f"Expected OK for valid filename, got: {stdout}"
        assert code == 0

    def test_valid_dotfile_accepted(self):
        """AC1: Dot-leading filenames must be accepted."""
        stdout, code = run_bash_function("is_safe_filename", ".hidden")
        assert stdout == "OK", f"Expected OK for dotfile, got: {stdout}"
        assert code == 0


class TestResolveSafePath:
    """Tests for the resolve_safe_path bash function."""

    def test_path_inside_repo_accepted(self, tmp_path):
        """AC2: Paths inside REPO_ROOT must be accepted."""
        repo = str(tmp_path)
        sub = tmp_path / "skills" / "github-actions"
        sub.mkdir(parents=True)
        target = "skills/github-actions/SKILL.md"
        
        script = (
            f'source "{SECURITY_SH}"\n'
            f'if result=$(resolve_safe_path "{repo}" "{target}"); then\n'
            '  echo "OK"\n'
            'else\n'
            '  echo "FAIL"\n'
            '  exit 1\n'
            'fi'
        )
        result = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
        assert result.stdout.strip() == "OK"
        assert result.returncode == 0

    def test_path_escaping_repo_rejected(self, tmp_path):
        """AC2: Paths escaping REPO_ROOT must be rejected."""
        repo = str(tmp_path)
        target = "../../outside/pwned.md"
        script = (
            f'source "{SECURITY_SH}"\n'
            f'if result=$(resolve_safe_path "{repo}" "{target}"); then\n'
            '  echo "OK"\n'
            'else\n'
            '  echo "FAIL"\n'
            '  exit 1\n'
            'fi'
        )
        result = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
        assert result.stdout.strip() == "FAIL"
        assert result.returncode != 0

    def test_absolute_target_rejected(self, tmp_path):
        """AC2: Absolute target paths must be rejected."""
        repo = str(tmp_path)
        target = "/etc/passwd"
        script = (
            f'source "{SECURITY_SH}"\n'
            f'if result=$(resolve_safe_path "{repo}" "{target}"); then\n'
            '  echo "OK"\n'
            'else\n'
            '  echo "FAIL"\n'
            '  exit 1\n'
            'fi'
        )
        result = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
        assert result.stdout.strip() == "FAIL"
        assert result.returncode != 0


class TestIsSafeUrl:
    """Tests for the is_safe_url bash function."""

    def test_https_github_accepted(self):
        """AC4: HTTPS GitHub URLs must be accepted."""
        stdout, code = run_bash_function("is_safe_url", "https://github.com/org/repo")
        assert stdout == "OK", f"Expected OK for GitHub URL, got: {stdout}"
        assert code == 0

    def test_http_rejected(self):
        """AC4: HTTP URLs must be rejected."""
        stdout, code = run_bash_function("is_safe_url", "http://github.com/org/repo")
        assert stdout == "FAIL", f"Expected FAIL for HTTP URL, got: {stdout}"
        assert code != 0

    def test_ip_address_rejected(self):
        """AC4: IP addresses must be rejected."""
        stdout, code = run_bash_function("is_safe_url", "https://1.2.3.4/malicious")
        assert stdout == "FAIL", f"Expected FAIL for IP URL, got: {stdout}"
        assert code != 0

    def test_localhost_rejected(self):
        """AC4: Localhost must be rejected."""
        stdout, code = run_bash_function("is_safe_url", "https://localhost/malicious")
        assert stdout == "FAIL", f"Expected FAIL for localhost, got: {stdout}"
        assert code != 0

    def test_https_gitlab_accepted(self):
        """AC4: HTTPS GitLab URLs must be accepted."""
        stdout, code = run_bash_function("is_safe_url", "https://gitlab.com/org/repo")
        assert stdout == "OK", f"Expected OK for GitLab URL, got: {stdout}"
        assert code == 0

    def test_self_hosted_gitlab_rejected_by_default(self):
        """AC4: Self-hosted GitLab without env var must be rejected by default."""
        stdout, code = run_bash_function("is_safe_url", "https://gitlab.tikalk.dev/org/repo")
        assert stdout == "FAIL", f"Expected FAIL for self-hosted GitLab without env var, got: {stdout}"
        assert code != 0

    def test_self_hosted_gitlab_accepted_via_env(self):
        """AC4: Self-hosted GitLab via ADLC_ALLOWED_HOSTS must be accepted."""
        script = (
            f'export ADLC_ALLOWED_HOSTS="gitlab.tikalk.dev,*.tikalk.dev"\n'
            f'source "{SECURITY_SH}"\n'
            f'if is_safe_url "https://gitlab.tikalk.dev/org/repo"; then\n'
            '  echo "OK"\n'
            'else\n'
            '  echo "FAIL"\n'
            '  exit 1\n'
            'fi'
        )
        result = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
        assert result.stdout.strip() == "OK"
        assert result.returncode == 0

    def test_wildcard_allowed_hosts_accepted(self):
        """AC4: Wildcard patterns in ADLC_ALLOWED_HOSTS must match."""
        script = (
            f'export ADLC_ALLOWED_HOSTS="*.tikalk.dev"\n'
            f'source "{SECURITY_SH}"\n'
            f'if is_safe_url "https://engineering.tikalk.dev/repo"; then\n'
            '  echo "OK"\n'
            'else\n'
            '  echo "FAIL"\n'
            '  exit 1\n'
            'fi'
        )
        result = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
        assert result.stdout.strip() == "OK"
        assert result.returncode == 0


if __name__ == "__main__":
    sys.exit(0 if __import__("pytest").main([__file__, "-v"]) == 0 else 1)
