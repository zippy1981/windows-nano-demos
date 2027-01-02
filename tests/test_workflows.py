"""GitHub Actions workflows must use the self-hosted runners safely and the shared build workflow (ADR 0003, 0009, 0011)."""

from __future__ import annotations

import json
import re

import pytest
from repo_conventions import (
    DEFAULT_WINDOWS_VERSION,
    DIRECT_DOCKER_WORKFLOWS,
    FORK_GUARD,
    HOSTED_SCANNER_WORKFLOWS,
    PUBLISH_ENVIRONMENT,
    REFRESH_WORKFLOW,
    REUSABLE_WORKFLOW,
    REUSABLE_WORKFLOW_REF,
    RUNNER_LABELS,
    SMOKE_TEST,
    WINDOWS_VERSION_EXCEPTIONS,
    WINDOWS_VERSIONS,
    WORKFLOWS_DIR,
    all_jobs,
    callers_of_reusable,
    image_context,
    image_dirs,
    is_reusable_call,
    jobs,
    normalize_expression,
    runs_docker,
    runs_on,
    workflow_paths,
    workflows,
)

JOBS = all_jobs()
JOB_IDS = [f"{wf}:{job_id}" for wf, job_id, _ in JOBS]
RUN_JOBS = [(wf, job_id, job) for wf, job_id, job in JOBS if not is_reusable_call(job)]
RUN_JOB_IDS = [f"{wf}:{job_id}" for wf, job_id, _ in RUN_JOBS]
SELF_HOSTED = [(wf, job_id, job) for wf, job_id, job in RUN_JOBS if "self-hosted" in runs_on(job)]
SELF_HOSTED_IDS = [f"{wf}:{job_id}" for wf, job_id, _ in SELF_HOSTED]
CALLERS = callers_of_reusable()
CALLER_IDS = [f"{wf}:{job_id}" for wf, job_id, _ in CALLERS]
IMAGE_CALLERS = [c for c in CALLERS if c[0] != REFRESH_WORKFLOW]
IMAGE_CALLER_IDS = [f"{wf}:{job_id}" for wf, job_id, _ in IMAGE_CALLERS]
# Every `uses:` of a published action, one test each (ADR 0011)
ACTION_STEPS = [
    (wf, job_id, step["uses"])
    for wf, job_id, job in JOBS
    for step in job.get("steps", [])
    if step.get("uses") and not step["uses"].startswith("./")
]
ACTION_STEP_IDS = [f"{wf}:{job_id}:{uses}" for wf, job_id, uses in ACTION_STEPS]
PATH_EVENTS = ["push", "pull_request"]
# Reads the Docker Hub secrets only to report the token scope; it changes nothing on Docker Hub
TOKEN_CHECK_WORKFLOW = "dockerhub-token-check.yml"
# Updates repository documentation only (issue #56): descriptions, categories and overviews, never images
DOCS_SYNC_WORKFLOW = "dockerhub-docs.yml"
(_REUSABLE_JOB,) = jobs(workflows()[REUSABLE_WORKFLOW]).values()
PUBLISH_STEPS = [s for s in _REUSABLE_JOB["steps"] if "docker push" in s.get("run", "")]


@pytest.fixture(scope="module")
def reusable() -> dict:
    return workflows()[REUSABLE_WORKFLOW]


@pytest.fixture(scope="module")
def reusable_job(reusable: dict) -> dict:
    (job,) = jobs(reusable).values()
    return job


def test_workflows_exist() -> None:
    assert workflow_paths(), "no workflows found under .github/workflows"


@pytest.mark.parametrize("path", workflow_paths(), ids=lambda p: p.name)
def test_workflow_has_name_triggers_and_jobs(path) -> None:
    wf = workflows()[path.name]
    assert wf.get("name"), f"{path.name} has no name"
    assert wf.get("on"), f"{path.name} has no triggers"
    assert jobs(wf), f"{path.name} has no jobs"


