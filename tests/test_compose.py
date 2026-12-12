"""This repository's runner fleet configuration, wrappers and workflow (ADR 0015, ADR 0023).

The RunnerFleet module and its compose files live in kothar-hq/windows-runner-fleet, and this repository runs a pinned,
checksum-verified release of it (ci/runner-fleet/Install-RunnerFleet.ps1). Tests of the module and of the compose files'
safety rules belong to that repository. What stays here is what only this repository knows: fleet.psd1, the wrapper
scripts, the installer's pin, the `Compose files` workflow, and the runner image's job-started hook.
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest
from repo_conventions import COMPOSE_TEST, DIRECT_DOCKER_WORKFLOWS, FLEET_DIR, REPO_ROOT, WORKFLOWS_DIR, load_workflow

INSTALLER = "Install-RunnerFleet.ps1"
INSTALLER_TEXT = (FLEET_DIR / INSTALLER).read_text(encoding="utf-8")

# --- This repository's configuration (fleet.psd1) ---

FLEET_CONFIG_TEXT = (FLEET_DIR / "fleet.psd1").read_text(encoding="utf-8")


def setting(section: str | None, key: str) -> str:
    """A quoted or bare value from fleet.psd1: setting('Runner', 'Image'), or setting(None, 'Prefix') at the top."""
    text = FLEET_CONFIG_TEXT
    if section:
        match = re.search(rf"^    {section}\s*=\s*@\{{(.*?)^    \}}", text, re.MULTILINE | re.DOTALL)
        assert match, f"fleet.psd1 has no {section} section"
        text = match.group(1)
    match = re.search(rf"^\s*{key}\s*=\s*(?:'([^']*)'|(\S+))", text, re.MULTILINE)
    assert match, f"fleet.psd1 has no {section}.{key}" if section else f"fleet.psd1 has no {key}"
    return match.group(1) if match.group(1) is not None else match.group(2)


# What the fleet scripts did before the module read a configuration: the config must reproduce it exactly.
TODAY = [
    (None, "SchemaVersion", "1"),
    ("GitHub", "Scope", "Repo"),
    ("GitHub", "Owner", "zippy1981"),
    ("GitHub", "Repository", "windows-nano-demos"),
    (None, "Prefix", "windows-nano-"),
    (None, "Project", "windows-nano-ci"),
    ("Runner", "Image", "docker.io/zippy1981/windows-nano-gh-runner:2022"),
    ("Runner", "Count", "5"),
    ("Runner", "NameFormat", "{ComputerName}-nano{N}"),
    ("Runner", "OmitNumberOne", "$true"),
    ("Network", "Name", "windows-nano-ci"),
    ("Network", "Subnet", "172.31.250.0/24"),
    ("Network", "Gateway", "172.31.250.1"),
    ("Cache", "Enabled", "$true"),
    ("Cache", "Image", "windows-nano-artifact-cache:2025"),
    ("Cache", "Ip", "172.31.250.10"),
    ("Cache", "Root", r"C:\ProgramData\windows-nano-demos\artifact-cache"),
    ("Disk", "MinFreeGB", "20"),
    ("Compose", "Directory", r"{LocalAppData}\windows-nano-demos\docker-compose"),
    ("HandStarted", "NamePattern", "{ComputerName}-nano*"),
    ("HandStarted", "ImagePattern", "*windows-nano-gh-runner*"),
]


@pytest.mark.parametrize(("section", "key", "expected"), TODAY, ids=[f"{s or 'top'}.{k}" for s, k, _ in TODAY])
def test_fleet_config_reproduces_todays_fleet(section: str | None, key: str, expected: str) -> None:
    assert setting(section, key) == expected


def test_fleet_config_declares_its_schema_before_anything_else() -> None:
    body = FLEET_CONFIG_TEXT.split("@{", 1)[1]
    assert re.match(r"\s*SchemaVersion\s*=\s*1\b", body), "RunnerFleet 0.3.0 refuses a file without SchemaVersion"


def test_fleet_config_keeps_the_baseimages_runner_names() -> None:
    assert re.search(r"'windows-nano-baseimages'\s*=\s*'\{ComputerName\}-base'", FLEET_CONFIG_TEXT)


def test_fleet_config_holds_no_secret() -> None:
    keys = re.findall(r"^\s*'?([\w-]+)'?\s*=", FLEET_CONFIG_TEXT, re.MULTILINE)
    secrets = [k for k in keys if re.search(r"token|secret|password|credential", k, re.IGNORECASE)]
    assert not secrets, "tokens are fetched at run time, never stored"


# --- The pinned module release (ADR 0023) ---


def test_the_module_is_not_in_this_repository() -> None:
    assert not (FLEET_DIR / "RunnerFleet").exists(), "it lives in kothar-hq/windows-runner-fleet"
    assert not list(FLEET_DIR.glob("compose*.y*ml")), "the compose files ship inside the module"


def test_installer_pins_a_version() -> None:
    assert re.search(r"\[string\]\$Version = '\d+\.\d+\.\d+'", INSTALLER_TEXT)


def test_installer_pins_a_sha256() -> None:
    assert re.search(r"\[string\]\$Sha256 = '[0-9a-f]{64}'", INSTALLER_TEXT), "a 64-digit lower-case hex SHA-256"


def test_installer_validates_what_it_is_given() -> None:
    assert "[ValidatePattern('^\\d+\\.\\d+\\.\\d+$')]" in INSTALLER_TEXT
    assert "[ValidatePattern('^[0-9a-f]{64}$')]" in INSTALLER_TEXT


def test_installer_downloads_the_release_from_the_modules_repository() -> None:
    assert "https://github.com/kothar-hq/windows-runner-fleet/releases/download/v$Version/" in INSTALLER_TEXT


def test_compose_workflow_passes_the_override_variables_to_the_installer() -> None:
    steps = load_workflow(WORKFLOWS_DIR / "compose.yml")["jobs"]
    install = [
        s for job in steps.values() for s in job.get("steps", []) if "Install-RunnerFleet.ps1" in s.get("run", "")
    ]
    assert install, "the Compose files workflow installs the module"
    env = install[0].get("env", {})
    assert env.get("RUNNERFLEET_VERSION") == "${{ vars.RUNNERFLEET_VERSION }}"
    assert env.get("RUNNERFLEET_SHA256") == "${{ vars.RUNNERFLEET_SHA256 }}"
    run = install[0]["run"]
    # Passed to the installer as parameters, only as a pair, and never interpolated into the script
    assert "Install-RunnerFleet.ps1 -Verbose @release" in run
    assert "Version = $env:RUNNERFLEET_VERSION; Sha256 = $env:RUNNERFLEET_SHA256" in run
    assert "together, or neither" in run
    assert "${{" not in run, "repository variables reach the script through env"


def test_installer_reads_no_environment_override() -> None:
    assert "$env:RUNNERFLEET" not in INSTALLER_TEXT, (
        "the workflow passes -Version and -Sha256; the installer only takes parameters"
    )


def test_installer_downloads_to_a_file_and_deletes_a_bad_one() -> None:
    assert re.search(r"curl\.exe .* -o \$partial ", INSTALLER_TEXT), "download to a file, never into a pipe"
    mismatch = INSTALLER_TEXT.split("failed its SHA-256 check")[0]
    assert "Remove-Item -LiteralPath $partial" in mismatch.rsplit("if (", 1)[-1], "delete a mismatching download"


# --- The wrapper scripts ---


@pytest.mark.parametrize(
    "script",
    [
        "Start-RunnerFleet.ps1",
        "Start-RepoRunners.ps1",
        "Set-RunnerCount.ps1",
        "Stop-ActionRunners.ps1",
        "test-compose.ps1",
        "Install-Compose.ps1",
    ],
)
def test_wrapper_scripts_use_this_repositorys_config(script: str) -> None:
    text = (FLEET_DIR / script).read_text(encoding="utf-8")
    assert "Join-Path $PSScriptRoot 'fleet.psd1'" in text


@pytest.mark.parametrize(
    "script",
    [
        "Start-RunnerFleet.ps1",
        "Start-RepoRunners.ps1",
        "Set-RunnerCount.ps1",
        "Stop-ActionRunners.ps1",
        "test-compose.ps1",
        "Install-Compose.ps1",
        "Test-FleetDiskSpace.ps1",
    ],
)
def test_wrapper_scripts_import_the_pinned_release(script: str) -> None:
    text = (FLEET_DIR / script).read_text(encoding="utf-8")
    assert f"Import-Module (& (Join-Path $PSScriptRoot '{INSTALLER}')) -Force" in text
    assert "Import-Module (Join-Path $PSScriptRoot 'RunnerFleet')" not in text, "the in-repo copy is gone"


# --- The Compose files workflow ---


@pytest.mark.parametrize("workflow", sorted(DIRECT_DOCKER_WORKFLOWS))
class TestDirectDockerWorkflow:
    def test_exists(self, workflow: str) -> None:
        assert (WORKFLOWS_DIR / workflow).is_file()

    def test_runs_the_compose_test_one_at_a_time(self, workflow: str) -> None:
        wf = load_workflow(WORKFLOWS_DIR / workflow)
        assert wf["concurrency"]["cancel-in-progress"] is False
        assert "github.event" not in wf["concurrency"]["group"], "one group for the whole repo: the subnet is fixed"
        steps = [s.get("run", "") for job in wf["jobs"].values() for s in job["steps"]]
        assert any(COMPOSE_TEST in s for s in steps)

    def test_installs_the_pinned_module_before_testing(self, workflow: str) -> None:
        steps = [
            s.get("run", "") for job in load_workflow(WORKFLOWS_DIR / workflow)["jobs"].values() for s in job["steps"]
        ]
        install = [i for i, s in enumerate(steps) if INSTALLER in s]
        test = [i for i, s in enumerate(steps) if COMPOSE_TEST in s]
        assert install and test and install[0] < test[0], "install the pinned release before the first test step"

    def test_cleans_up_even_when_cancelled(self, workflow: str) -> None:
        # A cancelled job skips the script's finally block, and its network would keep the fixed subnet (HNS 0x1392)
        steps = [s for job in load_workflow(WORKFLOWS_DIR / workflow)["jobs"].values() for s in job["steps"]]
        cleanup = [s for s in steps if COMPOSE_TEST in s.get("run", "") and "-CleanupOnly" in s["run"]]
        assert len(cleanup) == 1, "one step must run the Compose test's -CleanupOnly"
        assert "always()" in cleanup[0].get("if", ""), "the cleanup step must run on failure and cancellation"
        assert steps.index(cleanup[0]) == len(steps) - 1, "clean up after the test, as the last step"

    def test_project_names_differ_between_attempts(self, workflow: str) -> None:
        steps = [s for job in load_workflow(WORKFLOWS_DIR / workflow)["jobs"].values() for s in job["steps"]]
        projects = {s["env"]["PROJECT"] for s in steps if COMPOSE_TEST in s.get("run", "")}
        assert projects == {"ci-compose-${{ github.run_id }}-${{ github.run_attempt }}"}

    @pytest.mark.parametrize("event", ["push", "pull_request"])
    def test_triggers_on_the_fleet_folder(self, workflow: str, event: str) -> None:
        paths = load_workflow(WORKFLOWS_DIR / workflow)["on"][event]["paths"]
        assert f"{Path(FLEET_DIR).relative_to(FLEET_DIR.parent.parent).as_posix()}/**" in paths


# --- The job-started hook never deletes (ADR 0021) ---


def _code(text: str) -> str:
    """PowerShell without its comment lines, and without the advice never to prune."""
    return "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#")).replace(
        "never docker prune", ""
    )


# Removing an environment variable is fine; files, images and containers are not.
DELETES = r"docker\s+(\w+\s+)?prune|Remove-Item(?!\s+Env:)|docker\s+(rm|rmi)\b"
JOB_HOOK = REPO_ROOT / "nano-server" / "nano-server-gh-runner" / "job-started.ps1"


def test_job_hook_never_prunes_or_deletes() -> None:
    assert not re.search(DELETES, _code(JOB_HOOK.read_text(encoding="utf-8")))
