"""Tests for scripts/scan_images.py: which published images the scan covers, and where each one's layers split."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import pytest
import refresh_matrix as rm
import scan_images as si

HUB = "https://registry-1.docker.io/v2"
MCR = "https://mcr.microsoft.com/v2"
BASE = "zippy1981/nanoserver-base:ltsc2025"
DIGEST = "sha256:" + "b" * 64
BASE_LAYERS = [f"sha256:base{i}" for i in range(3)]
OUR_LAYERS = [f"sha256:ours{i}" for i in range(2)]


def image_config(layers: list[str], labels: dict[str, str] | None = None) -> dict[str, Any]:
    return {"config": {"Labels": labels}, "rootfs": {"diff_ids": layers}}


class FakeRegistries(si.ImageRegistries):
    """Published images by reference, and the base's current digest."""

    def __init__(self, images: dict[str, tuple[str, Any] | None], current: str = DIGEST) -> None:
        super().__init__(fetch=lambda url, headers: (500, {}, b""))
        self.images = images
        self.current = current

    def image_config(self, reference: str) -> tuple[str, Any] | None:
        return self.images.get(reference)

    def base(self, reference: str) -> rm.BaseImage:
        return rm.BaseImage(reference, self.current, "10.0.26100.1")


def published(labels: dict[str, str] | None = None, layers: list[str] | None = None) -> dict[str, tuple[str, Any]]:
    labels = {si.BASE_NAME_LABEL: BASE, rm.BASE_DIGEST_LABEL: DIGEST} if labels is None else labels
    return {
        "zippy1981/windows-nano-php:2025": ("sha256:image", image_config(layers or BASE_LAYERS + OUR_LAYERS, labels)),
        f"{BASE}@{DIGEST}": ("sha256:base", image_config(BASE_LAYERS)),
    }


# --- the matrix ---------------------------------------------------------------------------------------------------


def test_matrix_has_one_leg_per_variant_and_windows_version() -> None:
    specs = rm.discover_images()
    legs = si.matrix(specs)["include"]
    assert len(legs) == sum(len(spec.bases) for spec in specs)
    assert len({leg["name"] for leg in legs}) == len(legs), "every leg is a distinct image:tag"


@pytest.mark.parametrize("spec", rm.discover_images(), ids=lambda spec: f"{spec.image}:{spec.tag_prefix}")
def test_every_image_variant_is_scanned_under_the_tag_the_refresh_publishes(spec: rm.ImageSpec) -> None:
    legs = [leg for leg in si.matrix([spec])["include"]]
    assert [leg["tag"] for leg in legs] == [spec.published_tag(version) for version in spec.bases]
    for leg in legs:
        assert leg["image"] == spec.image
        assert (rm.REPO_ROOT / leg["dockerfile"]).is_file()
        line = (rm.REPO_ROOT / leg["dockerfile"]).read_text(encoding="utf-8").splitlines()[int(leg["line"]) - 1]
        assert line == "FROM ${BASE_IMAGE}", "findings are anchored at the final FROM of the Dockerfile"


def test_matrix_can_be_narrowed_by_version_and_image() -> None:
    specs = rm.discover_images()
    legs = si.matrix(specs, versions={"2025"}, images={"windows-nano-php", "windows-nano-go"})["include"]
    assert {leg["windows-version"] for leg in legs} == {"2025"}
    assert {leg["image"] for leg in legs} == {"windows-nano-php", "windows-nano-go"}
    assert {leg["tag"] for leg in legs if leg["image"] == "windows-nano-go"} == {
        "1.27.5-2025",
        "1.26.12-2025",
        "1.27.5-cgo-2025",
    }


def test_anchor_line_defaults_to_the_first_line_without_a_final_from(tmp_path: Path) -> None:
    (tmp_path / "ctx").mkdir()
    (tmp_path / "ctx" / "Dockerfile").write_text("FROM scratch\n", encoding="utf-8")
    assert si.anchor_line(tmp_path, "ctx") == 1


@pytest.mark.parametrize(
    ("value", "expected"),
    [("", None), (" ", None), ("a, b", {"a", "b"}), ('["a", "b"]', {"a", "b"}), ("[]", None), ("a,,b", {"a", "b"})],
)
def test_parse_set(value: str, expected: set[str] | None) -> None:
    assert si.parse_set(value) == expected


# --- splitting at the base ------------------------------------------------------------------------------------------


