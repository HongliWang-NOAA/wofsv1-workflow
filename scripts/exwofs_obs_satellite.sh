#!/bin/bash
set -euo pipefail

die() {
    printf 'OBS_SATELLITE: %s\n' "$*" >&2
    exit 1
}

[[ $# -eq 5 ]] || die "Usage: $0 YYYYMMDDHHMM GEO_EM WORK_ROOT COMOUT GOES_ID"

cycle="$1"
geo_em="$2"
comout="$4"
goes_id="$5"

: "${HOMEwofs:?Set HOMEwofs to the WoFS checkout}"
package_dir="${OBS_SATELLITE_PACKAGE_DIR:-$HOMEwofs/sorc/SATELLITE/wofs_satellite}"
run_cwp="${OBS_SATELLITE_CWP:-YES}"
run_abi="${OBS_SATELLITE_ABI:-YES}"
sky_id="${OBS_SATELLITE_SKY_ID:-1}"

[[ "$cycle" =~ ^[0-9]{12}$ ]] || die "Invalid cycle: $cycle"
[[ "$goes_id" =~ ^[0-9]{2}$ ]] || die "Invalid GOES ID: $goes_id"

for flag in "$run_cwp" "$run_abi"; do
    [[ "$flag" == YES || "$flag" == NO ]] || die "Expected YES or NO, got $flag"
done
[[ "$run_cwp" == YES || "$run_abi" == YES ]] || die "Enable CWP, ABI, or both"

if [[ "$run_abi" == YES ]]; then
    case "$sky_id" in
        1) abi_suffix=TB_CLRSKY ;;
        0)
            : "${OBS_SATELLITE_ALLSKY_SUFFIX:?Set the verified all-sky suffix}"
            abi_suffix="$OBS_SATELLITE_ALLSKY_SUFFIX"
            [[ "$abi_suffix" =~ ^[A-Za-z0-9_]+$ ]] || die "Invalid ABI suffix"
            ;;
        *) die "ABI sky mode must be 0 (all sky) or 1 (clear sky)" ;;
    esac
fi

[[ -f "$geo_em" && -s "$geo_em" ]] || die "Missing or empty grid: $geo_em"
geo_em="$(realpath -e -- "$geo_em")"

data="${DATA:?Run through JWOFS_OBS_SATELLITE to create DATA}"
[[ "$data" == /* && -d "$data" && -w "$data" ]] ||
    die "Invalid or unwritable DATA directory: $data"

mkdir -p -- "$comout"
comout="$(realpath -e -- "$comout")"

shopt -s nullglob
products=()

collect_product() {
    local label="$1"
    shift
    [[ $# -eq 1 ]] || die "$label produced $# matching files in $data"
    [[ -f "$1" && -s "$1" ]] || die "Missing or empty $label product: $1"
    products+=( "$1" )
}

cd "$package_dir"

if [[ "$run_cwp" == YES ]]; then
    mkdir -- "$data/cwp"
    if [[ -n "${OBS_SATELLITE_CWP_INPUT:-}" ]]; then
        [[ -f "$OBS_SATELLITE_CWP_INPUT" && -r "$OBS_SATELLITE_CWP_INPUT" &&
           -s "$OBS_SATELLITE_CWP_INPUT" ]] ||
            die "Missing, unreadable, or empty CWP input: $OBS_SATELLITE_CWP_INPUT"
        cp -- "$OBS_SATELLITE_CWP_INPUT" "$data/cwp/cwp_larc.nc"
        python ./goesabi_larccwp_obs_rlt.py \
            -d "$data/cwp" -w "$geo_em" -o "$data/cwp/" \
            -a "${cycle:8:4}" -t 1 -s "G${goes_id}"
    else
        die "Set OBS_SATELLITE_CWP_INPUT to the staged DCOM cwp_larc.nc"
    fi
    # The CWP filename can use the source observation time.
    collect_product CWP "$data/cwp/"*_GOES"${goes_id}"_CWP_OBS.nc
fi

if [[ "$run_abi" == YES ]]; then
    mkdir -- "$data/abi"
    abi_python="${OBS_SATELLITE_ENV_PREFIX:?Set OBS_SATELLITE_ENV_PREFIX}/bin/python3"
    abi_raw="$data/abi/TB"
    mkdir -- "$abi_raw"

    if [[ -n "${OBS_SATELLITE_ABI_INPUT_DIR:-}" ]]; then
        [[ -s "$OBS_SATELLITE_ABI_INPUT_DIR/cth.nc" ]] ||
            die "Missing or empty ABI cloud-height input: $OBS_SATELLITE_ABI_INPUT_DIR/cth.nc"
        cp -RL -- "$OBS_SATELLITE_ABI_INPUT_DIR/." "$abi_raw/"
    else
        die "Set OBS_SATELLITE_ABI_INPUT_DIR to the staged DCOM TB directory"
    fi

    case "$sky_id" in
        1) abi_converter=goesabi_tb_obs_clrsky_rlt.py ;;
        0) abi_converter=goesabi_tb_obs_allsky_rlt.py ;;
    esac
    "$abi_python" "./$abi_converter" \
        -d "$abi_raw" -w "$geo_em" -o "$data/abi" \
        -a "${cycle:8:4}" -t 2 -s "G${goes_id}" "$sky_id"
    collect_product ABI "$data/abi/${cycle}_GOES${goes_id}_${abi_suffix}.nc"
fi

# Confirm every selected product opens as NetCDF before publishing any.
python - "${products[@]}" <<'PY'
import sys
from netCDF4 import Dataset

for path in sys.argv[1:]:
    with Dataset(path):
        print(f"Opened {path}")
PY

publish_file() (
    source="$1"
    case "${source##*/}" in
        *_CWP_OBS.nc) name="${cycle:8:4}-cwpobs.nc" ;;
        *)            name="${cycle:8:4}-goes.nc" ;;
    esac
    destination="$comout/$name"
    temporary="$(mktemp "$comout/.satellite.XXXXXXXX")"
    trap 'rm -f -- "$temporary"' EXIT

    cp -p -- "$source" "$temporary"
    mv -fT -- "$temporary" "$destination"
    printf 'Published %s\n' "$destination"
)

exec 9>>"$comout/.obs_satellite_publish.lock"
flock 9
for product in "${products[@]}"; do
    publish_file "$product"
done