@pytest.mark.parametrize(("wf", "job_id", "job"), RUN_JOBS, ids=RUN_JOB_IDS)
def test_docker_jobs_use_the_self_hosted_runner(wf: str, job_id: str, job: dict) -> None:
    if runs_docker(job) and wf not in HOSTED_SCANNER_WORKFLOWS:
        assert runs_on(job) == RUNNER_LABELS, (
            f"{wf}:{job_id} runs docker, so it must use runs-on: {RUNNER_LABELS}, not {runs_on(job)}"
        )


@pytest.mark.parametrize(("wf", "job_id", "job"), RUN_JOBS, ids=RUN_JOB_IDS)
def test_scanner_workflows_never_use_self_hosted_runners(wf: str, job_id: str, job: dict) -> None:
    """ADR 0025: the scanners download and parse untrusted data, so they stay off the host that has the Docker daemon."""
    if wf in HOSTED_SCANNER_WORKFLOWS:
        assert "self-hosted" not in runs_on(job), (
            f"{wf}:{job_id} is a security scan, so it must run on a GitHub-hosted runner"
        )


@pytest.mark.parametrize(("wf", "job_id", "job"), RUN_JOBS, ids=RUN_JOB_IDS)
def test_jobs_without_docker_use_github_hosted_runners(wf: str, job_id: str, job: dict) -> None:
    if not runs_docker(job):
        assert "self-hosted" not in runs_on(job), (
            f"{wf}:{job_id} doesn't use docker, so it should run on a GitHub-hosted runner, not {runs_on(job)}"
        )


@pytest.mark.parametrize(("wf", "job_id", "job"), SELF_HOSTED, ids=SELF_HOSTED_IDS)
def test_self_hosted_jobs_use_exactly_the_runner_labels(wf: str, job_id: str, job: dict) -> None:
    assert runs_on(job) == RUNNER_LABELS, f"{wf}:{job_id} uses {runs_on(job)}; the runners are labelled {RUNNER_LABELS}"


@pytest.mark.parametrize(("wf", "job_id", "job"), SELF_HOSTED, ids=SELF_HOSTED_IDS)
def test_self_hosted_jobs_skip_fork_pull_requests(wf: str, job_id: str, job: dict) -> None:
    assert normalize_expression(str(job.get("if", ""))) == FORK_GUARD, (
        f"{wf}:{job_id} runs on the self-hosted runner without the fork guard: if: {FORK_GUARD}"
    )


@pytest.mark.parametrize(("wf", "job_id", "job"), SELF_HOSTED, ids=SELF_HOSTED_IDS)
def test_self_hosted_jobs_have_a_timeout(wf: str, job_id: str, job: dict) -> None:
    assert "timeout-minutes" in job, f"{wf}:{job_id} has no timeout-minutes, so a hung build holds a runner for 6 hours"


SWEEP_SCRIPT = "Remove-DockerArtifacts.ps1"
MIN_SWEEP_HOURS = 12


@pytest.mark.parametrize(("wf", "job_id", "job"), SELF_HOSTED, ids=SELF_HOSTED_IDS)
def test_self_hosted_jobs_sweep_stale_ci_images_first(wf: str, job_id: str, job: dict) -> None:
    """Cancelled or killed jobs leave their images on the shared daemon, so each job removes the old ones first."""
    steps = job["steps"]
    sweeps = [s for s in steps if SWEEP_SCRIPT in s.get("run", "")]
    assert len(sweeps) == 1, f"{wf}:{job_id} needs one step that runs {SWEEP_SCRIPT} -TagLike ... -OlderThanHours"
    (sweep,) = sweeps
    # Right after checkout, before the job builds anything, and it must not fail the job
    assert steps.index(sweep) == 1 and steps[0].get("uses", "").startswith("actions/checkout"), (
        f"{wf}:{job_id} must sweep right after checkout"
    )
    assert sweep.get("continue-on-error") is True, f"{wf}:{job_id}'s sweep must not fail the job"
    run = sweep["run"]
    hours = re.search(r"-OlderThanHours\s+(\d+(?:\.\d+)?)", run)
    assert hours and float(hours.group(1)) >= MIN_SWEEP_HOURS, (
        f"{wf}:{job_id}'s sweep needs -OlderThanHours {MIN_SWEEP_HOURS} or more, so it never removes a concurrent job's images"
    )
    assert "-TagLike" in run and "-f" not in run.split(), f"{wf}:{job_id}'s sweep must pass -TagLike patterns"
    # The patterns are this repo's CI naming only; never the published or base images
    patterns = re.findall(r"'([^']+)'", run)
    assert patterns, f"{wf}:{job_id}'s sweep has no patterns"
    for pattern in patterns:
        assert pattern.startswith(("windows-", "go-smoke-")), f"{wf}:{job_id}'s sweep pattern {pattern!r} is too broad"


