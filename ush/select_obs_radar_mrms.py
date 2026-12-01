#!/usr/bin/env python3
"""Select local MRMS elevation files across UTC date boundaries."""

import argparse
import re

from datetime import datetime, timedelta
from pathlib import Path


LEVELS = (
    "00.50", "01.00", "01.50", "02.00",
    "02.50", "03.00", "04.00", "05.00",
    "06.00", "07.00", "08.00", "09.00",
    "10.00",
)


def dates_between(lower, upper):
    """Yield UTC dates intersecting the selection window."""

    day = lower.date()

    while day <= upper.date():

        yield day.strftime("%Y%m%d")

        day += timedelta(days=1)


def select_mrms_files(
    analysis_time,
    data_root,
    levels=LEVELS,
    window=(-3, 3),
):
    """Return one closest MRMS file per requested elevation."""

    root = Path(data_root)

    if not root.is_absolute():
        raise ValueError("MRMS data_root must be absolute")

    if not root.is_dir():
        raise FileNotFoundError(root)

    if not isinstance(analysis_time, datetime):
        raise TypeError("Expected datetime analysis_time")

    if len(window) == 1:

        lower = analysis_time - timedelta(minutes=window[0])

        upper = analysis_time + timedelta(minutes=window[0])

    elif len(window) == 2:

        lower = analysis_time + timedelta(minutes=window[0])

        upper = analysis_time + timedelta(minutes=window[1])

    else:

        raise ValueError("Invalid MRMS time window")

    if lower >= upper:
        raise ValueError("Invalid MRMS time-window boundaries")

    requested = tuple(f"{float(level):05.2f}" for level in levels)

    if not requested or len(requested) != len(set(requested)):
        raise ValueError("Empty or duplicate MRMS elevation levels")

    inventory = {level: [] for level in requested}

    for day in dates_between(lower, upper):

        directory = root / day

        if not directory.is_dir():
            continue

        pattern = re.compile(
            rf"MRMS_MergedReflectivityQC_"
            rf"(\d{{2}}\.\d{{2}})_"
            rf"{day}-(\d{{6}})\.grib2\.gz"
        )

        for path in sorted(directory.iterdir()):

            match = pattern.fullmatch(path.name)

            if not match:
                continue

            if not path.is_file() or not path.stat().st_size:
                continue

            level, stamp = match.groups()

            if level not in inventory:
                continue

            observation_time = datetime.strptime(
                day + stamp,
                "%Y%m%d%H%M%S",
            )

            if lower <= observation_time < upper:

                inventory[level].append(
                    (observation_time, path)
                )

    missing = [
        level for level in requested
        if not inventory[level]
    ]

    if missing:

        raise ValueError(
            f"Incomplete MRMS stack for "
            f"{analysis_time:%Y%m%d%H%M}: "
            f"missing levels {missing}"
        )

    selected = []

    for level in requested:

        _, path = min(
            inventory[level],
            key=lambda item: (
                abs(item[0] - analysis_time),
                item[0],
                item[1].name,
            ),
        )

        selected.append(str(path))

    return selected


def main():

    parser = argparse.ArgumentParser(description=__doc__)

    parser.add_argument("cycle")

    parser.add_argument("data_root", type=Path)

    args = parser.parse_args()

    cycle = datetime.strptime(
        args.cycle,
        "%Y%m%d%H%M",
    )

    files = select_mrms_files(cycle, args.data_root)

    for path in files:
        print(path)

    print(f"[PASS] Selected {len(files)} MRMS elevation files")


if __name__ == "__main__":
    main()
