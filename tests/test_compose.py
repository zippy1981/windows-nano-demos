"""The runner fleet's Compose files keep the fleet safe and the CI test isolated (ADR 0015, plans/runner-fleet-compose.md)."""

from __future__ import annotations

import ipaddress
import re
from pathlib import Path
from typing import Any

import pytest
import yaml
from repo_conventions import COMPOSE_TEST, DIRECT_DOCKER_WORKFLOWS, FLEET_DIR, WORKFLOWS_DIR, load_workflow

PIPE = r"\\.\pipe\docker_engine"
# ADR 0021: the job-started hook reads the host's free space through a named volume, mounted read-only
DISK_PROBE = {"type": "volume", "source": "disk-probe", "target": r"C:\fleet-disk-probe", "read_only": True}
RUNNERS = [f"runner{i}" for i in range(1, 6)]


class _ComposeLoader(yaml.SafeLoader):
    """SafeLoader that also reads Compose's !override and !reset merge tags as plain values."""


def _plain(loader: yaml.SafeLoader, _suffix: str, node: yaml.Node) -> Any:
    if isinstance(node, yaml.SequenceNode):
        return loader.construct_sequence(node, deep=True)
    if isinstance(node, yaml.MappingNode):
        return loader.construct_mapping(node, deep=True)
    return loader.construct_scalar(node)


_ComposeLoader.add_multi_constructor("!", _plain)


def load_compose(name: str) -> dict[str, Any]:
    return yaml.load((FLEET_DIR / name).read_text(encoding="utf-8"), Loader=_ComposeLoader)


def default(value: str) -> str:
    """The value Compose uses when the variable is unset: ${VAR:-default} -> default."""
    return re.sub(r"\$\{\w+:-([^}]*)\}", r"\1", value)


FLEET = load_compose("compose.yaml")
CI = load_compose("compose.ci.yaml")
SERVICES = FLEET["services"]
CACHE = SERVICES["artifact-cache"]
NETWORK = FLEET["networks"]["fleet"]
CACHE_IP = ipaddress.ip_address(default(CACHE["networks"]["fleet"]["ipv4_address"]))
SUBNET = ipaddress.ip_network(default(NETWORK["ipam"]["config"][0]["subnet"]))


def test_fleet_has_the_cache_and_five_runners() -> None:
    assert sorted(SERVICES) == sorted(["artifact-cache", *RUNNERS])


@pytest.mark.parametrize("runner", RUNNERS)
class TestRunner:
    def test_uses_process_isolation_and_the_docker_pipe(self, runner: str) -> None:
        service = SERVICES[runner]
        assert service["isolation"] == "process", "the docker pipe can only be mounted with process isolation"
        assert {"type": "npipe", "source": PIPE, "target": PIPE} in service["volumes"]

    def test_has_no_bind_mounts(self, runner: str) -> None:
        binds = [v for v in SERVICES[runner]["volumes"] if v.get("type") not in ("npipe", "volume")]
        assert not binds, f"{runner} must not bind-mount host folders (CLAUDE.md): {binds}"

    def test_restarts_and_waits_for_a_healthy_cache(self, runner: str) -> None:
        service = SERVICES[runner]
        assert service["restart"] == "unless-stopped"
        assert service["depends_on"] == {"artifact-cache": {"condition": "service_healthy"}}
        assert service["networks"] == ["fleet"]

    def test_token_comes_from_the_environment(self, runner: str) -> None:
        token = SERVICES[runner]["environment"]["RUNNER_TOKEN"]
        assert re.fullmatch(r"\$\{RUNNER_TOKEN(:-)?\}", token), f"{runner} has a literal registration token"

    def test_gets_the_cache_address(self, runner: str) -> None:
        env = SERVICES[runner]["environment"]
        assert ipaddress.ip_address(default(env["ARTIFACT_CACHE_IP"])) == CACHE_IP
        assert default(env["ARTIFACT_CACHE_NETWORK"]) == default(NETWORK["name"])


def test_runner_names_match_the_runners_they_replace() -> None:
    names = [SERVICES[r]["environment"]["RUNNER_NAME"] for r in RUNNERS]
    suffixes = [n.rsplit("}", 1)[-1] for n in names]
    assert suffixes == ["-nano", "-nano2", "-nano3", "-nano4", "-nano5"], "same names as run-runner.ps1 used"
    assert all(n.startswith("${RUNNER_NAME_PREFIX:-${COMPUTERNAME}}") for n in names)