@pytest.mark.parametrize(("wf", "job_id", "uses"), ACTION_STEPS, ids=ACTION_STEP_IDS)
def test_actions_are_pinned_to_a_commit(wf: str, job_id: str, uses: str) -> None:
    """ADR 0025: every action, GitHub's own included, is pinned to a full commit SHA, so a moved tag can't run new code."""
    assert re.search(r"@[0-9a-f]{40}$", uses), (
        f"{wf}:{job_id} uses {uses}; pin every action to a 40-character commit SHA"
    )


# Every non-local `uses:` line, steps and reusable-workflow calls alike, read from the text so the comment is visible
USES_LINE = re.compile(r"^\s*(?:-\s+)?uses:\s*(?P<ref>\S+)(?P<rest>.*)$")
USES_LINES = [
    (path.name, number, match)
    for path in workflow_paths()
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1)
    if (match := USES_LINE.match(line)) and not match["ref"].startswith("./")
]
USES_LINE_IDS = [f"{wf}:{number}" for wf, number, _ in USES_LINES]


@pytest.mark.parametrize(("wf", "number", "match"), USES_LINES, ids=USES_LINE_IDS)
def test_pinned_actions_name_their_version_in_a_comment(wf: str, number: int, match: re.Match[str]) -> None:
    assert re.search(r"@[0-9a-f]{40}$", match["ref"]), (
        f"{wf}:{number} uses {match['ref']}; pin it to a 40-character commit SHA"
    )
    assert re.match(r"\s+#\s*v\d+(\.\d+)*", match["rest"]), (
        f"{wf}:{number}: add the version after the SHA as a comment, for example `# v1.2.3`, so Dependabot and readers see it"
    )


def test_image_builds_only_run_through_the_reusable_workflow() -> None:
    allowed = {REUSABLE_WORKFLOW, *DIRECT_DOCKER_WORKFLOWS, *HOSTED_SCANNER_WORKFLOWS}
    direct = [f"{wf}:{job_id}" for wf, job_id, job in RUN_JOBS if wf not in allowed and runs_docker(job)]
    assert not direct, f"these jobs run docker directly instead of calling {REUSABLE_WORKFLOW_REF}: {direct}"


