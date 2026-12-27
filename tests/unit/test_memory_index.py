from datetime import date, timedelta
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/bash/memory-index.sh"
PS_SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/powershell/memory-index.ps1"


def test_memory_index_idempotent_and_preserves_headers(tmp_path):
    mem = tmp_path / "docs/adlc/memory"
    (mem / "adr/knowledge-plane").mkdir(parents=True)
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Test"\n---\nold\n')
    (mem / "MEMORY.md").write_text("# Memory\n\n- Keep this essential bullet\n\n## Index\nold\n")
    (mem / "adr/knowledge-plane/ADR-active.md").write_text(
        '---\ntype: ADR\ntitle: "Active ADR"\nstatus: stable\nx-adlc-sub-system: knowledge-plane\n'
        'x-adlc-use-when: "Use when testing active index"\n---\nBody\n'
    )
    (mem / "adr/knowledge-plane/ADR-old.md").write_text(
        '---\ntype: ADR\ntitle: "Old ADR"\nstatus: deprecated\nsuperseded_by: "/adr/knowledge-plane/ADR-active.md"\n'
        'x-adlc-sub-system: knowledge-plane\n---\nBody\n'
    )
    r1 = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--family", "adr"], capture_output=True, text=True)
    assert r1.returncode == 0, r1.stderr
    assert 'okf_version: "0.3"' in (mem / "index.md").read_text()
    assert "- Keep this essential bullet" in (mem / "MEMORY.md").read_text()
    sub_idx = (mem / "adr/knowledge-plane/index.md").read_text()
    assert not sub_idx.startswith("---")
    assert "ADR-active" in sub_idx and "ADR-old" not in sub_idx
    fam_idx = (mem / "adr/adr.md").read_text()
    assert "## Archived / Deprecated" in fam_idx
    r2 = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--family", "adr", "--check"], capture_output=True, text=True)
    assert r2.returncode == 0


def test_memory_index_check_mode_does_not_write_and_exits_one(tmp_path):
    mem = tmp_path / "docs/adlc/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Check Test"\n---\nstale\n')
    (mem / "adr/core/ADR-001.md").write_text(
        '---\ntype: ADR\ntitle: "First"\nstatus: stable\nx-adlc-sub-system: core\n'
        'description: "Fallback description when use-when is absent"\n---\nBody\n'
    )

    r_check = subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem), "--family", "adr", "--check"],
        capture_output=True,
        text=True,
    )
    assert r_check.returncode == 1
    assert (mem / "index.md").read_text().endswith("stale\n")
    assert not (mem / "adr/core/index.md").exists()
    assert not (mem / "adr/adr.md").exists()
    assert not (mem / "MEMORY.md").exists()

    # Now compile and verify byte-idempotency across two runs
    r_write1 = subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem), "--family", "adr"],
        capture_output=True,
        text=True,
    )
    assert r_write1.returncode == 0, r_write1.stderr
    snap1 = {
        p.relative_to(mem): p.read_bytes()
        for p in sorted(mem.rglob("*.md"))
    }
    assert "Fallback description when use-when is absent" in (mem / "adr/core/index.md").read_text()

    r_write2 = subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem), "--family", "adr"],
        capture_output=True,
        text=True,
    )
    assert r_write2.returncode == 0, r_write2.stderr
    snap2 = {
        p.relative_to(mem): p.read_bytes()
        for p in sorted(mem.rglob("*.md"))
    }
    assert snap1 == snap2


def test_memory_index_subsystems_order_and_multiple_families(tmp_path):
    mem = tmp_path / "docs/adlc/memory"
    (mem / "adr/zeta").mkdir(parents=True)
    (mem / "adr/alpha").mkdir(parents=True)
    (mem / "pdr/alpha").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - zeta\n  - alpha\n")
    (mem / "MEMORY.md").write_text("# Memory\n\nCustom note without index heading.\n")
    (mem / "adr/zeta/ADR-z.md").write_text(
        '---\ntype: ADR\ntitle: "Zeta Decision"\nstatus: accepted\n'
        'generated: { by: "adlc/memory-tools", at: "2026-12-01T00:00:00Z" }\n'
        'verified:\n  - { by: "human:lior", at: "2026-12-02T00:00:00Z" }\n'
        'x-adlc-sub-system: zeta\nx-adlc-use-when: "Use for zeta"\n---\n'
    )
    (mem / "adr/alpha/ADR-a.md").write_text(
        '---\ntype: ADR\ntitle: "Alpha Decision"\nstatus: accepted\n'
        'x-adlc-sub-system: alpha\nx-adlc-use-when: "Use for alpha"\n---\n'
    )
    (mem / "pdr/alpha/PDR-1.md").write_text(
        '---\ntype: PDR\ntitle: "Product Scope"\nstatus: stable\n'
        'x-adlc-sub-system: alpha\nx-adlc-use-when: "Use for product scope"\n---\n'
    )

    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--family", "all"], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr

    # Root index created with okf_version: "0.3"
    root_idx = (mem / "index.md").read_text()
    assert 'okf_version: "0.3"' in root_idx
    assert "adr/adr.md" in root_idx
    assert "pdr/pdr.md" in root_idx

    # MEMORY.md preserved existing content and appended ## Index
    memory_md = (mem / "MEMORY.md").read_text()
    assert "Custom note without index heading." in memory_md
    assert "## Index" in memory_md

    # subsystems.yml order (zeta before alpha) respected in adr.md topic map
    adr_md = (mem / "adr/adr.md").read_text()
    assert adr_md.index("zeta") < adr_md.index("alpha")
    assert "human-reviewed" in adr_md
    assert not adr_md.startswith("---")

    # pdr nested index has no frontmatter
    pdr_sub = (mem / "pdr/alpha/index.md").read_text()
    assert not pdr_sub.startswith("---")
    assert "PDR-1" in pdr_sub


