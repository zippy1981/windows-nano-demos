"""Tests for the failed-build visibility pieces: ci_triage's docker and attempt handling, and Write-BuildFailure.ps1.

The recorded log in fixtures/ci_logs is the tail of the real failure in pandoc run 48336139195, job 148730954781:
Expand-Archive killed pwsh with exit 255 and docker printed one giant "The command ... returned" line.
"""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import ci_triage
import pytest

FIXTURES = Path(__file__).parent / "fixtures" / "ci_logs"
SCRIPT = Path(ci_triage.__file__).with_name("Write-BuildFailure.ps1")
HINTS = json.loads(Path(ci_triage.HINTS_FILE).read_text(encoding="utf-8"))
PWSH = shutil.which("pwsh")
needs_pwsh = pytest.mark.skipif(PWSH is None, reason="pwsh is not installed")


def fixture_log() -> str:
    return (FIXTURES / "docker_build_255.log").read_text(encoding="utf-8")


def hex_of(code: int) -> str:
    unsigned = code + 2**32 if code < 0 else code
    return f"0x{unsigned:X}" if unsigned < 256 else f"0x{unsigned:08X}"


# --- exit code decoding ---


@pytest.mark.parametrize(
    ("code", "expected"),
    [
        (255, "0xFF"),
        (3221225781, "0xC0000135"),
        (-1073741515, "0xC0000135"),
        (-1073741511, "0xC0000139"),
        (-1073741502, "0xC0000142"),
        (-1073740791, "0xC0000409"),
        (-1073741819, "0xC0000005"),
    ],
)
def test_known_exit_codes_decode_in_decimal_and_negative_form(code: int, expected: str) -> None:
    assert expected in (ci_triage.describe_exit_code(code) or "")


@pytest.mark.parametrize("code", [0, 1, 2, 4294967295])
def test_unknown_exit_codes_do_not_decode(code: int) -> None:
    assert ci_triage.describe_exit_code(code) is None


def test_every_hint_is_well_formed_and_unique() -> None:
    codes = [int(entry["code"], 16) for entry in HINTS]
    assert len(codes) == len(set(codes))
    assert all(entry["hint"] and "name" in entry for entry in HINTS)


# --- docker lines in a triaged log ---


def test_docker_failure_shows_the_step_the_decoded_code_and_a_short_command_line() -> None:
    lines = ci_triage.error_lines(fixture_log())
    assert lines[0].startswith("Step 8/18 : RUN $zip = 'C:\\pandoc.zip';")
    returned = next(line for line in lines if line.startswith("The command"))
    assert returned.endswith("returned a non-zero code: 255")
    assert len(returned) < 320
    assert any(line.startswith("-> exit 255 = 0xFF:") and "Expand-Archive" in line for line in lines)


def test_the_literal_caret_bracket_colour_codes_are_stripped() -> None:
    assert not any("^[[" in line for line in ci_triage.error_lines(fixture_log()))


def test_cleanup_after_the_failed_step_is_dropped() -> None:
    log = fixture_log() + "\nPost job cleanup.\nsomething afterwards\n"
    assert "something afterwards" not in "\n".join(ci_triage.error_lines(log))


def test_the_workflows_own_annotation_is_an_error_line() -> None:
    log = "::error title=docker build failed (ltsc2019)::Step 8/18 : RUN x failed with exit code 255 (0xFF).\nok\n"
    assert any("docker build failed (ltsc2019)" in line for line in ci_triage.error_lines(log, tail=0))


def test_shorten_keeps_both_ends_of_a_giant_line() -> None:
    line = "a" * 200 + "m" * 5000 + "z" * 100
    short = ci_triage.shorten(line)
    assert short.startswith("a" * 200) and short.endswith("z" * 100) and len(short) < 320
    assert ci_triage.shorten("short") == "short"


# --- attempts ---


def job(job_id: int, name: str, conclusion: str | None) -> dict:
    return {"id": job_id, "name": name, "conclusion": conclusion, "steps": []}


def fake_gh(run: dict, attempts: dict[int, list[dict]]):
    base = {"name": "Pandoc container", "headBranch": "b", "headSha": "abcdef0123", "url": "u", "conclusion": None}

    def run_gh(args: list[str]) -> str:
        if args[:2] == ["run", "view"] and "--json" in args:
            return json.dumps(base | run)
        if args[0] == "api":
            attempt = int(args[1].split("/attempts/")[1].split("/")[0])
            return json.dumps({"jobs": attempts[attempt]})
        return fixture_log()

    return run_gh


def test_an_in_progress_attempt_points_at_the_failed_earlier_one() -> None:
    gh = fake_gh(
        {"attempt": 3, "status": "in_progress", "jobs": [job(9, "build (2019)", None)]},
        {2: [job(5, "build (2019)", "failure"), job(6, "build (2025)", "success")], 1: [job(1, "x", "failure")]},
    )
    text = ci_triage.report(7, gh)
    assert "Attempt 3 in progress with no failed jobs; attempt 2 failed: build (2019)" in text
    assert "### build (2019): failure" in text and "-> exit 255 = 0xFF" in text
    assert "x: failure" not in text