class TestReusableWorkflow:
    def test_is_callable(self, reusable: dict) -> None:
        assert "workflow_call" in reusable["on"]

    @pytest.mark.parametrize("name", ["context", "image"])
    def test_requires_context_and_image_inputs(self, reusable: dict, name: str) -> None:
        assert reusable["on"]["workflow_call"]["inputs"][name]["required"] is True

    def test_has_a_single_job(self, reusable: dict) -> None:
        assert len(jobs(reusable)) == 1

    def test_runs_on_the_self_hosted_runner(self, reusable_job: dict) -> None:
        assert runs_on(reusable_job) == RUNNER_LABELS

    def test_builds_every_windows_version_without_fail_fast(self, reusable: dict, reusable_job: dict) -> None:
        strategy = reusable_job["strategy"]
        assert strategy["fail-fast"] is False
        # The matrix comes from the windows-versions input, so image-refresh.yml can build a subset.
        # Image workflows don't pass it, so the default must be every version (ADR 0008).
        assert normalize_expression(strategy["matrix"]["windows-version"]) == "fromJSON(inputs.windows-versions)"
        default = reusable["on"]["workflow_call"]["inputs"]["windows-versions"]["default"]
        assert json.loads(default) == WINDOWS_VERSIONS

    @pytest.mark.parametrize(("wf", "job_id", "job"), IMAGE_CALLERS, ids=IMAGE_CALLER_IDS)
    def test_image_workflows_build_every_version_unless_excepted(self, wf: str, job_id: str, job: dict) -> None:
        inputs = job.get("with", {})
        context = inputs.get("context")
        if context in WINDOWS_VERSION_EXCEPTIONS:
            assert json.loads(inputs.get("windows-versions", "null")) == WINDOWS_VERSION_EXCEPTIONS[context], (
                f"{wf}:{job_id} must pass windows-versions {WINDOWS_VERSION_EXCEPTIONS[context]} as listed in "
                "WINDOWS_VERSION_EXCEPTIONS"
            )
        else:
            assert "windows-versions" not in inputs, (
                f"{wf}:{job_id} must build every Windows version, or be added to WINDOWS_VERSION_EXCEPTIONS (ADR 0008)"
            )

    @pytest.mark.parametrize(("context", "versions"), WINDOWS_VERSION_EXCEPTIONS.items(), ids=str)
    def test_version_exceptions_are_real_subsets(self, context: str, versions: list[str]) -> None:
        assert versions and set(versions) < set(WINDOWS_VERSIONS), f"{context}: {versions}"
        assert DEFAULT_WINDOWS_VERSION in versions, f"{context} must still build the default version"

    def test_has_a_publish_step(self, reusable_job: dict) -> None:
        assert any("docker push" in s.get("run", "") for s in reusable_job["steps"]), "no publish step"

    @pytest.mark.parametrize("step", PUBLISH_STEPS, ids=lambda s: s.get("name", "?"))
    def test_publish_steps_run_only_on_main_when_asked(self, step: dict) -> None:
        condition = str(step.get("if", ""))
        assert "inputs.publish" in condition and "github.ref == 'refs/heads/main'" in condition, (
            f"publish step {step.get('name')!r} must require inputs.publish and main (ADR 0006)"
        )

    def test_publish_job_uses_the_publish_environment_only_on_main(self, reusable_job: dict) -> None:
        environment = normalize_expression(str(reusable_job.get("environment", "")))
        assert f"'{PUBLISH_ENVIRONMENT}'" in environment and "github.ref == 'refs/heads/main'" in environment

    @pytest.mark.parametrize(
        "label", ["org.opencontainers.image.revision", "org.opencontainers.image.base.digest"], ids=str
    )
    def test_labels_published_images_for_refresh_detection(self, reusable_job: dict, label: str) -> None:
        publish = next(s["run"] for s in reusable_job["steps"] if "docker push" in s.get("run", ""))
        assert label in publish, f"the publish step must set the {label} label that image-refresh.yml reads"

    def test_build_step_adds_no_per_run_labels(self, reusable_job: dict) -> None:
        # Per-run labels would give every run's image a new ID and break layer caching for images built FROM it
        build = next(s["run"] for s in reusable_job["steps"] if "--memory" in s.get("run", ""))
        assert "--label" not in build, "add labels in the publish step, not the build step"

    def test_cleanup_keeps_the_layer_cache(self, reusable_job: dict) -> None:
        removals = [
            line for s in reusable_job["steps"] for line in s.get("run", "").splitlines() if "docker rmi" in line
        ]
        assert removals and all("--no-prune" in line for line in removals), (
            "docker rmi without --no-prune deletes the untagged parent layers, which are the build cache"
        )

    def test_builds_with_more_memory_and_the_version_argument(self, reusable_job: dict) -> None:
        builds = [s["run"] for s in reusable_job["steps"] if "docker build" in s.get("run", "")]
        assert builds, "no docker build step"
        assert all("--memory" in b for b in builds), "docker build needs --memory; Hyper-V's 1 GB default hangs builds"
        # The image build is the step that builds the image folder; the publish step's label build is FROM the tested image
        image_builds = [
            s["run"] for s in reusable_job["steps"] if s.get("working-directory") == "${{ inputs.context }}"
        ]
        assert image_builds and all("WINDOWS_VERSION=$env:MATRIX_WINDOWS_VERSION" in b for b in image_builds)

    def test_build_isolation_comes_only_from_the_repository_variable(self, reusable_job: dict) -> None:
        # ADR 0020: which Windows versions a host can build without Hyper-V is a fact about the host, so the
        # isolation is a repository variable. Unset, the build has no --isolation and uses the daemon's default.
        expression = normalize_expression(reusable_job["env"]["BUILD_ISOLATION"])
        assert expression == (
            "vars.WINDOWS_BUILD_ISOLATION && fromJSON(vars.WINDOWS_BUILD_ISOLATION)[matrix.windows-version] || ''"
        )
        (build,) = [s["run"] for s in reusable_job["steps"] if s.get("working-directory") == "${{ inputs.context }}"]
        assert '"--isolation=$env:BUILD_ISOLATION"' in build
        assert "if ($env:BUILD_ISOLATION) {" in build, "no --isolation unless the variable names this version"
        assert "-notin 'process', 'hyperv'" in build, "reject anything but process and hyperv"
        isolation_lines = [
            line for s in reusable_job["steps"] for line in s.get("run", "").splitlines() if "--isolation" in line
        ]
        assert len(isolation_lines) == 1, f"only the image build takes an isolation: {isolation_lines}"

    def test_runs_the_image_smoke_test(self, reusable_job: dict) -> None:
        assert any(SMOKE_TEST in s.get("run", "") for s in reusable_job["steps"])

    def test_always_cleans_up(self, reusable_job: dict) -> None:
        cleanup = [
            s
            for s in reusable_job["steps"]
            if "docker rmi" in s.get("run", "") and "docker push" not in s.get("run", "")
        ]
        assert cleanup and all("always()" in str(s.get("if", "")) for s in cleanup)


