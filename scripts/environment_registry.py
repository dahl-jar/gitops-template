from pathlib import Path

import yaml


class EnvironmentFileError(Exception):
    pass


def load(path: Path) -> dict[str, object]:
    try:
        config = yaml.safe_load(path.read_text())
    except OSError as error:
        raise EnvironmentFileError(f"cannot read file: {error.strerror}") from error
    except yaml.YAMLError as error:
        raise EnvironmentFileError(f"cannot parse YAML: {error}") from error
    if not isinstance(config, dict):
        raise EnvironmentFileError("top level must be a mapping")
    return config


def read_app(path: Path) -> dict[str, object]:
    config = load(path)
    environments = config.get("environments")
    if not isinstance(environments, dict) or set(environments) != {"production"}:
        raise EnvironmentFileError(f"{path}: expected production settings only")
    config["environments"] = {**environments, "dev": load(path.parent / "dev" / path.name)}
    return config