def test_layers_after_the_base_are_what_the_image_adds() -> None:
    result = si.split_layers("windows-nano-php", "2025", FakeRegistries(published()))
    assert result["split"] is True
    assert result["added"] == OUR_LAYERS
    assert result["base_layers"] == len(BASE_LAYERS)
    assert result["base_current"] is True
    assert result["ref"] == "docker.io/zippy1981/windows-nano-php@sha256:image"


def test_a_moved_base_is_reported_not_fatal() -> None:
    result = si.split_layers("windows-nano-php", "2025", FakeRegistries(published(), current="sha256:newer"))
    assert result["split"] is True
    assert result["base_current"] is False


def test_an_image_that_isnt_published_is_none() -> None:
    assert si.split_layers("windows-nano-php", "2025", FakeRegistries({})) is None


def test_an_image_without_base_labels_is_not_split() -> None:
    result = si.split_layers("windows-nano-php", "2025", FakeRegistries(published(labels={})))
    assert result["split"] is False
    assert result["added"] == []


def test_a_base_that_left_the_registry_is_an_error() -> None:
    images = published()
    del images[f"{BASE}@{DIGEST}"]
    with pytest.raises(si.ScanError, match="no longer in its registry"):
        si.split_layers("windows-nano-php", "2025", FakeRegistries(images))


def test_an_image_that_doesnt_start_with_its_base_is_an_error() -> None:
    with pytest.raises(si.ScanError, match="don't start with"):
        si.split_layers("windows-nano-php", "2025", FakeRegistries(published(layers=["sha256:other", *OUR_LAYERS])))


# --- reading the registries -----------------------------------------------------------------------------------------


def scripted(responses: dict[str, tuple[int, dict[str, str], object]]) -> rm.Fetch:
    def fetch(url: str, headers: dict[str, str]) -> tuple[int, dict[str, str], bytes]:
        status, response_headers, body = responses[url]
        return status, response_headers, json.dumps(body).encode()

    return fetch


def hub_token(repository: str) -> str:
    return f"https://auth.docker.io/token?service=registry.docker.io&scope=repository:{repository}:pull"


@pytest.mark.parametrize(
    "reference",
    ["zippy1981/nanoserver-base:ltsc2025@sha256:abc", "zippy1981/nanoserver-base@sha256:abc"],
    ids=["tag and digest, as base.name and base.digest label them", "digest only"],
)
def test_image_config_reads_a_base_by_digest(reference: str) -> None:
    registries = si.ImageRegistries(
        scripted(
            {
                hub_token("zippy1981/nanoserver-base"): (200, {}, {"token": "t"}),
                f"{HUB}/zippy1981/nanoserver-base/manifests/sha256:abc": (
                    200,
                    {"docker-content-digest": "sha256:abc"},
                    {"mediaType": "application/vnd.oci.image.manifest.v1+json", "config": {"digest": "sha256:cfg"}},
                ),
                f"{HUB}/zippy1981/nanoserver-base/blobs/sha256:cfg": (200, {}, image_config(BASE_LAYERS)),
            }
        )
    )
    digest, config = registries.image_config(reference)
    assert digest == "sha256:abc"
    assert config["rootfs"]["diff_ids"] == BASE_LAYERS


def test_image_config_reads_an_mcr_image_by_digest() -> None:
    registries = si.ImageRegistries(
        scripted(
            {
                f"{MCR}/windows/servercore/manifests/sha256:abc": (
                    200,
                    {"docker-content-digest": "sha256:abc"},
                    {"mediaType": "application/vnd.oci.image.manifest.v1+json", "config": {"digest": "sha256:cfg"}},
                ),
                f"{MCR}/windows/servercore/blobs/sha256:cfg": (200, {}, image_config(BASE_LAYERS)),
            }
        )
    )
    digest, _ = registries.image_config("mcr.microsoft.com/windows/servercore:ltsc2025-amd64@sha256:abc")
    assert digest == "sha256:abc"


def test_image_config_of_an_unpublished_tag_is_none() -> None:
    never_pushed = {"errors": [{"code": "UNAUTHORIZED", "message": "authentication required"}]}
    registries = si.ImageRegistries(
        scripted(
            {
                hub_token("zippy1981/windows-nano-x"): (200, {}, {"token": "t"}),
                f"{HUB}/zippy1981/windows-nano-x/manifests/2025": (401, {}, never_pushed),
            }
        )
    )
    assert registries.image_config("zippy1981/windows-nano-x:2025") is None