@pytest.mark.parametrize("image_dir", image_dirs(), ids=lambda p: p.name)
class TestEveryImageHasACallerWorkflow:
    def _callers(self, image_dir) -> list[tuple[str, str, dict]]:
        return [c for c in callers_of_reusable() if c[2].get("with", {}).get("context") == image_context(image_dir)]

    def test_exactly_one_caller(self, image_dir) -> None:
        callers = self._callers(image_dir)
        assert len(callers) == 1, (
            f"{image_context(image_dir)} needs exactly one workflow job with uses: {REUSABLE_WORKFLOW_REF} "
            f"and context: {image_context(image_dir)}, found {len(callers)}"
        )

    def test_caller_passes_the_image_name(self, image_dir) -> None:
        missing = [f"{wf}:{job_id}" for wf, job_id, job in self._callers(image_dir) if not job["with"].get("image")]
        assert not missing, f"{missing} don't pass image"

    @pytest.mark.parametrize("event", PATH_EVENTS)
    def test_caller_paths_include_the_image_and_the_reusable_workflow(self, image_dir, event: str) -> None:
        missing = []
        for wf, _, _ in self._callers(image_dir):
            paths = (workflows()[wf]["on"].get(event) or {}).get("paths", [])
            wanted = [
                f"{image_context(image_dir)}/**",
                f".github/workflows/{REUSABLE_WORKFLOW}",
                f".github/workflows/{wf}",
            ]
            missing += [f"{wf}: {w}" for w in wanted if w not in paths]
        assert not missing, f"{event} paths are missing {missing}"

    def test_has_a_smoke_test(self, image_dir) -> None:
        assert (image_dir / SMOKE_TEST).is_file(), f"{image_context(image_dir)}/{SMOKE_TEST} is missing"


