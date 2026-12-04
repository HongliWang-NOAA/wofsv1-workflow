#!/usr/bin/env python3
"""
Generate a case-specific OBS_SATELLITE YAML configuration.

The generated configuration is compatible with:
    JWOFS_OBS_SATELLITE_DOWNLOAD
    JWOFS_OBS_SATELLITE

No satellite data are downloaded and no jobs are submitted.
"""

import argparse
import fcntl
import os
import re
import sys
import tempfile

from datetime import datetime, timedelta
from pathlib import Path

import yaml


HOMEWOFS = Path(__file__).resolve().parents[1]

DEFAULT_TEMPLATE = (
    HOMEWOFS / "parm" / "obs_satellite" / "config.template.yaml"
)


def parse_args():
    parser = argparse.ArgumentParser(
        description="Prepare a WoFS satellite case YAML."
    )

    parser.add_argument(
        "--template",
        type=Path,
        default=DEFAULT_TEMPLATE,
        help="Satellite YAML template."
    )

    parser.add_argument(
        "--domain",
        required=True,
        help="WoFS domain, for example CSP, SE or NGP."
    )

    parser.add_argument(
        "--comroot",
        required=True,
        help="Absolute WoFS COM root directory."
    )

    parser.add_argument(
        "--validation-root",
        required=True,
        help="Absolute satellite validation/work root."
    )

    parser.add_argument(
        "--cycles",
        nargs="+",
        help="UTC cycle times in YYYYMMDDHHMM format."
    )

    parser.add_argument(
        "--goes-id",
        type=int,
        help="Override the GOES ID in the template."
    )

    parser.add_argument(
        "--check-grid",
        action="store_true",
        help="Require an existing nonempty GEOGRID file."
    )

    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Display configuration without writing files."
    )

    parser.add_argument(
        "--overwrite",
        action="store_true",
        help="Allow replacement of a different existing YAML."
    )

    # DOMAIN_SETUP satellite integration
    parser.add_argument("--domain-start-time")
    parser.add_argument("--cycle-end")
    parser.add_argument("--cycle-interval", type=int)
    parser.add_argument("--output")
    parser.add_argument("--domain-setup-config", type=Path)

    return parser.parse_args()


def validate_component(value, label):
    if not isinstance(value, str):
        raise ValueError(f"{label} must be a string")

    if not re.fullmatch(
        r"[A-Za-z0-9_-][A-Za-z0-9_.-]*", value
    ):
        raise ValueError(f"Invalid {label}: {value!r}")

    return value


def validate_absolute_path(value, label):
    if "\n" in value or "\r" in value:
        raise ValueError(f"Invalid {label}: {value!r}")

    path = Path(value)

    if not path.is_absolute():
        raise ValueError(f"{label} must be an absolute path")

    return path


def validate_cycles(cycles):
    seen = set()

    for cycle in cycles:

        if not re.fullmatch(r"[0-9]{12}", cycle):
            raise ValueError(
                f"Invalid cycle format: {cycle}; "
                "expected YYYYMMDDHHMM"
            )

        datetime.strptime(cycle, "%Y%m%d%H%M")

        if cycle in seen:
            raise ValueError(f"Duplicate cycle: {cycle}")

        seen.add(cycle)

    if not cycles:
        raise ValueError("Empty observation cycle list")

    return cycles


def resolve_cycles(args):
    if args.cycles is not None:
        if args.cycle_end is not None or args.cycle_interval is not None:
            raise ValueError(
                "Do not combine explicit and automatic cycles"
            )

        cycles = validate_cycles(args.cycles)

        if args.domain_start_time is None:
            if len({c[:10] for c in cycles}) != 1:
                raise ValueError(
                    "Multiple hours require --domain-start-time"
                )

            return cycles, cycles[0][:10]

    domain_start = args.domain_start_time

    if not domain_start or not re.fullmatch(
        r"[0-9]{10}", domain_start
    ):
        raise ValueError(
            "Specify --domain-start-time as YYYYMMDDHH"
        )

    start = datetime.strptime(domain_start, "%Y%m%d%H")

    if args.cycles is None:

        if not args.cycle_end or not re.fullmatch(
            r"[0-9]{12}", args.cycle_end
        ):
            raise ValueError(
                "Specify --cycle-end as YYYYMMDDHHMM"
            )

        end = datetime.strptime(
            args.cycle_end, "%Y%m%d%H%M"
        )

        interval = args.cycle_interval

        if interval is None or interval <= 0 or 60 % interval:
            raise ValueError("Invalid cycle interval")

        duration = int(
            (end - start).total_seconds() / 60
        )

        if duration < 0 or duration % interval:
            raise ValueError("Invalid cycling endpoint")

        cycles = [
            (start + timedelta(minutes=i)).strftime(
                "%Y%m%d%H%M"
            )
            for i in range(0, duration + 1, interval)
        ]

    for cycle in cycles:
        if datetime.strptime(cycle, "%Y%m%d%H%M") < start:
            raise ValueError(
                f"Cycle precedes domain initialization: {cycle}"
            )

    return validate_cycles(cycles), domain_start


def load_template(path):
    if not path.is_file():
        raise FileNotFoundError(f"Missing template: {path}")

    with path.open(encoding="utf-8") as stream:
        config = yaml.safe_load(stream)

    if not isinstance(config, dict):
        raise ValueError("Template must contain a YAML mapping")

    return config