def test_memory_index_directives_cdr_stale_badge_and_no_age_column(tmp_path):
    directives = tmp_path / "team-ai-directives"
    (directives / "context_modules/personas").mkdir(parents=True)
    (directives / "context_modules/rules/security").mkdir(parents=True)
    (directives / "context_modules/index.md").write_text('---\nokf_version: "0.3"\ntitle: "Context Modules"\n---\nold\n')

    # Stale module (verified in 2025-01-01, stale_after: 90d -> stale on 2026-12-20)
    (directives / "context_modules/personas/devops.md").write_text(
        '---\ntype: Persona\ntitle: "DevOps Engineer"\ncdr_ref: CDR-2026-005\n'
        'description: "CI/CD specialist"\nuse_when: "Use when doing CI/CD"\n'
        'generated: { by: "agent:legacy", at: "2025-01-01T00:00:00Z" }\n'
        'verified:\n  - { by: "process:team-repair", at: "2025-01-01T00:00:00Z" }\n'
        'status: stable\nstale_after: 90d\n---\nBody\n'
    )
    # Fresh module (verified 10 days ago, stale_after: 180d -> fresh)
    recent_date = (date.today() - timedelta(days=10)).isoformat()
    (directives / "context_modules/rules/security/sql.md").write_text(
        '---\ntype: Rule\ntitle: "Prevent SQL Injection"\ncdr_ref: CDR-2026-021\n'
        'description: "Parameterised queries"\nuse_when: "Use when writing SQL"\n'
        f'generated: {{ by: "agent:legacy", at: "{recent_date}T00:00:00Z" }}\n'
        f'verified:\n  - {{ by: "human:lior", at: "{recent_date}T00:00:00Z" }}\n'
        'status: stable\nstale_after: 180d\n---\nBody\n'
    )

    r1 = subprocess.run(
        ["bash", str(SCRIPT), "--directives", str(directives), "--family", "org"],
        capture_output=True,
        text=True,
    )
    assert r1.returncode == 0, r1.stderr

    cdr_md = (directives / "CDR.md").read_text()
    # Static Age column must be dropped
    header_line = next(line for line in cdr_md.splitlines() if line.startswith("| ID |"))
    assert "| Age |" not in header_line
    # Derived stale badge computed for stale entry, not for fresh entry
    devops_line = next(line for line in cdr_md.splitlines() if "CDR-2026-005" in line)
    sql_line = next(line for line in cdr_md.splitlines() if "CDR-2026-021" in line)
    assert "stale" in devops_line.lower()
    assert "stale" not in sql_line.lower()
    assert "human-reviewed" in sql_line

    # Top-level context_modules/index.md preserves frontmatter; nested ones have NO frontmatter
    cm_root = (directives / "context_modules/index.md").read_text()
    assert 'okf_version: "0.3"' in cm_root
    personas_idx = (directives / "context_modules/personas/index.md").read_text()
    assert not personas_idx.startswith("---")
    assert "devops.md" in personas_idx
    sec_idx = (directives / "context_modules/rules/security/index.md").read_text()
    assert not sec_idx.startswith("---")
    assert "sql.md" in sec_idx

    # --check passes immediately after compile
    r2 = subprocess.run(
        ["bash", str(SCRIPT), "--directives", str(directives), "--family", "org", "--check"],
        capture_output=True,
        text=True,
    )
    assert r2.returncode == 0, r2.stderr


def test_memory_index_auto_resolves_root_from_cwd(tmp_path):
    (tmp_path / ".git").mkdir()
    mem = tmp_path / "docs/adlc/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "adr/core/ADR-auto.md").write_text(
        '---\ntype: ADR\ntitle: "Auto Resolved"\nstatus: stable\nx-adlc-sub-system: core\n---\n'
    )
    sub = tmp_path / "src/pkg"
    sub.mkdir(parents=True)

    r = subprocess.run(
        ["bash", str(SCRIPT), "--family", "adr"],
        cwd=str(sub),
        capture_output=True,
        text=True,
    )
    assert r.returncode == 0, r.stderr
    assert (mem / "adr/adr.md").is_file()
    assert "ADR-auto" in (mem / "adr/adr.md").read_text()


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_memory_index_powershell_parity(tmp_path):
    mem_sh = tmp_path / "sh/docs/adlc/memory"
    mem_ps = tmp_path / "ps/docs/adlc/memory"
    for mem in (mem_sh, mem_ps):
        (mem / "adr/knowledge-plane").mkdir(parents=True)
        (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Parity"\n---\nold\n')
        (mem / "MEMORY.md").write_text("# Memory\n\n- Keep me\n\n## Index\nold\n")
        (mem / "adr/knowledge-plane/ADR-1.md").write_text(
            '---\ntype: ADR\ntitle: "Parity ADR"\nstatus: stable\n'
            'x-adlc-sub-system: knowledge-plane\nx-adlc-use-when: "Use for parity"\n---\n'
        )

    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem_sh), "--family", "adr"],
        capture_output=True,
        text=True,
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(PS_SCRIPT), "--root", str(mem_ps), "--family", "adr"],
        capture_output=True,
        text=True,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr

    snap_sh = {p.relative_to(mem_sh): p.read_bytes() for p in sorted(mem_sh.rglob("*.md"))}
    snap_ps = {p.relative_to(mem_ps): p.read_bytes() for p in sorted(mem_ps.rglob("*.md"))}
    assert snap_sh == snap_ps

    r_ps_check = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(PS_SCRIPT), "--root", str(mem_ps), "--family", "adr", "--check"],
        capture_output=True,
        text=True,
    )
    assert r_ps_check.returncode == 0, r_ps_check.stderr