@pytest.mark.parametrize(("wf", "job_id", "job"), CALLERS, ids=CALLER_IDS)
def test_callers_point_at_an_image_folder(wf: str, job_id: str, job: dict) -> None:
    context = job.get("with", {}).get("context", "")
    if wf == REFRESH_WORKFLOW:
        assert normalize_expression(context) == "matrix.context", (
            f"{wf}:{job_id} must take context from the detect matrix"
        )
        return
    assert context in {image_context(p) for p in image_dirs()}, (
        f"{wf}:{job_id} context {context!r} isn't a folder with a Dockerfile"
    )


@pytest.mark.parametrize("name", ["WINDOWS_VERSION", "BASE_IMAGE"])
@pytest.mark.parametrize(("wf", "job_id", "job"), CALLERS, ids=CALLER_IDS)
def test_callers_dont_set_the_windows_version_or_base_through_build_args(
    wf: str, job_id: str, job: dict, name: str
) -> None:
    assert name not in str(job.get("with", {}).get("build-args", "")), (
        f"{wf}:{job_id} sets {name} in build-args; the shared matrix and base-image-overrides own it"
    )


def test_reusable_workflow_rejects_version_and_base_in_build_args() -> None:
    (job,) = jobs(workflows()[REUSABLE_WORKFLOW]).values()
    build = next(s["run"] for s in job["steps"] if "docker build" in s.get("run", ""))
    assert "'WINDOWS_VERSION', 'BASE_IMAGE'" in build and "throw" in build


@pytest.mark.parametrize(
    "path",
    [
        p
        for p in workflow_paths()
        if p.name not in {REUSABLE_WORKFLOW, REFRESH_WORKFLOW, TOKEN_CHECK_WORKFLOW, DOCS_SYNC_WORKFLOW}
    ],
    ids=lambda p: p.name,
)
def test_docker_hub_secrets_are_only_used_by_the_publishing_workflows(path) -> None:
    assert "DOCKERHUB_" not in path.read_text(encoding="utf-8"), f"{path.name} must not touch the Docker Hub secrets"


class TestRefreshWorkflow:
    def test_exists_with_a_schedule_and_manual_dispatch(self) -> None:
        triggers = workflows()[REFRESH_WORKFLOW]["on"]
        assert triggers.get("schedule") and "workflow_dispatch" in triggers

    def test_never_runs_for_pull_requests(self) -> None:
        triggers = workflows()[REFRESH_WORKFLOW]["on"]
        assert not {"pull_request", "pull_request_target", "workflow_run"} & set(triggers)

    def test_publishes_only_from_main(self) -> None:
        refresh = jobs(workflows()[REFRESH_WORKFLOW])["refresh"]
        assert normalize_expression(str(refresh["with"]["publish"])) == "github.ref == 'refs/heads/main'"


# image-refresh.yml has its own concurrency group and must never cancel a publish
@pytest.mark.parametrize(("wf", "job_id", "job"), IMAGE_CALLERS, ids=IMAGE_CALLER_IDS)
def test_image_workflows_cancel_superseded_pull_request_runs(wf: str, job_id: str, job: dict) -> None:
    concurrency = workflows()[wf].get("concurrency") or {}
    assert "github.event.pull_request.number" in str(concurrency.get("group", "")), (
        f"{wf} needs a concurrency group per pull request, so a new push cancels the older runs"
    )
    assert (
        normalize_expression(str(concurrency.get("cancel-in-progress", ""))) == "github.event_name == 'pull_request'"
    ), f"{wf} must cancel in-progress runs only for pull requests, never for pushes to main"