def test_image_config_without_a_pull_token_is_none() -> None:
    registries = si.ImageRegistries(scripted({hub_token("zippy1981/windows-nano-x"): (404, {}, {})}))
    assert registries.image_config("zippy1981/windows-nano-x:2025") is None


def test_image_config_only_reads_this_accounts_and_microsofts_images() -> None:
    with pytest.raises(rm.RegistryError, match="only"):
        si.ImageRegistries(scripted({})).image_config("docker.io/library/ubuntu:24.04")


# --- the summary and outputs ------------------------------------------------------------------------------------------


def split_result(current: bool = True) -> dict[str, Any]:
    return si.split_layers(
        "windows-nano-php", "2025", FakeRegistries(published(), current=DIGEST if current else "sha256:n")
    )


def test_summary_says_when_the_base_is_current_or_stale() -> None:
    assert any("is the current" in line for line in si.summary("x:1", split_result()))
    assert any("out of date" in line for line in si.summary("x:1", split_result(current=False)))


def test_summary_of_an_unpublished_and_an_unsplit_image() -> None:
    assert "Not published" in " ".join(si.summary("x:1", None))
    unsplit = si.split_layers("windows-nano-php", "2025", FakeRegistries(published(labels={})))
    assert "No base labels" in " ".join(si.summary("x:1", unsplit))


def test_write_outputs_writes_the_layers_and_annotates_problems(tmp_path: Path) -> None:
    assert si.write_outputs("x:1", split_result(), tmp_path) == []
    assert json.loads((tmp_path / "our-layers.json").read_text(encoding="utf-8")) == OUR_LAYERS
    (stale,) = si.write_outputs("x:1", split_result(current=False), tmp_path)
    assert stale.startswith("::warning title=Stale base")
    (unsplit,) = si.write_outputs(
        "x:1", si.split_layers("windows-nano-php", "2025", FakeRegistries(published(labels={}))), tmp_path
    )
    assert "No base labels" in unsplit
    (missing,) = si.write_outputs("x:1", None, tmp_path / "other")
    assert missing.startswith("::notice")


# --- main ---------------------------------------------------------------------------------------------------------------


def test_main_prints_the_matrix(capsys: pytest.CaptureFixture[str]) -> None:
    assert si.main(["matrix", "--versions", "2025", "--images", "windows-nano-php"]) == 0
    (leg,) = json.loads(capsys.readouterr().out)["include"]
    assert leg["name"] == "windows-nano-php:2025"


def test_main_layers_writes_step_outputs(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setattr(si, "ImageRegistries", lambda: FakeRegistries(published()))
    output, step_summary = tmp_path / "output", tmp_path / "summary"
    monkeypatch.setenv("GITHUB_OUTPUT", str(output))
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(step_summary))
    argv = ["layers", "--image", "windows-nano-php", "--tag", "2025", "--out", str(tmp_path / "out"), "--github-output"]
    assert si.main(argv) == 0
    assert output.read_text(encoding="utf-8").splitlines() == [
        "published=true",
        "split=true",
        "ref=docker.io/zippy1981/windows-nano-php@sha256:image",
    ]
    assert "layers this image adds" in step_summary.read_text(encoding="utf-8")
    assert "layers this image adds" in capsys.readouterr().out


def test_main_layers_of_an_unpublished_image_succeeds_with_published_false(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    monkeypatch.setattr(si, "ImageRegistries", lambda: FakeRegistries({}))
    output = tmp_path / "output"
    monkeypatch.setenv("GITHUB_OUTPUT", str(output))
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "summary"))
    argv = ["layers", "--image", "windows-nano-php", "--tag", "2025", "--out", str(tmp_path / "out"), "--github-output"]
    assert si.main(argv) == 0
    assert "published=false" in output.read_text(encoding="utf-8")


@pytest.mark.parametrize("error", [si.ScanError("bad layers"), rm.RegistryError("down")])
def test_main_layers_reports_errors_as_annotations(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str], error: Exception
) -> None:
    def failing(*args: object) -> None:
        raise error

    monkeypatch.setattr(si, "ImageRegistries", lambda: FakeRegistries({}))
    monkeypatch.setattr(si, "split_layers", failing)
    argv = ["layers", "--image", "windows-nano-php", "--tag", "2025", "--out", str(tmp_path)]
    assert si.main(argv) == 1
    assert capsys.readouterr().out.startswith("::error::")
