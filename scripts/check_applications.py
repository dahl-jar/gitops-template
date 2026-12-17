from __future__ import annotations

import logging
from pathlib import Path

import yaml

ROOT = Path("platform/argocd/root-application.yaml")
DIRECTORIES = ("deploy", "platform")
DEV_ROOT = Path("environments/dev/argocd/application.yaml")
DEV_PATHS = "deploy/example-api-dev/application.yaml,platform/example-dev-cluster/application.yaml"
PROD_SELECTOR = {
    "recurse": True,
    "include": "{deploy/?*/application.yaml,platform/?*/application.yaml}",
    "exclude": "{*/*/*/*," + DEV_PATHS + "}",
}
DEV_SELECTOR = {
    "recurse": True,
    "include": "{" + DEV_PATHS + "}",
    "exclude": "*/*/*/*",
}


def check(path: Path, names: set[str]) -> None:
    app = yaml.safe_load(path.read_text())
    if app["kind"] != "Application" or app["metadata"]["namespace"] != "argocd":
        raise ValueError(f"{path}: expected an Application in argocd")
    name = app["metadata"]["name"]
    if name in names:
        raise ValueError(f"{path}: duplicate Application {name}")
    names.add(name)
    spec = app["spec"]
    if path in (ROOT, DEV_ROOT):
        branch, selector = ("prod", PROD_SELECTOR) if path == ROOT else ("dev", DEV_SELECTOR)
        source = spec["source"]
        if source["path"] != "." or source["directory"] != selector or source["targetRevision"] != branch:
            raise ValueError(f"{path}: root must select child Applications on {branch}")
        return
    paths = [source for source in spec.get("sources") or [spec["source"]] if "path" in source]
    if not paths:
        raise ValueError(f"{path}: missing local source")
    for source in paths:
        branch = "dev" if str(path) in DEV_PATHS.split(",") else "prod"
        if source["targetRevision"] != branch:
            raise ValueError(f"{path}: expected source branch {branch}")
        folder = Path(source["path"])
        if not folder.is_dir() or not folder.is_relative_to(path.parent) or ".." in folder.parts:
            raise ValueError(f"{path}: invalid source directory {folder}")
        if (folder / "kustomization.yaml").is_file():
            render = Path("out") / ("__".join(folder.parts) + ".yaml")
            if any(doc and doc.get("kind") == "Application" for doc in yaml.safe_load_all(render.read_text())):
                raise ValueError(f"{path}: {folder} renders an Application")
        elif folder == path.parent:
            excluded = source.get("directory", {}).get("exclude", "").strip("{}").split(",")
            if path.name not in excluded:
                raise ValueError(f"{path}: directory must exclude {path.name}")


def main() -> None:
    names: set[str] = set()
    check(ROOT, names)
    check(DEV_ROOT, names)
    for path in DEV_PATHS.split(","):
        if not Path(path).is_file():
            raise ValueError(f"Missing dev Application: {path}")
    for directory in DIRECTORIES:
        for folder in sorted(Path(directory).iterdir()):
            if folder.is_dir() and not (folder / "application.yaml").is_file():
                raise ValueError(f"{folder}: missing application.yaml")
        for path in sorted(Path(directory).rglob("application.yaml")):
            if len(path.parts) != 3:
                raise ValueError(f"{path}: outside the root Application selector")
            check(path, names)
    logging.info("Checked %d Applications", len(names))


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    main()
