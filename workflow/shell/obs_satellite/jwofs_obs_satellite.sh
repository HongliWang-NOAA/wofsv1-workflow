#!/bin/bash
#SBATCH -q debug
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --time=00:30:00
#SBATCH -o wofs_obs_satellite.%A_%a.out
#SBATCH -e wofs_obs_satellite.%A_%a.err
#SBATCH --job-name=wofs_obs_satellite
#SBATCH --account=wofs
#SBATCH --partition=u1-compute
#SBATCH --mem=8G
#SBATCH --array=0-2%3

set -euo pipefail

# Resolve HOMEwofs from the submission directory when submitted from the root.
if [[ -z "${HOMEwofs:-}" ]]; then
    submit_dir="${SLURM_SUBMIT_DIR:-$PWD}"
    if [[ ! -x "$submit_dir/jobs/JWOFS_OBS_SATELLITE" ]]; then
        printf 'ERROR: Submit from the WoFS repository root or export HOMEwofs.\n' >&2
        exit 1
    fi
    export HOMEwofs="$submit_dir"
fi

job="$HOMEwofs/jobs/JWOFS_OBS_SATELLITE"
if [[ ! -x "$job" ]]; then
    printf 'ERROR: Satellite J-job is missing or not executable: %s\n' "$job" >&2
    exit 1
fi

# Use the WoFS Python runtime for YAML loading.
export WOFS_PYTHON_ENV="${WOFS_PYTHON_ENV:-$HOMEwofs/python_env}"
export WOFS_PYTHON="${WOFS_PYTHON:-$WOFS_PYTHON_ENV/bin/python3}"
export OBS_SATELLITE_CONFIG_PYTHON="${OBS_SATELLITE_CONFIG_PYTHON:-$WOFS_PYTHON}"

unset PYTHONPATH PYTHONHOME
export PYTHONNOUSERSITE=1

if [[ ! -x "$OBS_SATELLITE_CONFIG_PYTHON" ]]; then
    printf 'ERROR: Satellite config Python is not executable: %s\n' \
        "$OBS_SATELLITE_CONFIG_PYTHON" >&2
    exit 1
fi

if [[ -n "${SLURM_JOB_ID:-}" && "${SLURM_NTASKS:-0}" != 1 ]]; then
    printf 'ERROR: OBS_SATELLITE requires one Slurm task. Allocated: %s\n' \
        "${SLURM_NTASKS:-0}" >&2
    exit 1
fi

exec "$job" "$@"
