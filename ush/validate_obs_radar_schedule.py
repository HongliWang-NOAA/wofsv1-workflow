#!/usr/bin/env python3
"""Validate WoFS radar analysis schedules across UTC dates."""

from datetime import datetime, timedelta
import re


def parse_timestamp(value, width, fmt):
    """Validate and parse a quoted UTC timestamp."""

    if (
        not isinstance(value, str)
        or not re.fullmatch(rf"[0-9]{{{width}}}", value)
    ):
        raise ValueError(
            f"Expected a quoted {width}-digit UTC timestamp: {value!r}"
        )

    return datetime.strptime(value, fmt)


def validate_schedule(
    cdate,
    start,
    end,
    interval_minutes,
    scan_padding_minutes=0,
):
    """Return a validated, inclusive radar analysis schedule."""

    initial = parse_timestamp(cdate, 10, "%Y%m%d%H")
    first = parse_timestamp(start, 12, "%Y%m%d%H%M")
    last = parse_timestamp(end, 12, "%Y%m%d%H%M")

    if (
        type(interval_minutes) is not int
        or interval_minutes < 1
        or 60 % interval_minutes != 0
    ):
        raise ValueError(
            "interval_minutes must be a positive integer dividing 60"
        )

    if (
        type(scan_padding_minutes) is not int
        or scan_padding_minutes < 0
    ):
        raise ValueError(
            "scan_padding_minutes must be a nonnegative integer"
        )

    if first < initial:
        raise ValueError(
            "Analysis start precedes initialization CDATE"
        )

    if last < first:
        raise ValueError(
            "Analysis end precedes analysis start"
        )

    step = timedelta(minutes=interval_minutes)

    if (first - initial) % step:
        raise ValueError(
            "Analysis start is not aligned with initialization CDATE"
        )

    if (last - first) % step:
        raise ValueError(
            "Analysis end is not aligned with the cycling interval"
        )

    count = (last - first) // step + 1

    cycles = tuple(
        first + i * step
        for i in range(count)
    )

    # The installed VR selector searches the current and previous
    # UTC dates, but not the following UTC date.
    #
    # Reject schedules whose pre-midnight analysis window would
    # require observations from the following UTC date.
    for cycle in cycles:
        if (
            cycle + timedelta(seconds=300)
        ).date() != cycle.date():
            raise ValueError(
                "VR selection window extends into the following "
                f"UTC date: {cycle:%Y%m%d%H%M}"
            )

    padding = timedelta(minutes=scan_padding_minutes)

    return {
        "initial": initial,
        "start": first,
        "end": last,
        "interval_minutes": interval_minutes,
        "scan_padding_minutes": scan_padding_minutes,
        "num_cycles": count,
        "cycles": cycles,
        "stamps": tuple(
            cycle.strftime("%Y%m%d%H%M")
            for cycle in cycles
        ),
        "scan_start": first - padding,
        "scan_end": last + padding,
    }
