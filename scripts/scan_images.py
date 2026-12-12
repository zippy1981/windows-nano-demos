"""Plan and prepare the scan of the published images (.github/workflows/scan-images.yml, ADR 0025).

    uv run python scripts/scan_images.py matrix [--versions 2025] [--images windows-nano-php,windows-nano-go]
    uv run python scripts/scan_images.py layers --image windows-nano-php --tag 2025 --out DIR [--github-output]

`matrix` lists what to scan. It reuses scripts/refresh_matrix.py's discovery of the caller workflows, so a new image,
variant or Windows version is scanned with no edit here: one entry per image variant and Windows version, with the moving
tag that image-refresh.yml publishes (`<ver>` or `<tag-prefix>-<ver>`, ADR 0005).

`layers` reads the published tag from Docker Hub and splits it at its base. The tag's `base.name` and `base.digest` labels
(written by build-windows-image.yml's publish step) name the base image it was built on. Layers up to there are the base's
(Windows, and nanoserver-base's tools); layers after it are what this image adds, and that is what the scan gates on. It
writes DIR/our-layers.json (the diff IDs of the layers this image adds) and says whether the base is still current.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path
from typing import Any

import refresh_matrix as rm

BASE_NAME_LABEL = "org.opencontainers.image.base.name"
CREATED_LABEL = "org.opencontainers.image.created"
FROM_BASE = re.compile(r"^FROM \$\{BASE_IMAGE\}\s*$", re.MULTILINE)


class ScanError(RuntimeError):
    """The published image isn't what the scan expects, so a human should look."""


class ImageRegistries(rm.Registries):
    """rm.Registries, plus reading an image's manifest digest and config by tag or digest."""

    def image_config(self, reference: str) -> tuple[str, Any] | None:
        """(manifest digest, config) of `zippy1981/<name>:<tag>`, `...@sha256:<digest>` or an MCR image. None: not published."""
        name, separator, rest = reference.partition("@")
        if separator:
            # base.name labels read `repository:tag`; the digest says which image, so the tag is dropped
            name = name.rpartition(":")[0] if ":" in name.rpartition("/")[2] else name
        else:
            name, _, rest = reference.rpartition(":")
        if reference.startswith(rm.MCR_PREFIX):
            return self._config(rm.MCR_REGISTRY, name.removeprefix(rm.MCR_PREFIX), rest, {})
        if not reference.startswith(f"{rm.DOCKER_HUB_NAMESPACE}/"):
            raise rm.RegistryError(
                f"only {rm.DOCKER_HUB_NAMESPACE}/ and mcr.microsoft.com/ images are supported: {reference}"
            )
        headers = self._hub_headers(name)
        return self._config(rm.HUB_REGISTRY, name, rest, headers, rm.hub_not_published) if headers else None


def anchor_line(root: Path, context: str) -> int:
    """The line of the Dockerfile's final `FROM ${BASE_IMAGE}`, where code scanning shows what this image adds."""
    text = (root / context / "Dockerfile").read_text(encoding="utf-8")
    matches = list(FROM_BASE.finditer(text))
    return text.count("\n", 0, matches[-1].start()) + 1 if matches else 1


def matrix(
    specs: list[rm.ImageSpec],
    root: Path = rm.REPO_ROOT,
    versions: set[str] | None = None,
    images: set[str] | None = None,
) -> dict[str, list[dict[str, str]]]:
    """One leg per published tag: every image variant and Windows version its caller workflow builds."""
    legs = []
    for spec in specs:
        if images is not None and spec.image not in images:
            continue
        for version in spec.bases:
            if versions is not None and version not in versions:
                continue
            tag = spec.published_tag(version)
            legs.append(
                {
                    "name": f"{spec.image}:{tag}",
                    "image": spec.image,
                    "tag": tag,
                    "windows-version": version,
                    "dockerfile": f"{spec.context}/Dockerfile",
                    "line": str(anchor_line(root, spec.context)),
                }
            )
    return {"include": legs}