def test_cache_has_a_fixed_address_inside_the_fleet_subnet() -> None:
    assert NETWORK["driver"] == "nat"
    assert CACHE_IP in SUBNET
    assert ipaddress.ip_address(default(NETWORK["ipam"]["config"][0]["gateway"])) in SUBNET
    assert "artifact-cache" in CACHE["networks"]["fleet"]["aliases"]


def test_cache_has_a_healthcheck_on_healthz() -> None:
    assert "http://localhost:8080/healthz" in CACHE["healthcheck"]["test"]


@pytest.mark.parametrize("target", [r"C:\cache", r"C:\caddy-data"])
def test_cache_keeps_its_folders_on_the_host(target: str) -> None:
    (mount,) = [v for v in CACHE["volumes"] if v["target"] == target]
    assert mount["type"] == "bind"
    assert default(mount["source"]).startswith("C:\\ProgramData\\windows-nano-demos\\artifact-cache\\")


@pytest.mark.parametrize("service", sorted(CI["services"]))
def test_ci_overrides_never_restart(service: str) -> None:
    assert CI["services"][service]["restart"] == "no"


def test_ci_cache_uses_throwaway_volumes_not_host_folders() -> None:
    volumes = CI["services"]["artifact-cache"]["volumes"]
    assert {v["target"] for v in volumes} == {r"C:\cache", r"C:\caddy-data"}
    assert all(v["type"] == "volume" for v in volumes)
    assert "!override" in (FLEET_DIR / "compose.ci.yaml").read_text(encoding="utf-8"), "replace, don't merge, the binds"


def test_ci_runner_checks_connectivity_instead_of_registering() -> None:
    command = " ".join(CI["services"]["runner1"]["entrypoint"])
    assert "start.ps1" not in command
    assert "docker version" in command
    assert "runner check passed" in command


# The fleet's logic is in the RunnerFleet module; the scripts in ci/runner-fleet/ are thin wrappers around it.
MODULE = (FLEET_DIR / "RunnerFleet" / "RunnerFleet.psm1").read_text(encoding="utf-8")


def _function(name: str) -> str:
    """The source of one function in the RunnerFleet module."""
    match = re.search(
        rf"^function {re.escape(name)} \{{.*?(?=^function |^Export-ModuleMember)", MODULE, re.MULTILINE | re.DOTALL
    )
    assert match, f"RunnerFleet.psm1 has no function {name}"
    return match.group(0)


def _ps_default(function: str, name: str) -> str:
    match = re.search(rf"\[string\]\${name}\s*=\s*'([^']+)'", _function(function))
    assert match, f"{function} has no default for -{name}"
    return match.group(1)


COMPOSE_TEST_FUNCTION = "Test-FleetCompose"


def test_ci_starts_only_runner1() -> None:
    assert set(CI["services"]) == {"artifact-cache", "runner1"}
    script = _function(COMPOSE_TEST_FUNCTION)
    for other in RUNNERS[1:]:
        assert other not in script


def test_compose_test_script_wraps_the_module_function() -> None:
    assert COMPOSE_TEST_FUNCTION in (FLEET_DIR / COMPOSE_TEST).read_text(encoding="utf-8")


def test_ci_test_uses_a_different_subnet_from_the_fleet() -> None:
    subnet = ipaddress.ip_network(_ps_default(COMPOSE_TEST_FUNCTION, "Subnet"))
    assert not subnet.overlaps(SUBNET), "a CI run must not collide with the running fleet's network"
    assert ipaddress.ip_address(_ps_default(COMPOSE_TEST_FUNCTION, "CacheIp")) in subnet
    assert ipaddress.ip_address(_ps_default(COMPOSE_TEST_FUNCTION, "Gateway")) in subnet


COMPOSE_TEST_TEXT = (FLEET_DIR / COMPOSE_TEST).read_text(encoding="utf-8")
CLEANUP_FUNCTIONS = ["Remove-FleetTestProject", "Remove-StaleFleetTestProject"]


def test_ci_test_removes_stale_projects_before_starting() -> None:
    body = _function(COMPOSE_TEST_FUNCTION).split("\n    try {", 1)[0]
    assert "\n    Remove-StaleFleetTestProject " in body, "remove a cancelled run's leftovers before starting"


