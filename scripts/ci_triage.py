"""Print why CI failed, compactly: for each failed job, its failing step and the error lines from its log.

Fetching whole job logs costs far more tokens than reading them is worth. This prints only the step that failed and
the lines that look like errors, plus the last few lines before the job ended.

    uv run python scripts/ci_triage.py --pr 42          # the latest run of every failed check on a pull request
    uv run python scripts/ci_triage.py --run 4208021163 # one workflow run
    uv run python scripts/ci_triage.py --branch main    # the latest failed run on a branch

When the latest attempt of a run has no failed jobs (it is still running, or a re-run passed so far), the report
says so and triages the most recent earlier attempt that had failures, via /actions/runs/<id>/attempts/<n>/jobs.

It uses the authenticated `gh` CLI.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from collections.abc import Callable, Iterable
from pathlib import Path
from typing import Any

ERROR = re.compile(
    r"(##\[error\]|\berror\b|\bfailed\b|\bfailure\b|exception|traceback|assert|denied|not found|timed out|"
    r"exit code [1-9]|0xc0000\w+|returned [45]\d\d|non-zero code|\bFAILED\b|\bE\s{2,})",
    re.IGNORECASE,
)
NOISE = re.compile(
    r"(Node\.js 20 is deprecated|##\[group\]|##\[endgroup\]|^\s*$|% Total|Dload|git config --local|"
    r"includeif|git-credentials|Removing credentials|Post job cleanup|Cleaning up orphan|safe\.directory|"
    r"^git version|Temporarily overriding HOME|Removing SSH command|Removing HTTP extra header|"
    r"\[command\].*git(\.exe)?\"? (config|submodule|version)|"
    # pytest: passing tests and progress lines
    r"\bPASSED\b|^[.sxF]+\s+\[\s*\d+%\])",
    re.IGNORECASE,
)
# Colour codes from pwsh and pytest, which would otherwise show up as ^[[31;1m noise
# (some log exports show the escape character as a literal "^[")
ANSI = re.compile(r"(?:\x1b|\^\[)\[[0-9;]*[A-Za-z]")
# Docker's classic builder: "Step 8/18 : RUN ..." and "The command '...' returned a non-zero code: 255"
DOCKER_STEP = re.compile(r"^Step \d+/\d+ : ")
DOCKER_CODE = re.compile(r"returned a non-zero code: (-?\d+)|\bexit code: (-?\d+)|\bexited with (-?\d+)")
# Exit codes with a known cause, shared with scripts/Write-BuildFailure.ps1 (the workflow's annotation)
HINTS_FILE = Path(__file__).with_name("exit-code-hints.json")
# `gh run view --log` lines are "<job>\t<step>\t<time> <text>"; job and step names can contain spaces
TIMESTAMP = re.compile(r"^[^\t]*\t[^\t]*\t\d{4}-\d\d-\d\dT[\d:.]+Z ?|^\d{4}-\d\d-\d\dT[\d:.]+Z ?")

Gh = Callable[[list[str]], str]


def gh(args: list[str]) -> str:
    return subprocess.run(["gh", *args], capture_output=True, text=True, check=True).stdout


def describe_exit_code(code: int) -> str | None:
    """A one-line decoding of an exit code or NTSTATUS, or None when it isn't a known one. -1073741515 is 0xC0000135."""
    unsigned = code + 2**32 if code < 0 else code
    for entry in json.loads(HINTS_FILE.read_text(encoding="utf-8")):
        if int(entry["code"], 16) == unsigned:
            hex_code = f"0x{unsigned:X}" if unsigned < 256 else f"0x{unsigned:08X}"
            name = f" {entry['name']}" if entry["name"] else ""
            return f"exit {code} = {hex_code}{name}: {entry['hint']}"
    return None


def shorten(line: str, head: int = 200, tail: int = 100) -> str:
    """Cut a giant line in the middle, because the end of a docker 'The command ... returned' line is what matters."""
    if len(line) <= head + tail + 5:
        return line
    return f"{line[:head]} ... {line[-tail:]}"


def failed_jobs(jobs: Iterable[dict[str, Any]]) -> list[dict[str, Any]]:
    """Jobs that failed or timed out, each with the name of its first failed step."""
    out = []
    for job in jobs:
        if job.get("conclusion") not in {"failure", "timed_out", "startup_failure"}:
            continue
        steps = job.get("steps") or []
        step = next((s["name"] for s in steps if s.get("conclusion") in {"failure", "timed_out"}), "(no failed step)")
        # gh run view --json calls it databaseId; the REST API calls it id
        job_id = job.get("databaseId", job.get("id"))
        out.append({"id": job_id, "name": job["name"], "conclusion": job["conclusion"], "step": step})
    return out


