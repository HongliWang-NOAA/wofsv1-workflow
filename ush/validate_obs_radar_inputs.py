#!/usr/bin/env python3
"""Validate existing WoFS NEXRAD and MRMS raw observations."""

import argparse
import gzip
import re
import shutil
import subprocess

from datetime import datetime, timedelta
from pathlib import Path

import yaml


LEVELS = (
    "00.50", "01.00", "01.50", "02.00",
    "02.50", "03.00", "04.00", "05.00",
    "06.00", "07.00", "08.00", "09.00",
    "10.00",
)

TIME_FORMAT = "%Y%m%d%H%M"


def parse_time(value, length):
    """Require a quoted, valid UTC timestamp."""

    if (
        not isinstance(value, str)
        or not re.fullmatch(rf"\d{{{length}}}", value)
    ):
        raise ValueError(f"Invalid timestamp: {value!r}")

    fmt = "%Y%m%d%H" if length == 10 else TIME_FORMAT

    return datetime.strptime(value, fmt)


def dates_between(first, last):
    """Return all UTC dates intersecting a time window."""

    day = first.date()

    while day <= last.date():
        yield day.strftime("%Y%m%d")
        day += timedelta(days=1)


def valid_file(path):
    return path.is_file() and path.stat().st_size > 0


def validate_mrms_binary(path):
    """Check gzip integrity and the GRIB2 indicator section."""

    with gzip.open(path, "rb") as stream:

        header = stream.read(16)

        if (
            len(header) != 16
            or header[:4] != b"GRIB"
            or header[7] != 2
        ):
            raise ValueError(f"Invalid GRIB2 header: {path}")

        # Read through EOF to validate gzip CRC and length.
        with open("/dev/null", "wb") as sink:
            shutil.copyfileobj(stream, sink)


