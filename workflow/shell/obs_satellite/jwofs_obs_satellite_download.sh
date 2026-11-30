#!/bin/bash
#SBATCH -q batch
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --array=0-2%3
#SBATCH --time=00:30:00
#SBATCH -o wofs_obs_satellite_download.%j.out
#SBATCH -e wofs_obs_satellite_download.%j.err
#SBATCH --job-name=wofs_satellite_download
#SBATCH --partition=u1-service
#SBATCH --mem=2G

set -euo pipefail

# Resolve HOMEwofs from the submission directory when it is unset.
if [[ -z "${HOMEwofs:-}" ]]; then
    submit_dir="${SLURM_SUBMIT_DIR:-$PWD}"
    if [[ ! -x "$submit_dir/jobs/JWOFS_OBS_SATELLITE_DOWNLOAD" ]]; then
        printf 'ERROR: Submit from the WoFS repository root or export HOMEwofs.\n' >&2
        exit 1
    fi
    export HOMEwofs="$submit_dir"
fi

job="$HOMEwofs/jobs/JWOFS_OBS_SATELLITE_DOWNLOAD"
if [[ ! -x "$job" ]]; then
    printf 'ERROR: Satellite download J-job is missing or not executable: %s\n' \
        "$job" >&2
    exit 1
fi

# Load the module stack used to build the shared WoFS Python venv.
if [[ "${OBS_SATELLITE_LOAD_MODULES:-YES}" == YES ]]; then
    source "$HOMEwofs/versions/bc_prep.ver"
    module purge
    module use "$HOMEwofs/modulefiles"
    module load "$wofs_modulefile"
    module list
fi

export WOFS_PYTHON_ENV="$HOMEwofs/python_env"
export WOFS_PYTHON="$WOFS_PYTHON_ENV/bin/python3"
export OBS_SATELLITE_CONFIG_PYTHON="${OBS_SATELLITE_CONFIG_PYTHON:-$WOFS_PYTHON}"

unset PYTHONPATH PYTHONHOME
export PYTHONNOUSERSITE=1

for interpreter in "$WOFS_PYTHON" "$OBS_SATELLITE_CONFIG_PYTHON"; do
    if [[ ! -x "$interpreter" ]]; then
        printf 'ERROR: Python is not executable: %s\n' "$interpreter" >&2
        exit 1
    fi
done

if [[ -n "${SLURM_JOB_ID:-}" && "${SLURM_NTASKS:-0}" != 1 ]]; then
    printf 'ERROR: OBS_SATELLITE download requires one Slurm task. Allocated: %s\n' \
        "${SLURM_NTASKS:-0}" >&2
    exit 1
fi

exec "$job" "$@"