def test_a_failed_attempt_one_is_found_by_walking_back() -> None:
    gh = fake_gh(
        {"attempt": 3, "status": "completed", "conclusion": "success", "jobs": [job(9, "b", "success")]},
        {2: [job(5, "b", "success")], 1: [job(1, "b", "failure")]},
    )
    assert "attempt 1 failed: b" in ci_triage.report(7, gh)


def test_nothing_failed_in_any_attempt() -> None:
    gh = fake_gh({"attempt": 2, "status": "in_progress", "jobs": []}, {1: [job(1, "b", "success")]})
    assert "No failed jobs yet (attempt 2 in progress)." in ci_triage.report(7, gh)
    gh = fake_gh({"attempt": 1, "status": "completed", "conclusion": "success", "jobs": []}, {})
    assert "No failed jobs." in ci_triage.report(7, gh)


@pytest.mark.parametrize(
    ("attempt", "status", "labelled"), [(1, "in_progress", True), (2, "completed", True), (1, "completed", False)]
)
def test_failures_in_the_latest_attempt_are_labelled_when_it_matters(attempt: int, status: str, labelled: bool) -> None:
    gh = fake_gh({"attempt": attempt, "status": status, "jobs": [job(9, "b", "failure")]}, {})
    assert (f"Attempt {attempt}" in ci_triage.report(7, gh)) is labelled


def test_the_attempt_jobs_api_path_is_for_the_current_repository() -> None:
    seen: list[list[str]] = []

    def run_gh(args: list[str]) -> str:
        seen.append(args)
        return '{"jobs": []}'

    ci_triage.attempt_jobs(5, 2, run_gh)
    assert seen == [["api", "repos/{owner}/{repo}/actions/runs/5/attempts/2/jobs?per_page=100"]]


# --- the workflow's annotation helper, run for real under pwsh ---


def annotate(tmp_path: Path, log: str, *args: str) -> tuple[str, str]:
    log_file = tmp_path / "build.log"
    log_file.write_text(log, encoding="utf-8")
    summary = tmp_path / "summary.md"
    result = subprocess.run(
        [PWSH, "-NoProfile", "-File", str(SCRIPT), "-LogPath", str(log_file), "-SummaryPath", str(summary), *args],
        capture_output=True,
        text=True,
        check=True,
    )
    return result.stdout.strip(), summary.read_text(encoding="utf-8")


@needs_pwsh
def test_build_annotation_names_the_step_the_code_and_the_hint(tmp_path: Path) -> None:
    annotation, summary = annotate(tmp_path, fixture_log(), "-Kind", "build", "-ExitCode", "1", "-Label", "ltsc2022")
    assert annotation.startswith("::error title=docker build failed (ltsc2022)::Step 8/18 : RUN $zip")
    assert "failed with exit code 255 (0xFF). The shell (pwsh or cmd) died" in annotation
    assert "\n" not in annotation and len(annotation) < 700
    assert "### :x: docker build failed (ltsc2022)" in summary and "Last 20 lines of output:" in summary
    assert "Already exists" not in summary and "Running in" not in summary
    assert "Step 8/18" in summary and "returned a non-zero code: 255" in summary


@needs_pwsh
@pytest.mark.parametrize("entry", HINTS, ids=[entry["code"] for entry in HINTS])
def test_the_helper_and_triage_agree_on_every_hint(tmp_path: Path, entry: dict) -> None:
    unsigned = int(entry["code"], 16)
    code = unsigned
    log = f"Step 3/5 : RUN thing\nThe command 'x' returned a non-zero code: {code}\n"
    annotation, _ = annotate(tmp_path, log, "-Kind", "build")
    assert f"exit code {code} ({hex_of(code)})" in annotation
    assert entry["hint"] in annotation
    assert ci_triage.describe_exit_code(code).endswith(entry["hint"])  # type: ignore[union-attr]


@needs_pwsh
def test_the_exit_code_argument_is_used_when_the_log_has_none(tmp_path: Path) -> None:
    annotation, _ = annotate(tmp_path, "Step 1/2 : FROM x\nboom\n", "-Kind", "build", "-ExitCode", "-1073741515")
    assert "exit code -1073741515 (0xC0000135) STATUS_DLL_NOT_FOUND" in annotation


@needs_pwsh
def test_a_build_that_fails_before_any_step_says_so(tmp_path: Path) -> None:
    annotation, _ = annotate(tmp_path, "unable to find image\n", "-Kind", "build", "-ExitCode", "1")
    assert "the build failed before or outside any Dockerfile step" in annotation


@needs_pwsh
def test_smoke_annotation_carries_the_thrown_message(tmp_path: Path) -> None:
    annotation, summary = annotate(
        tmp_path,
        "starting\ncheck ok\n",
        *("-Kind", "smoke", "-Message", "tool exited with 3221225781", "-Label", "ltsc2019"),
    )
    assert annotation.startswith("::error title=smoke test failed (ltsc2019)::tool exited with 3221225781")
    assert "(0xC0000135) STATUS_DLL_NOT_FOUND" in annotation
    assert "check ok" in summary


@needs_pwsh
def test_smoke_annotation_falls_back_to_the_last_log_line(tmp_path: Path) -> None:
    annotation, _ = annotate(tmp_path, "one\nlast words 100%\n", "-Kind", "smoke")
    assert annotation == "::error title=smoke test failed::last words 100%25."