def validate_products(config):
    products = config["products"]

    if not isinstance(products, dict):
        raise ValueError("products must be a YAML mapping")

    cwp = products["cwp"]
    abi = products["abi"]

    if type(cwp) is not bool or type(abi) is not bool:
        raise ValueError("products.cwp and products.abi must be boolean")

    if not (cwp or abi):
        raise ValueError("Enable at least one satellite product")

    if products.get("abi_sky_mode", "clear") not in ("clear", "all"):
        raise ValueError("abi_sky_mode must be clear or all")


def write_config(output, config, overwrite):
    output.parent.mkdir(parents=True, exist_ok=True)

    lock_path = output.parent / ".config.satellite.lock"

    with lock_path.open("a") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)

        if output.is_symlink():
            raise ValueError(
                f"Refusing to replace symbolic link: {output}"
            )

        if output.exists():

            with output.open(encoding="utf-8") as stream:
                existing = yaml.safe_load(stream)

            if existing == config:
                print(f"[PASS] Identical configuration exists: {output}")
                return

            if not overwrite:
                raise FileExistsError(
                    f"Different configuration already exists: {output}\n"
                    "Use --overwrite to replace it explicitly."
                )

        temporary = None

        try:
            with tempfile.NamedTemporaryFile(
                mode="w",
                encoding="utf-8",
                dir=output.parent,
                prefix=".config.satellite.",
                suffix=".tmp",
                delete=False
            ) as stream:

                temporary = Path(stream.name)

                yaml.safe_dump(
                    config,
                    stream,
                    sort_keys=False,
                    default_flow_style=False
                )

                stream.flush()
                os.fsync(stream.fileno())

            os.chmod(temporary, 0o644)
            os.replace(temporary, output)

        finally:
            if temporary is not None and temporary.exists():
                temporary.unlink()

        print(f"[PASS] Created: {output}")


def main():
    args = parse_args()

    config = load_template(args.template)

    if args.domain_setup_config is not None:
        settings = load_template(
            args.domain_setup_config
        )["obs_satellite"]

        if settings["enabled"] is not True:
            raise ValueError("Satellite processing is disabled")

        config["goes_id"] = settings["goes_id"]

        config["products"] = {
            "cwp": settings["cwp"],
            "abi": settings["abi"],
            "abi_sky_mode": settings["abi_sky_mode"],
        }

    domain = validate_component(args.domain, "domain")

    run = validate_component(
        config.get("run", "wofs"), "run"
    )

    version = validate_component(
        config.get("com_version", "v1.0"), "com_version"
    )

    comroot = validate_absolute_path(
        args.comroot, "com_root"
    )

    validation_root = validate_absolute_path(
        args.validation_root, "validation_root"
    )

    goes = (
        args.goes_id
        if args.goes_id is not None
        else config["goes_id"]
    )

    if not re.fullmatch(r"[0-9]{2}", str(goes)):
        raise ValueError("goes_id must be a two-digit satellite ID")

    goes = int(goes)

    cycles, domain_start = resolve_cycles(args)

    validate_products(config)

    config["domain"] = domain

    if args.domain_start_time is not None:
        config["domain_start_time"] = domain_start
    else:
        config.pop("domain_start_time", None)
    config["goes_id"] = goes
    config["run"] = run
    config["com_version"] = version
    config["com_root"] = str(comroot)
    config["validation_root"] = str(validation_root)

    config["cycles"] = [
        {
            "time": cycle,
            "staged_input_dir": f"{cycle}/{goes}_1"
        }
        for cycle in cycles
    ]

    pdy = domain_start[:8]
    cyc = domain_start[8:10]

    com_domain = (
        comroot
        / "wofs"
        / version
        / f"{run}.{pdy}"
        / cyc
        / domain
    )

    output = (
        validate_absolute_path(args.output, "output")
        if args.output is not None
        else com_domain / "config.satellite.yaml"
    )

    grid = (
        com_domain
        / "WPS"
        / "GEOGRID"
        / "geo_em.d01.nc"
    )

    if args.check_grid:
        if not grid.is_file() or grid.stat().st_size == 0:
            raise FileNotFoundError(
                f"Missing or empty GEOGRID file: {grid}"
            )

    print("===== OBS_SATELLITE case =====")
    print(f"Template        : {args.template}")
    print(f"Domain          : {domain}")
    print(f"Domain start    : {domain_start}")
    print(f"GOES ID         : {goes}")
    print(f"COMROOT         : {comroot}")
    print(f"Validation root : {validation_root}")
    print(f"GEOGRID         : {grid}")
    print(f"Number of cycles: {len(cycles)}")
    print(f"Output YAML     : {output}")
    print(f"Slurm array     : 0-{len(cycles) - 1}")

    for index, cycle in enumerate(cycles):
        print(f"  [{index}] {cycle}")

    if args.dry_run:
        print("\n===== Generated YAML (dry run) =====")

        print(
            yaml.safe_dump(
                config,
                sort_keys=False,
                default_flow_style=False
            ),
            end=""
        )

        print("[PASS] Dry run completed; no files written.")
        return

    write_config(output, config, args.overwrite)


if __name__ == "__main__":
    try:
        main()
    except (
        KeyError,
        TypeError,
        ValueError,
        OSError,
        yaml.YAMLError
    ) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
