#!/usr/bin/env python3
"""Generate a domain-specific radar configuration in DOMAIN_SETUP DATA."""

import os
import re
import subprocess
import sys
import tempfile

from pathlib import Path

import yaml

from validate_obs_radar_schedule import validate_schedule


def required(name):
    value = os.environ.get(name)

    if not value:
        raise ValueError(f"Missing environment variable: {name}")

    return value


def absolute_path(name):
    path = Path(required(name))

    if not path.is_absolute():
        raise ValueError(f"{name} must be absolute")

    return path


def main():

    home = absolute_path("HOMEwofs")
    data = absolute_path("DATA")
    comroot = absolute_path("COMROOT")
    com_domain = absolute_path("COMOUT_DOMAIN")

    dcom = absolute_path("RADAR_DCOM_ROOT")
    run_base = absolute_path("OBS_RADAR_RUN_ROOT_BASE")

    domain = required("region")
    cdate = required("CDATE")
    start = required("DA_START_CDATE")
    end = required("DA_END_CDATE")

    interval = int(required("cycleinterval"))
    padding = int(required("OBS_RADAR_SCAN_PADDING"))

    acquisition_mode = required("OBS_RADAR_ACQUISITION_MODE")

    if acquisition_mode not in ("archive", "download"):
        raise ValueError("Invalid radar acquisition mode")

    if not re.fullmatch(r"[A-Z0-9_]+", domain):
        raise ValueError(f"Invalid radar domain: {domain}")

    schedule = validate_schedule(
        cdate,
        start,
        end,
        interval,
        padding,
    )

    expected_domain = (
        comroot / f"wofs.{cdate[:8]}"
        / cdate[8:10] / domain
    )

    if com_domain != expected_domain:
        raise ValueError(
            f"Unexpected COM domain: {com_domain}"
        )

    radar_name = required("RADAR_CONFIG")
    runtime_name = required("RUNTIME_CONFIG")
    output_name = required("RADAR_CASE_CONFIG")

    if radar_name != f"radars_{cdate[:8]}_{domain}.sh":
        raise ValueError("Unexpected radar list filename")

    if runtime_name != f"realtime.cfg.{cdate[:8]}.{domain}":
        raise ValueError("Unexpected runtime filename")

    if output_name != "config.radar.yaml":
        raise ValueError("Unexpected radar YAML filename")

    radar_list = data / radar_name
    geometry = data / runtime_name

    # Read products generated in this job's private DATA.
    # The final COM directory does not need to exist yet.

    for path in (radar_list, geometry):

        if not path.is_file() or path.stat().st_size == 0:
            raise FileNotFoundError(
                f"Missing DOMAIN_SETUP product: {path}"
            )

    result = subprocess.run(
        [
            "/bin/bash",
            "-ec",
            'source "$1" >&2; printf "%s\\n" "${rad_name[@]}"',
            "bash",
            str(radar_list),
        ],
        capture_output=True,
        text=True,
        check=True,
    )

    stations = result.stdout.splitlines()

    if (
        not stations
        or len(stations) != len(set(stations))
        or any(
            not re.fullmatch(r"[A-Z][A-Z0-9]{3}", station)
            for station in stations
        )
    ):
        raise ValueError("Invalid generated radar station list")

    radar_python = absolute_path("WOFS_PYTHON")
    radar_source = home / "sorc/RADAR"

    radar_app_config = radar_source / "app.local.cfg"

    wdssii_worker = (
        radar_source
        / "wofs_radar/wdssii/runwdssii.py"
    )

    if not os.access(radar_python, os.X_OK):
        raise ValueError(f"Invalid radar Python: {radar_python}")

    for path in (radar_app_config, wdssii_worker):

        if not path.is_file() or path.stat().st_size == 0:
            raise FileNotFoundError(
                f"Missing radar resource: {path}"
            )

    raw = (
        dcom / "obs_radar" / cdate
        / domain / "raw"
    )

    # Preserve the schema used by the validated radar jobs.
    # All persistent paths refer to COM or DCOM, never DATA.

    config = {
        "radar_python": str(radar_python),
        "radar_source": str(radar_source),
        "radar_app_config": str(radar_app_config),
        "wdssii_worker": str(wdssii_worker),
        "interval_minutes": interval,
        "scan_padding_minutes": padding,
        "nexrad_root": str(raw / "NEXRAD"),
        "mrms_feed": str(raw / "MRMS" / "{}"),
        "download_command": [],
        "mrms_download": False,
        "cdate": cdate,
        "start": start,
        "end": end,
        "acquisition_mode": acquisition_mode,
        "publish_root": str(comroot),
        "run_root": str(run_base / cdate / domain),
        "domain": domain,
        "radar_list": str(com_domain / radar_name),
        "stations": stations,
        "domain_geometry": str(com_domain / runtime_name),
        "config_path": str(com_domain / output_name),
    }

    output = data / output_name

    if output.exists() or output.is_symlink():
        raise FileExistsError(output)

    temporary = None

    try:

        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=data,
            prefix=".config.radar.",
            delete=False,
        ) as stream:

            temporary = Path(stream.name)

            yaml.safe_dump(
                config,
                stream,
                sort_keys=False,
                default_flow_style=False,
            )

            stream.flush()
            os.fsync(stream.fileno())

        temporary.chmod(0o664)

        os.replace(temporary, output)

    finally:

        if temporary is not None:
            temporary.unlink(missing_ok=True)

    print("===== OBS_RADAR configuration =====")
    print(f"Domain       : {domain}")
    print(f"CDATE        : {cdate}")
    print(f"Start        : {start}")
    print(f"End          : {end}")
    print(f"Interval     : {interval} minutes")
    print(f"Cycles       : {schedule['num_cycles']}")
    print(f"Stations     : {len(stations)}")
    print(f"Acquisition  : {acquisition_mode}")
    print(f"DCOM         : {raw}")
    print(f"COM          : {com_domain}")
    print(f"[PASS] Created {output}")


if __name__ == "__main__":

    try:
        main()

    except (
        ValueError,
        KeyError,
        OSError,
        subprocess.CalledProcessError,
        yaml.YAMLError,
    ) as error:

        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