@pytest.mark.parametrize("source", ["wrapper", "function"])
def test_ci_test_has_a_cleanup_only_mode_for_test_projects(source: str) -> None:
    text = COMPOSE_TEST_TEXT if source == "wrapper" else _function(COMPOSE_TEST_FUNCTION)
    assert "[switch]$CleanupOnly" in text
    assert "[ValidatePattern('^ci-compose-')]" in text, "-Project must be a test project"


@pytest.mark.parametrize("function", CLEANUP_FUNCTIONS)
def test_ci_test_cleanup_only_touches_test_projects(function: str) -> None:
    assert "$script:TestProjectPrefix = 'ci-compose-'" in MODULE
    assert "StartsWith($script:TestProjectPrefix)" in _function(function), f"{function} must check the prefix"
    assert not default(NETWORK["name"]).startswith("ci-compose-"), "the fleet's network must never match the prefix"
    assert "prune" not in _function(function), "never prune on the shared host"


def test_compose_binary_is_pinned_by_version_and_sha256() -> None:
    assert re.search(r"\$script:ComposeVersion = 'v\d+\.\d+\.\d+'", MODULE)
    assert re.search(r"\$script:ComposeSha256 = '[0-9a-f]{64}'", MODULE)


@pytest.mark.parametrize("image", ["RunnerImage", "CacheImage"])
def test_start_script_defaults_match_the_compose_file(image: str) -> None:
    key = {"RunnerImage": SERVICES["runner1"]["image"], "CacheImage": CACHE["image"]}[image]
    assert _ps_default("Start-RunnerFleet", image) == default(key)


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


# --- Runners for other repositories (compose.runners.yaml, Start-RepoRunners.ps1) ---

REPO_RUNNERS = load_compose("compose.runners.yaml")
REPO_SERVICES = REPO_RUNNERS["services"]


def test_repo_runners_file_starts_only_runners() -> None:
    assert sorted(REPO_SERVICES) == RUNNERS, "the cache belongs to the fleet; this file must not start another one"


def test_repo_runners_join_the_fleet_network() -> None:
    network = REPO_RUNNERS["networks"]["fleet"]
    assert network["external"] is True, "join the fleet's network, never create a second one on its subnet"
    assert default(network["name"]) == default(NETWORK["name"])


@pytest.mark.parametrize("variable", ["FLEET_PROJECT", "RUNNER_REPO", "RUNNER_NAME_PREFIX"])
def test_repo_runners_require_their_settings(variable: str) -> None:
    text = (FLEET_DIR / "compose.runners.yaml").read_text(encoding="utf-8")
    assert f"${{{variable}:?" in text, f"{variable} must be required, so the runners never default to the fleet's"


@pytest.mark.parametrize("runner", RUNNERS)
class TestRepoRunner:
    def test_uses_process_isolation_and_the_docker_pipe(self, runner: str) -> None:
        service = REPO_SERVICES[runner]
        assert service["isolation"] == "process"
        assert {"type": "npipe", "source": PIPE, "target": PIPE} in service["volumes"]

    def test_has_no_bind_mounts(self, runner: str) -> None:
        binds = [v for v in REPO_SERVICES[runner]["volumes"] if v.get("type") not in ("npipe", "volume")]
        assert not binds, f"{runner} must not bind-mount host folders (CLAUDE.md): {binds}"

    def test_token_comes_from_the_environment(self, runner: str) -> None:
        token = REPO_SERVICES[runner]["environment"]["RUNNER_TOKEN"]
        assert re.fullmatch(r"\$\{RUNNER_TOKEN(:-)?\}", token)

    def test_gets_the_fleet_cache_address(self, runner: str) -> None:
        env = REPO_SERVICES[runner]["environment"]
        assert ipaddress.ip_address(default(env["ARTIFACT_CACHE_IP"])) == CACHE_IP
        assert default(env["ARTIFACT_CACHE_NETWORK"]) == default(NETWORK["name"])

    def test_name_is_the_prefix_and_its_number(self, runner: str) -> None:
        name = REPO_SERVICES[runner]["environment"]["RUNNER_NAME"]
        assert name.startswith("${RUNNER_NAME_PREFIX:?") and name.endswith("}" + runner.removeprefix("runner"))


@pytest.mark.parametrize(
    ("parameter", "expected"),
    [
        ("RunnerImage", default(SERVICES["runner1"]["image"])),
        ("Network", default(NETWORK["name"])),
        ("CacheIp", str(CACHE_IP)),
    ],
)
def test_repo_runners_script_defaults_match_the_fleet(parameter: str, expected: str) -> None:
    assert _ps_default("Start-RepoRunner", parameter) == expected


