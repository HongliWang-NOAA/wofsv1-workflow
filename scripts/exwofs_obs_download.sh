#!/bin/bash
set -euo pipefail

: "${HOMEwofs:?Export HOMEwofs to the WoFS checkout}"
: "${OBS_SATELLITE_STAGE_ROOT:?Set by JWOFS_OBS_SATELLITE_DOWNLOAD}"

if (( $# > 1 )); then
    printf 'Usage: %s [CONFIG_YAML]\n' "${0##*/}" >&2
    exit 2
fi

config="${1:-${OBS_SATELLITE_CONFIG:-$HOMEwofs/parm/obs_satellite/config.satellite.yaml}}"
python="${OBS_SATELLITE_CONFIG_PYTHON:-$HOMEwofs/python_env/bin/python3}"
stage_script="$HOMEwofs/ush/stage_obs_satellite.sh"

cases="$("$python" - "$config" "${SLURM_ARRAY_TASK_ID:-}" <<'PY'
from datetime import datetime
import re
import sys

import yaml

path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as stream:
        config = yaml.safe_load(stream)

    goes_id = str(config["goes_id"])
    if not re.fullmatch(r"[0-9]{2}", goes_id):
        raise ValueError("goes_id must be a two-digit satellite ID")

    entries = config["cycles"]
    if not isinstance(entries, list) or not entries:
        raise ValueError("cycles must be a nonempty list")

    cycles = []
    for entry in entries:
        cycle = entry["time"]
        if not isinstance(cycle, str) or not re.fullmatch(r"[0-9]{12}", cycle):
            raise ValueError("quote each cycle time as YYYYMMDDHHMM")
        datetime.strptime(cycle, "%Y%m%d%H%M")

        expected = f"{cycle}/{goes_id}_1"
        if entry["staged_input_dir"] != expected:
            raise ValueError(f"{cycle}: staged_input_dir must be {expected}")
        cycles.append(cycle)

    if len(cycles) != len(set(cycles)):
        raise ValueError("cycle times must be unique")
except (OSError, KeyError, TypeError, ValueError, yaml.YAMLError) as exc:
    sys.exit(f"{path}: {exc}")

task_id = sys.argv[2]
if task_id:
    if not re.fullmatch(r"[0-9]+", task_id) or int(task_id) >= len(cycles):
        sys.exit(f"{path}: no configured cycle for array task {task_id}")
    cycles = [cycles[int(task_id)]]

print(goes_id, *cycles, sep="\n")
PY
)"

mapfile -t fields <<< "$cases"
exec bash "$stage_script" "${fields[@]}"