def validate_inputs(case, raw_root):
    """Validate a prepared radar case without modifying inputs."""

    domain = case["domain"]
    cdate = case["cdate"]

    if (
        not isinstance(domain, str)
        or not re.fullmatch(r"[A-Z0-9_]+", domain)
    ):
        raise ValueError(f"Invalid domain: {domain!r}")

    initialization = parse_time(cdate, 10)

    start = parse_time(case["start"], 12)
    end = parse_time(case["end"], 12)

    interval = case["interval_minutes"]
    padding = case["scan_padding_minutes"]

    if type(interval) is not int or interval <= 0:
        raise ValueError("Invalid interval_minutes")

    if type(padding) is not int or padding < 0:
        raise ValueError("Invalid scan_padding_minutes")

    if start < initialization or end < start:
        raise ValueError("Invalid analysis time range")

    if (end - start).total_seconds() % (interval * 60):
        raise ValueError("Analysis schedule is not aligned")

    stations = case["stations"]

    if (
        not isinstance(stations, list)
        or not stations
        or any(
            not isinstance(site, str)
            or not re.fullmatch(r"[A-Z][A-Z0-9]{3}", site)
            for site in stations
        )
        or len(stations) != len(set(stations))
    ):
        raise ValueError("Invalid or duplicate radar stations")

    # Confirm the case YAML agrees with DOMAIN_SETUP.
    radar_list = Path(case["radar_list"])

    if not radar_list.is_absolute() or not radar_list.is_file():
        raise FileNotFoundError(radar_list)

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

    if result.stdout.splitlines() != stations:
        raise ValueError(
            f"Case station list differs from {radar_list}"
        )

    raw_root = Path(raw_root)

    if not raw_root.is_absolute():
        raise ValueError("raw_root must be an absolute path")

    nexrad = raw_root / "NEXRAD"
    mrms = raw_root / "MRMS"

    for root in (raw_root, nexrad, mrms):
        if not root.is_dir():
            raise FileNotFoundError(root)

    lower = start - timedelta(minutes=padding)
    upper = end + timedelta(minutes=padding)

    window = timedelta(minutes=3)

    cycles = []
    stamp = start

    while stamp <= end:
        cycles.append(stamp)
        stamp += timedelta(minutes=interval)

    nexrad_days = list(dates_between(lower, upper))

    mrms_days = list(
        dates_between(start - window, end + window)
    )

    print("===== RADAR INPUT VALIDATION =====")
    print("Domain         :", domain)
    print("CDATE          :", cdate)
    print("Analysis start :", start)
    print("Analysis end   :", end)
    print("Cycles         :", len(cycles))
    print("Stations       :", len(stations))
    print("NEXRAD dates   :", nexrad_days)
    print("MRMS dates     :", mrms_days)
    print("Raw root       :", raw_root)

    # ---------------------------------------------------------------
    # NEXRAD inventory
    # ---------------------------------------------------------------

    print("\n===== NEXRAD VALIDATION =====")

    missing_nexrad = []
    total_scans = 0

    for station in stations:

        count = 0

        for day in nexrad_days:

            directory = nexrad / day / station

            if not directory.is_dir():
                continue

            pattern = re.compile(
                rf"{station}{day}_(\d{{6}})_V06"
            )

            for path in sorted(directory.iterdir()):

                match = pattern.fullmatch(path.name)

                if not match or not valid_file(path):
                    continue

                scan_time = datetime.strptime(
                    day + match[1],
                    "%Y%m%d%H%M%S",
                )

                if lower <= scan_time <= upper:
                    count += 1

        total_scans += count

        if count:
            print(f"[PASS] {station}: {count} scans")
        else:
            missing_nexrad.append(station)
            print(f"[MISSING] {station}: no eligible scans")

    # ---------------------------------------------------------------
    # MRMS inventory
    # ---------------------------------------------------------------

    print("\n===== MRMS INVENTORY =====")

    inventory = {level: [] for level in LEVELS}

    for day in mrms_days:

        directory = mrms / day

        if not directory.is_dir():
            print(f"[MISSING DIRECTORY] {directory}")
            continue

        pattern = re.compile(
            rf"MRMS_MergedReflectivityQC_"
            rf"(\d{{2}}\.\d{{2}})_"
            rf"{day}-(\d{{6}})\.grib2\.gz"
        )

        for path in sorted(directory.iterdir()):

            match = pattern.fullmatch(path.name)

            if not match or not valid_file(path):
                continue

            level, time_string = match.groups()

            if level not in inventory:
                continue

            scan_time = datetime.strptime(
                day + time_string,
                "%Y%m%d%H%M%S",
            )

            inventory[level].append((scan_time, path))

    # ---------------------------------------------------------------
    # MRMS analysis cycle coverage
    # ---------------------------------------------------------------

    print("\n===== MRMS CYCLE VALIDATION =====")

    missing_mrms = []
    selected_mrms = set()
    complete_cycles = 0

    for cycle in cycles:

        missing_levels = []

        for level in LEVELS:

            eligible = [
                (stamp, path)
                for stamp, path in inventory[level]
                if cycle - window <= stamp < cycle + window
            ]

            if not eligible:

                missing_levels.append(level)

                missing_mrms.append(
                    (cycle.strftime(TIME_FORMAT), level)
                )

                continue

            _, path = min(
                eligible,
                key=lambda item: (
                    abs(item[0] - cycle),
                    item[0],
                    item[1].name,
                ),
            )

            selected_mrms.add(path)

        available = len(LEVELS) - len(missing_levels)

        if missing_levels:

            print(
                f"[MISSING] {cycle:{TIME_FORMAT}}: "
                f"{available}/{len(LEVELS)} levels; "
                f"missing={','.join(missing_levels)}"
            )

        else:

            complete_cycles += 1

            print(
                f"[PASS] {cycle:{TIME_FORMAT}}: "
                f"{available}/{len(LEVELS)} levels"
            )

    # ---------------------------------------------------------------
    # MRMS binary integrity
    # ---------------------------------------------------------------

    print("\n===== MRMS BINARY INTEGRITY =====")

    for path in sorted(selected_mrms):
        validate_mrms_binary(path)

    print(
        f"[PASS] MRMS integrity: "
        f"{len(selected_mrms)}/{len(selected_mrms)}"
    )

    # ---------------------------------------------------------------
    # Final validation
    # ---------------------------------------------------------------

    required = len(cycles) * len(LEVELS)

    print("\n===== VALIDATION SUMMARY =====")

    print("Domain                   :", domain)
    print("Required stations        :", len(stations))
    print("Missing NEXRAD stations  :", len(missing_nexrad))
    print("NEXRAD scans             :", total_scans)
    print("Analysis cycles          :", len(cycles))
    print("Complete MRMS cycles     :", complete_cycles)
    print("Required MRMS selections :", required)
    print("Available MRMS selections:", required - len(missing_mrms))
    print("Missing MRMS selections  :", len(missing_mrms))
    print("Unique selected MRMS files:", len(selected_mrms))

    if missing_nexrad or missing_mrms:
        raise ValueError(
            "Incomplete radar archive: "
            f"missing stations={missing_nexrad}; "
            f"missing MRMS selections={missing_mrms}"
        )

    print("[PASS] Required radar inputs validated.")
    print("[PASS] No raw observation files modified.")

    return {
        "domain": domain,
        "stations": len(stations),
        "nexrad_scans": total_scans,
        "cycles": len(cycles),
        "mrms_selections": required,
        "mrms_files": len(selected_mrms),
    }


def main():

    parser = argparse.ArgumentParser(description=__doc__)

    parser.add_argument("config", type=Path)

    parser.add_argument(
        "--raw-root",
        type=Path,
        required=True,
    )

    args = parser.parse_args()

    case = yaml.safe_load(args.config.read_text())

    validate_inputs(case, args.raw_root)


if __name__ == "__main__":
    main()
