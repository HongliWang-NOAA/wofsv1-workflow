#!/bin/bash
set -euo pipefail

: "${HOMEwofs:?Export HOMEwofs to your WoFS checkout}"
export DCOMROOT="${DCOMROOT:-/scratch4/NCEPDEV/stmp/Jianping.Huang/dcom}"
export OBS_SATELLITE_STAGE_ROOT="${OBS_SATELLITE_STAGE_ROOT:-$DCOMROOT/wofs/obs_satellite}"

if (( $# < 2 )); then
    printf 'Usage: %s GOES_ID YYYYMMDDHHMM [YYYYMMDDHHMM ...]\n' "${0##*/}" >&2
    exit 2
fi

goes_id="$1"
shift
[[ "$goes_id" =~ ^[0-9]{2}$ ]] || { echo 'Invalid GOES ID' >&2; exit 2; }

keep_data="${KEEP_DATA:-NO}"
case "$keep_data" in
    YES|NO) ;;
    *)
        printf 'ERROR: KEEP_DATA must be YES or NO, got %s\n' "$keep_data" >&2
        exit 2
        ;;
esac

python="$HOMEwofs/python_env/bin/python3"
package="$HOMEwofs/sorc/SATELLITE/wofs_satellite"
channels=(02 {07..16})

mkdir -p -- "$OBS_SATELLITE_STAGE_ROOT"
stage_root="$(realpath -e -- "$OBS_SATELLITE_STAGE_ROOT")"
"$python" -c 'import netCDF4'

check_inputs() {
    local directory="$1" channel
    local -a files=("$directory/cwp_larc.nc" "$directory/TB/cth.nc")
    for channel in "${channels[@]}"; do
        files+=("$directory/TB/ch${channel}_TB.nc")
    done
    "$python" - "${files[@]}" <<'PY'
import sys
from netCDF4 import Dataset

for path in sys.argv[1:]:
    with Dataset(path):
        pass
PY
}

download_cwp() {
    local cycle="$1" output="$2" stamp product offset path name url

    stamp="${cycle:0:4}-${cycle:4:2}-${cycle:6:2} ${cycle:8:2}:${cycle:10:2}:00 UTC"

    for product in high low; do
        for offset in {0..15}; do
            read -r path name <<< "$(date -u -d "$stamp - $offset minutes" '+%Y/%m/%d %Y%j.%H%M')"
            case "$product" in
                high)
                    url="https://satcorps.larc.nasa.gov/prod/www-user/rabi/visst-pixel-netcdf/GOES_CONUS/$path/G${goes_id}V04.0.TJ.${name}.PX.02K.nc"
                    ;;
                low)
                    url="https://satcorps.larc.nasa.gov/prod/RapidRefresh/visst-pixel-netcdf/$path/G${goes_id}V04.0.RR.${name}.PX.06K.nc"
                    ;;
            esac

            if curl --fail --silent --show-error --head \
                    --connect-timeout 5 --max-time 10 --output /dev/null "$url" &&
               curl --fail --silent --show-error \
                    --retry 2 --connect-timeout 10 --max-time 90 \
                    --output "$output" "$url" &&
               "$python" -c 'from netCDF4 import Dataset; import sys; Dataset(sys.argv[1]).close()' "$output"; then
                printf 'Downloaded CWP for %s from %s\n' "$cycle" "$url"
                return 0
            fi
        done
    done

    printf 'ERROR: No readable NASA LaRC CWP file retrieved for %s\n' "$cycle" >&2
    return 1
}

stage_cycle() (
    local cycle="$1" cycle_dir target work
    [[ "$cycle" =~ ^[0-9]{12}$ ]] || {
        printf 'Invalid cycle: %s\n' "$cycle" >&2
        exit 2
    }

    cycle_dir="$stage_root/$cycle"
    target="$cycle_dir/${goes_id}_1"
    mkdir -p -- "$cycle_dir"

    exec 9>"$cycle_dir/.stage-goes${goes_id}.lock"
    flock 9

    if [[ -e "$target" || -L "$target" ]]; then
        if check_inputs "$target"; then
            printf 'Already staged: %s\n' "$target"
            exit 0
        fi
        printf 'ERROR: Existing staged directory is incomplete: %s\n' "$target" >&2
        exit 1
    fi

    "$python" -c 'import s3fs'
    scratch="$(mktemp -d "$cycle_dir/.stage-goes${goes_id}.XXXXXXXX")"
    trap '
        if [[ "$keep_data" == YES ]]; then
            printf "Retained download DATA: %s\n" "$scratch" >&2
        else
            rm -rf -- "$scratch"
        fi
    ' EXIT

    work="$scratch/inputs"
    mkdir -p -- "$work/TB"
    cd "$work"

    download_cwp "$cycle" "$work/cwp_larc.nc"
    "$python" "$package/download_level2.py" \
        -o "$work/TB/" -p ACHAC -t "$cycle" -s "$goes_id"
    "$python" "$package/download_radiance.py" \
        -o "$work/TB/" -p RadC -t "$cycle" -s "$goes_id"
    check_inputs "$work"

    cd "$cycle_dir"
    if [[ "$keep_data" == YES ]]; then
        cp -a -- "$work" "$scratch/publish"
        mv -T -- "$scratch/publish" "$target"
    else
        mv -T -- "$work" "$target"
    fi
    printf 'Staged: %s\n' "$target"
)

for cycle in "$@"; do
    stage_cycle "$cycle"
done