def error_lines(log: str, tail: int = 8, limit: int = 30) -> list[str]:
    """The error-looking lines of a job log, plus its last `tail` lines, without timestamps and noise.

    For a failed docker build it also keeps the last `Step N/M :` line, which names the Dockerfile instruction that
    failed, and decodes the exit code Docker reports."""
    lines = [TIMESTAMP.sub("", ANSI.sub("", line)).rstrip() for line in log.splitlines()]
    lines = [line for line in lines if line and not NOISE.search(line)]
    # Whatever follows the failing step's own "##[error]Process completed" is the next steps' cleanup
    ends = [i for i, line in enumerate(lines) if line.startswith("##[error]Process completed")]
    if ends:
        lines = lines[: ends[0] + 1]
    picked = [line for line in lines if ERROR.search(line)]
    step = [line for line in lines if DOCKER_STEP.match(line)][-1:] if any("non-zero code" in x for x in lines) else []
    seen: set[str] = set()
    result = []
    for line in [*step, *picked[-limit:], *lines[-tail:]]:
        if line not in seen:
            seen.add(line)
            result.append(shorten(line))
            code = DOCKER_CODE.search(line)
            decoded = describe_exit_code(int(next(g for g in code.groups() if g))) if code else None
            if decoded:
                result.append(f"-> {decoded}")
    return result


def runs_for_pr(pr: int, run_gh: Gh) -> list[int]:
    checks = json.loads(run_gh(["pr", "checks", str(pr), "--json", "state,link"]) or "[]")
    ids = {
        int(m.group(1))
        for c in checks
        if c.get("state") == "FAILURE"
        for m in [re.search(r"/runs/(\d+)", c["link"])]
        if m
    }
    return sorted(ids)


def job_section(jobs: list[dict[str, Any]], run_gh: Gh) -> list[str]:
    """The failed jobs' failing steps and error lines, as report lines."""
    lines = []
    for job in failed_jobs(jobs):
        lines.append(f"### {job['name']}: {job['conclusion']} at step '{job['step']}'")
        try:
            log = run_gh(["run", "view", "--job", str(job["id"]), "--log-failed"])
        except subprocess.CalledProcessError:
            log = ""
        lines += [f"    {line}" for line in error_lines(log)] or ["    (no log available yet)"]
    return lines


def attempt_jobs(run_id: int, attempt: int, run_gh: Gh) -> list[dict[str, Any]]:
    path = f"repos/{{owner}}/{{repo}}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100"
    return json.loads(run_gh(["api", path])).get("jobs", [])


def report(run_id: int, run_gh: Gh) -> str:
    fields = "name,headBranch,headSha,conclusion,status,attempt,url,jobs"
    run = json.loads(run_gh(["run", "view", str(run_id), "--json", fields]))
    attempt = run.get("attempt") or 1
    state = "in progress" if run.get("status") in {"in_progress", "queued", "waiting", "pending"} else "finished"
    result = run.get("conclusion") or run.get("status") or "unknown"
    lines = [f"## {run['name']} [{run['headBranch']} {run['headSha'][:7]}] {result}  {run['url']}"]
    jobs = run.get("jobs", [])
    if failed_jobs(jobs):
        if attempt > 1 or state == "in progress":
            lines.append(f"Attempt {attempt} {state}, with failures:")
        return "\n".join(lines + job_section(jobs, run_gh))
    # The latest attempt has nothing failed (yet): a re-run is in progress, or it passed. Look at the earlier ones.
    for earlier in range(attempt - 1, 0, -1):
        earlier_jobs = attempt_jobs(run_id, earlier, run_gh)
        failures = failed_jobs(earlier_jobs)
        if failures:
            names = ", ".join(job["name"] for job in failures)
            lines.append(f"Attempt {attempt} {state} with no failed jobs; attempt {earlier} failed: {names}")
            return "\n".join(lines + job_section(earlier_jobs, run_gh))
    lines.append("No failed jobs." if state == "finished" else f"No failed jobs yet (attempt {attempt} in progress).")
    return "\n".join(lines)


def main(argv: list[str] | None = None, run_gh: Gh = gh) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("--pr", type=int)
    target.add_argument("--run", type=int)
    target.add_argument("--branch")
    args = parser.parse_args(argv)
    if args.run:
        runs = [args.run]
    elif args.pr:
        runs = runs_for_pr(args.pr, run_gh)
    else:
        listed = json.loads(
            run_gh(["run", "list", "--branch", args.branch, "--status", "failure", "-L", "1", "--json", "databaseId"])
        )
        runs = [r["databaseId"] for r in listed]
    if not runs:
        print("No failed runs.")
        return 0
    print("\n\n".join(report(run, run_gh) for run in runs))
    return 1


if __name__ == "__main__":
    sys.exit(main())