def test_refresh_runs_on_push_to_main_and_on_a_schedule() -> None:
    # ADR 0006 (amended): merges publish right away, and the schedule picks up Patch Tuesday base images
    triggers = workflows()[REFRESH_WORKFLOW]["on"]
    assert (triggers.get("push") or {}).get("branches") == ["main"], f"{REFRESH_WORKFLOW} must run on pushes to main"
    assert triggers.get("schedule"), f"{REFRESH_WORKFLOW} must keep its schedule for base image updates"


def test_refresh_runs_when_nanoserver_base_is_published() -> None:
    # ADR 0018: windows-nano-baseimages' nanoserver-base.yml sends this event type, so renaming it breaks the sender
    triggers = workflows()[REFRESH_WORKFLOW]["on"]
    assert (triggers.get("repository_dispatch") or {}).get("types") == ["nanoserver-base-published"]


class TestVariantPublishing:
    def test_shared_workflow_takes_tag_prefix_and_also_plain_tags(self) -> None:
        inputs = workflows()[REUSABLE_WORKFLOW]["on"]["workflow_call"]["inputs"]
        assert inputs["tag-prefix"]["default"] == ""
        assert inputs["also-plain-tags"]["default"] is False

    def test_publish_step_prefixes_tags_for_variants(self) -> None:
        (job,) = jobs(workflows()[REUSABLE_WORKFLOW]).values()
        publish = next(s["run"] for s in job["steps"] if "docker push" in s.get("run", ""))
        # ADR 0025: inputs reach the script through the job's environment, never expanded into it
        assert "$env:TAG_PREFIX" in publish and "$env:ALSO_PLAIN_TAGS" in publish
        env = job["env"]
        assert normalize_expression(env["TAG_PREFIX"]) == "inputs.tag-prefix"
        assert normalize_expression(env["ALSO_PLAIN_TAGS"]) == "inputs.also-plain-tags"

    @pytest.mark.parametrize("name", ["build-args", "variant", "tag-prefix", "also-plain-tags"])
    def test_refresh_passes_every_variant_input_through(self, name: str) -> None:
        refresh = jobs(workflows()[REFRESH_WORKFLOW])["refresh"]
        assert normalize_expression(str(refresh["with"].get(name, ""))) == f"matrix.{name}", (
            f"{REFRESH_WORKFLOW} must pass {name} from the detect matrix"
        )


# plans/codecov.md: fork code never runs with secrets, and the Codecov token goes only to the Codecov upload steps
@pytest.mark.parametrize("path", workflow_paths(), ids=lambda p: p.name)
def test_no_workflow_uses_pull_request_target(path) -> None:
    assert "pull_request_target" not in workflows()[path.name]["on"], (
        f"{path.name} uses pull_request_target, which runs fork code with the repository's secrets"
    )


CODECOV_TOKEN_STEPS = [
    (wf, job_id, step)
    for wf, job_id, job in JOBS
    for step in job.get("steps", [])
    if "CODECOV_TOKEN" in json.dumps(step)
]


def test_the_codecov_token_is_used() -> None:
    assert CODECOV_TOKEN_STEPS, "no step uploads to Codecov with CODECOV_TOKEN"


@pytest.mark.parametrize(
    ("wf", "job_id", "step"), CODECOV_TOKEN_STEPS, ids=[f"{w}:{j}:{s.get('name')}" for w, j, s in CODECOV_TOKEN_STEPS]
)
def test_the_codecov_token_goes_only_to_the_codecov_action(wf: str, job_id: str, step: dict) -> None:
    assert str(step.get("uses", "")).startswith("codecov/codecov-action@"), (
        f"{wf}:{job_id} step {step.get('name')!r} reads CODECOV_TOKEN but isn't the Codecov upload"
    )
    assert "CODECOV_TOKEN" not in json.dumps(step.get("env", {})) + str(step.get("run", "")), (
        f"{wf}:{job_id} must pass CODECOV_TOKEN only as the action's token input"
    )