# --- Set-RunnerCount scales runner services only, and drains through Stop-ActionRunner ---

SCALE_SCRIPT = _function("Set-RunnerCount")


@pytest.mark.parametrize("file", ["compose.yaml", "compose.runners.yaml"])
def test_set_runner_count_matches_every_runner_service_and_nothing_else(file: str) -> None:
    pattern = re.search(r"\$service -match '([^']+)'", SCALE_SCRIPT).group(1)
    for service in load_compose(file)["services"]:
        assert bool(re.match(pattern, service)) == service.startswith("runner"), f"{file}: {service}"


def test_set_runner_count_stops_through_the_draining_stop_script() -> None:
    assert "Stop-ActionRunner " in SCALE_SCRIPT
    assert "docker stop" not in SCALE_SCRIPT, "stop runners only after they finish their jobs"


def test_set_runner_count_points_at_the_fleet_start_script_for_the_fleet_project() -> None:
    assert f"'{default(FLEET['name'])}'" in SCALE_SCRIPT


# --- The disk-space guard (ADR 0021) ---

RUNNER_FILES = ["compose.yaml", "compose.runners.yaml"]


@pytest.mark.parametrize("file", RUNNER_FILES)
@pytest.mark.parametrize("runner", RUNNERS)
class TestDiskProbe:
    def test_mounts_the_probe_read_only(self, file: str, runner: str) -> None:
        volumes = load_compose(file)["services"][runner]["volumes"]
        assert DISK_PROBE in volumes, "the job-started hook reads the host's free space through it"
        others = [v for v in volumes if v.get("type") == "volume" and v != DISK_PROBE]
        assert not others, f"{runner} should mount no other volume: {others}"

    def test_gets_the_free_space_minimum(self, file: str, runner: str) -> None:
        env = load_compose(file)["services"][runner]["environment"]
        assert env["FLEET_MIN_FREE_GB"] == "${FLEET_MIN_FREE_GB:-20}"


@pytest.mark.parametrize("file", RUNNER_FILES)
def test_probe_is_a_named_volume_of_the_project(file: str) -> None:
    assert load_compose(file)["volumes"]["disk-probe"] == {}, "a named volume, so it lives under Docker's data root"


def test_ci_runner_checks_the_disk_probe() -> None:
    command = " ".join(CI["services"]["runner1"]["entrypoint"])
    assert DISK_PROBE["target"] in command


@pytest.mark.parametrize("function", ["Start-RunnerFleet", "Start-RepoRunner", "Set-RunnerCount"])
def test_start_and_scale_functions_check_the_disk(function: str) -> None:
    text = _function(function)
    assert "Assert-FleetDiskSpace" in text
    assert "[switch]$SkipDiskCheck" in text


@pytest.mark.parametrize(
    "script", ["Start-RunnerFleet.ps1", "Start-RepoRunners.ps1", "Set-RunnerCount.ps1", "Test-FleetDiskSpace.ps1"]
)
def test_wrapper_scripts_import_the_module(script: str) -> None:
    assert "Import-Module (Join-Path $PSScriptRoot 'RunnerFleet')" in (FLEET_DIR / script).read_text(encoding="utf-8")


def _code(text: str) -> str:
    """PowerShell without its comment lines, and without the advice never to prune."""
    return "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#")).replace(
        "never docker prune", ""
    )


# Removing an environment variable (the registration token) is fine; files, images and containers are not.
DELETES = r"docker\s+(\w+\s+)?prune|Remove-Item(?!\s+Env:)|docker\s+(rm|rmi)\b"
JOB_HOOK = FLEET_DIR.parent.parent / "nano-server" / "nano-server-gh-runner" / "job-started.ps1"


@pytest.mark.parametrize(
    "function",
    ["Test-FleetDiskSpace", "Assert-FleetDiskSpace", "Start-RunnerFleet", "Start-RepoRunner", "Set-RunnerCount"],
)
def test_disk_check_never_prunes_or_deletes(function: str) -> None:
    assert not re.search(DELETES, _code(_function(function))), f"{function} must only read"


def test_job_hook_never_prunes_or_deletes() -> None:
    assert not re.search(DELETES, _code(JOB_HOOK.read_text(encoding="utf-8")))


def test_module_never_prunes() -> None:
    assert not re.search(r"docker\s+(\w+\s+)?prune", _code(MODULE)), "never prune on the shared host (CLAUDE.md)"