def split_layers(image: str, tag: str, registries: ImageRegistries) -> dict[str, Any] | None:
    """Split a published tag at its base. None if the tag isn't published."""
    repository = f"{rm.DOCKER_HUB_NAMESPACE}/{image}"
    found = registries.image_config(f"{repository}:{tag}")
    if found is None:
        return None
    digest, config = found
    labels = (config.get("config") or {}).get("Labels") or {}
    layers = (config.get("rootfs") or {}).get("diff_ids") or []
    result: dict[str, Any] = {
        "ref": f"docker.io/{repository}@{digest}",
        "created": labels.get(CREATED_LABEL, ""),
        "revision": labels.get(rm.REVISION_LABEL, ""),
        "layers": len(layers),
        "split": False,
        "added": [],
        "base": "",
        "base_current": None,
    }
    base_name, base_digest = labels.get(BASE_NAME_LABEL, ""), labels.get(rm.BASE_DIGEST_LABEL, "")
    if not base_name or not base_digest.startswith("sha256:"):
        return result
    base = registries.image_config(f"{base_name}@{base_digest}")
    if base is None:
        raise ScanError(f"{image}:{tag} was built on {base_name}@{base_digest}, which is no longer in its registry")
    base_layers = (base[1].get("rootfs") or {}).get("diff_ids") or []
    if layers[: len(base_layers)] != base_layers:
        raise ScanError(f"{image}:{tag}'s layers don't start with those of its base {base_name}@{base_digest}")
    result.update(
        split=True,
        added=layers[len(base_layers) :],
        base=f"{base_name}@{base_digest}",
        base_name=base_name,
        base_layers=len(base_layers),
        base_current=registries.base(base_name).digest == base_digest,
    )
    return result


def summary(name: str, result: dict[str, Any] | None) -> list[str]:
    """The Markdown lines the scan's summary opens with."""
    if result is None:
        return [f"### {name}", "", "Not published on Docker Hub (yet), so there is nothing to scan."]
    lines = [
        f"### {name}",
        "",
        f"- Image: `{result['ref']}`, built {result['created'] or '?'} from {result['revision'] or '?'}",
    ]
    if not result["split"]:
        lines.append(
            "- **No base labels**, so the layers can't be split: the whole image is scanned and findings are only reported."
        )
        return lines
    lines.append(f"- Base: `{result['base']}`, plus {len(result['added'])} layers this image adds")
    if result["base_current"]:
        lines.append(f"- The base is the current `{result['base_name']}`.")
    else:
        lines.append(f"- **The base is out of date**: `{result['base_name']}` has moved since this image was built.")
    return lines


def write_outputs(name: str, result: dict[str, Any] | None, out: Path) -> list[str]:
    """Write our-layers.json and the step outputs, and return the annotation lines to print."""
    out.mkdir(parents=True, exist_ok=True)
    notes = []
    if result is None:
        notes.append(f"::notice title=Not published ({name})::{name} isn't on Docker Hub yet, so it isn't scanned")
    else:
        (out / "our-layers.json").write_text(json.dumps(result["added"]), encoding="utf-8")
        if result["split"] and not result["base_current"]:
            notes.append(
                f"::warning title=Stale base ({name})::Built on {result['base']}, but {result['base_name']} has moved since. "
                "The next image refresh rebuilds it."
            )
        if not result["split"]:
            notes.append(
                f"::warning title=No base labels ({name})::the layers can't be split, so the whole image is only reported"
            )
    return notes


def parse_set(value: str) -> set[str] | None:
    """A comma-separated or JSON-list option as a set; empty means no filter."""
    value = value.strip()
    if not value:
        return None
    items = json.loads(value) if value.startswith("[") else value.split(",")
    return {str(item).strip() for item in items if str(item).strip()} or None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    plan = commands.add_parser("matrix", help="print the workflow's matrix as JSON")
    plan.add_argument("--versions", default="", help="only these Windows versions, comma-separated (default: all)")
    plan.add_argument("--images", default="", help="only these images, comma-separated or a JSON list (default: all)")
    layers = commands.add_parser("layers", help="split a published tag at its base")
    layers.add_argument("--image", required=True)
    layers.add_argument("--tag", required=True)
    layers.add_argument("--out", type=Path, required=True)
    layers.add_argument(
        "--github-output",
        action="store_true",
        help="write ref=, published= and split= to $GITHUB_OUTPUT and the summary",
    )
    args = parser.parse_args(argv)

    try:
        if args.command == "matrix":
            plan_legs = matrix(rm.discover_images(), versions=parse_set(args.versions), images=parse_set(args.images))
            print(json.dumps(plan_legs, separators=(",", ":")))
            return 0
        name = f"{args.image}:{args.tag}"
        result = split_layers(args.image, args.tag, ImageRegistries())
        notes = write_outputs(name, result, args.out)
    except (ScanError, rm.RegistryError, ValueError) as error:
        print(f"::error::{error}")
        return 1
    print("\n".join([*summary(name, result), *notes]))
    if args.github_output:
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            output.write(f"published={'true' if result else 'false'}\n")
            output.write(f"split={'true' if result and result['split'] else 'false'}\n")
            output.write(f"ref={result['ref'] if result else ''}\n")
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as step_summary:
            step_summary.write("\n".join(summary(name, result)) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