def test_the_token_check_only_runs_by_hand_in_the_publish_environment() -> None:
    wf = workflows()[TOKEN_CHECK_WORKFLOW]
    assert set(wf["on"]) == {"workflow_dispatch"}, f"{TOKEN_CHECK_WORKFLOW} must only run when dispatched by hand"
    (job,) = jobs(wf).values()
    assert job.get("environment") == PUBLISH_ENVIRONMENT
    assert "docker push" not in json.dumps(job) and "DELETE" not in json.dumps(job), (
        f"{TOKEN_CHECK_WORKFLOW} must not change anything on Docker Hub"
    )


class TestDocsSyncWorkflow:
    @pytest.fixture(scope="class")
    def job(self) -> dict:
        (job,) = jobs(workflows()[DOCS_SYNC_WORKFLOW]).values()
        return job

    def test_only_runs_by_hand(self) -> None:
        assert set(workflows()[DOCS_SYNC_WORKFLOW]["on"]) == {"workflow_dispatch"}

    def test_only_runs_on_main_in_the_publish_environment(self, job: dict) -> None:
        assert job.get("environment") == PUBLISH_ENVIRONMENT
        assert normalize_expression(str(job.get("if", ""))) == "github.ref == 'refs/heads/main'"

    def test_only_updates_documentation(self, job: dict) -> None:
        text = json.dumps(job)
        assert "Publish-DockerHubDocs.ps1" in text
        assert "docker push" not in text and "DELETE" not in text, f"{DOCS_SYNC_WORKFLOW} must not push or delete"


class TestImageScan:
    """ADR 0025: the published images are scanned from GitHub-hosted runners, with no secrets."""

    def test_the_refresh_scans_what_it_published_without_secrets(self) -> None:
        scan = jobs(workflows()[REFRESH_WORKFLOW])["scan"]
        assert scan["uses"] == "./.github/workflows/scan-images.yml"
        assert "secrets" not in scan, "the scan reads public images; it must not get the Docker Hub secrets"
        assert "github.ref == 'refs/heads/main'" in scan["if"], "scan only what was published, and that is main"
        assert set(scan["needs"]) >= {"refresh"}, "scan after the refresh has published"
        assert scan["permissions"] == {"contents": "read", "security-events": "write"}

    def test_a_scan_finding_cannot_fail_the_refresh_notification(self) -> None:
        notify = jobs(workflows()[REFRESH_WORKFLOW])["notify"]
        assert "scan" not in notify["needs"], "the refresh issue reports the refresh, not the scan"

    def test_scan_images_is_callable_and_scheduled(self) -> None:
        triggers = workflows()["scan-images.yml"]["on"]
        assert {"workflow_call", "schedule", "workflow_dispatch", "pull_request"} <= set(triggers)
        assert "pull_request_target" not in triggers

    def test_scan_images_is_informational_on_pull_requests(self) -> None:
        text = (WORKFLOWS_DIR / "scan-images.yml").read_text(encoding="utf-8")
        assert "github.event_name == 'pull_request' && 'none' || 'high'" in text
        assert "Informational on pull requests" in text, "the summary must say a pull request's run only reports"


@pytest.mark.parametrize("path", sorted(WORKFLOWS_DIR.glob("*.yml")), ids=lambda p: p.name)
def test_cleanup_checks_a_containers_own_image(path) -> None:
    """Docker's ancestor filter also matches containers of images built on top of the named one. In
    windows-runner-fleet-images a cleanup that trusted the filter alone removed the live runners."""
    text = path.read_text(encoding="utf-8")
    filters = re.findall(r'--filter\s+"?ancestor=', text)
    checked = re.findall(
        r'--filter\s+"?ancestor=[^\n]*\|\s*Where-Object \{ \(docker inspect \$_ --format \'\{\{\.Config\.Image\}\}\'\) -eq',
        text,
    )
    assert len(checked) == len(filters), f"{path.name}: compare .Config.Image before removing what ancestor= finds"
