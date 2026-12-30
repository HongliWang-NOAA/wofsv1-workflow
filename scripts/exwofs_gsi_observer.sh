#!/bin/bash
#=======================================================================
# exwofs_gsi_observer.sh
#
# Purpose:
#   Execute the WoFS GSI observer for one ensemble member.
#
# Scientific baseline:
#   Hongli Wang's WoFS v1.0 reference workflow.
#   Commit: 878c0e195f2f4541e8a8fa27ee81003fd3b10776
#
# Platform:
#   NOAA Ursa
#=======================================================================

set -euo pipefail

die() {
    echo "[ERROR] $*" >&2
    exit 1
}

stage_file() {
    local src="$1"
    local dst="$2"

    [[ -f "$src" && -r "$src" && -s "$src" ]] || \
        die "Missing or empty input: $src"

    cp -L -- "$src" "$dst"

    chmod u+rw "$dst"

    echo "[STAGED] $dst"
}

link_observation() {
    local src="$1" dst="$2"
    [[ -f "$src" && -r "$src" && -s "$src" ]] || die "Missing observation: $src"
    if [[ "${GSI_OBS_PRIVATE_COPY:-NO}" == YES ]]; then
        stage_file "$src" "$dst"
    else
        ln -s -- "$src" "$dst"
        echo "[STAGED] $dst (shared observation)"
    fi
}

link_coeff() {
    local src="$1"
    local dst

    dst="$(basename "$src")"

    [[ -f "$src" && -r "$src" && -s "$src" ]] || \
        die "Invalid CRTM coefficient: $src"

    ln -s -- "$src" "$dst"
}

#-----------------------------------------------------------------------
# 1. Initialize working environment.
#-----------------------------------------------------------------------

: "${DATA:?DATA is required}"
: "${GSI_EXE:?GSI_EXE is required}"
: "${GSI_COMOUT:?GSI_COMOUT is required}"
: "${ANALYSIS_TIME:?ANALYSIS_TIME is required}"
: "${ensmem:?ensmem is required}"
: "${FIXcrtm:?FIXcrtm is required}"
: "${pgmout:?pgmout is required}"

cd "$DATA"

# Generate the analysis-time input required by GSI radar diagnostics.
if [[ ! "$ANALYSIS_TIME" =~ ^[0-9]{12}$ ]]; then
    echo "[ERROR] Invalid ANALYSIS_TIME: $ANALYSIS_TIME" >&2
    exit 1
fi

MM="${ANALYSIS_TIME:10:2}"

printf '%s\n' "$ANALYSIS_TIME" > idate.input

echo "[INFO] GSI analysis time: $ANALYSIS_TIME"


export LC_ALL=C
export TZ=UTC

export ATP_ENABLED=0
export MALLOC_MMAP_MAX=0
export MALLOC_TRIM_THRESHOLD_=134217728

export OMP_STACKSIZE=500M
export KMP_STACKSIZE=1024m
export OMP_NUM_THREADS="${SLURM_CPUS_PER_TASK:-2}"

ulimit -s 512000

echo "===== GSI observer input staging ====="

#-----------------------------------------------------------------------
# 2. Stage private WRF background.
#-----------------------------------------------------------------------

stage_file "$GSI_BACKGROUND" wrf_inout

#-----------------------------------------------------------------------
# 3. Stage observation files.
#-----------------------------------------------------------------------

if [[ -s "${GSI_OBS_SELECTION:-/nonexistent}" ]]; then
    while IFS= read -r name; do
        case "$name" in
            dbzobs.nc) link_observation "$GSI_DBZ_INPUT" "$name" ;;
            vrobs.nc) link_observation "$GSI_VR_INPUT" "$name" ;;
            cwpobs.nc) link_observation "$GSI_CWP_INPUT" "$name" ;;
            #Please define GSI_PREPBUFR_INPUT and GSI_OKMESO_INPUT and double check GSI_ABI_INPUT
	    prepbufr)
                [[ "$MM" == "15" ]] && link_observation "$GSI_PREPBUFR_INPUT" "$name"
                ;;
	    okmeso.mdf) link_observation "$GSI_OKMESO_INPUT" "$name" ;;
	    goes.nc)
                [[ "${GSI_ABI_INPUT_CONFIRMED:-NO}" == YES ]] || die "ABI input not confirmed"
                link_observation "$GSI_ABI_INPUT" "$name" ;;
            *) die "Invalid selected observation: $name" ;;
        esac
    done < "$GSI_OBS_SELECTION"
else
link_observation "$GSI_DBZ_INPUT" dbzobs.nc

link_observation "$GSI_VR_INPUT" vrobs.nc

link_observation "$GSI_CWP_INPUT" cwpobs.nc

link_observation "$GSI_OKMESO_INPUT" okmeso.mdf

if [[ "$MM" == "15" ]]; then
    link_observation "$GSI_PREPBUFR_INPUT" prepbufr
fi

# ABI input compatibility must be confirmed before execution.
# Do not silently rename an unverified satellite product.

if [[ "${GSI_ABI_INPUT_CONFIRMED:-NO}" == YES ]]; then

    link_observation "$GSI_ABI_INPUT" goes.nc

else

    echo "[WARNING] GOES-19 ABI input not staged."
    echo "[WARNING] ABI reader compatibility remains unconfirmed."

fi
fi

#-----------------------------------------------------------------------
# 4. Stage GSI FIX files.
#-----------------------------------------------------------------------

stage_file "$ANAVINFO" anavinfo

stage_file "$BERROR" berror_stats

stage_file "$SATINFO" satinfo

stage_file "$SATANGL" satbias_angle

stage_file "$SATBIASING" satbias_in

stage_file "$SATBIASPC" satbias_pc

stage_file "$CONVINFO" convinfo

stage_file "$OZINFO" ozinfo

stage_file "$PCPINFO" pcpinfo

stage_file "$OBERROR" errtable

#-----------------------------------------------------------------------
# 5. Stage CRTM coefficients.
#-----------------------------------------------------------------------

required_coeffs=(
    AerosolCoeff.bin
    CloudCoeff.bin
    Nalli.IRwater.EmisCoeff.bin
    NPOESS.IRice.EmisCoeff.bin
    NPOESS.IRland.EmisCoeff.bin
    NPOESS.IRsnow.EmisCoeff.bin
    NPOESS.VISice.EmisCoeff.bin
    NPOESS.VISland.EmisCoeff.bin
    NPOESS.VISsnow.EmisCoeff.bin
    NPOESS.VISwater.EmisCoeff.bin
    FASTEM5.MWwater.EmisCoeff.bin
)

for file in "${required_coeffs[@]}"; do

    link_coeff "$FIXcrtm/$file"

done

# Stage available additional coefficients.
# Never create dangling links or rename sensor coefficients.

shopt -s nullglob

for src in "$FIXcrtm"/*.bin; do

    dst="$(basename "$src")"

    if [[ -e "$dst" || -L "$dst" ]]; then
        continue
    fi

    if [[ -f "$src" && -r "$src" && -s "$src" ]]; then

        link_coeff "$src"

    fi

done

#-----------------------------------------------------------------------
# 6. Stage the original scientific namelist.
#-----------------------------------------------------------------------

stage_file "$GSI_NAMELIST" gsiparm.anl

# Execution remains guarded until the active ABI entry and
# required CRTM sensor coefficients have been resolved.

[[ "${GSI_SCIENCE_CONFIG_CONFIRMED:-NO}" == YES ]] || \
    die "GSI scientific configuration has not been confirmed"

#-----------------------------------------------------------------------
# 7. Run GSI.
#-----------------------------------------------------------------------

[[ -n "${SLURM_JOB_ID:-}" ]] || \
    die "GSI must run inside a Slurm allocation"

[[ -x "$GSI_EXE" ]] || \
    die "Missing GSI executable: $GSI_EXE"

echo "===== Execute GSI ====="
echo "Analysis time : $ANALYSIS_TIME"
echo "Member        : $ensmem"
echo "MPI tasks     : ${SLURM_NTASKS:-unknown}"
echo "OMP threads   : $OMP_NUM_THREADS"
echo "GSI log       : $pgmout"

if srun --mpi=pmi2 "$GSI_EXE" \
    < gsiparm.anl \
    > "$pgmout" \
    2> "$DATA/errfile"
then

    echo "[PASS] GSI executable completed"

else

    rc=$?

    echo "[ERROR] GSI failed with status $rc" >&2

    exit "$rc"

fi

#-----------------------------------------------------------------------
# 8. Collect MPI diagnostic files.
#-----------------------------------------------------------------------

echo "===== Collect GSI diagnostics ====="

diagnostics=()

for type in conv abi_g16 abi_g18 abi_g19; do

    parts=(pe*."${type}"_01*)

    if (( ${#parts[@]} == 0 )); then

        if [[ "$type" == conv ]]; then

            die "Missing required conventional diagnostic files"

        fi

        echo "[INFO] No diagnostic files for $type"

        continue

    fi

    output="diag_${type}_ges.${ANALYSIS_TIME}.mem${ensmem}"

    cat "${parts[@]}" > "$output"

    [[ -s "$output" ]] || \
        die "Empty diagnostic file: $output"

    diagnostics+=("$output")

    echo "[PASS] Collected $output"

done

#-----------------------------------------------------------------------
# 9. Publish member diagnostics.
#-----------------------------------------------------------------------

mkdir -p "$GSI_COMOUT"

# Prevent simultaneous publication for the same member.

exec 9>"$GSI_COMOUT/.mem${ensmem}.lock"

flock -n 9 || \
    die "Another task is publishing member $ensmem"

receipt="$GSI_COMOUT/mem${ensmem}.complete"

[[ ! -e "$receipt" ]] || \
    die "Member $ensmem has already been published"

PUBLISH_TMP="$(mktemp -d \
    "$GSI_COMOUT/.mem${ensmem}.XXXXXXXX")"

trap 'rm -rf -- "$PUBLISH_TMP"' EXIT

for file in "${diagnostics[@]}"; do

    [[ ! -e "$GSI_COMOUT/$file" ]] || \
        die "Existing diagnostic: $GSI_COMOUT/$file"

    cp -- "$file" "$PUBLISH_TMP/$file"

    cmp -- "$file" "$PUBLISH_TMP/$file"

done

cp -- "$pgmout" \
    "$PUBLISH_TMP/gsi_mem${ensmem}.log"

cp -- "$DATA/errfile" \
    "$PUBLISH_TMP/gsi_mem${ensmem}.err"

cat > "$PUBLISH_TMP/mem${ensmem}.complete" <<EOF
analysis_time=$ANALYSIS_TIME
member=$ensmem
background=$GSI_BACKGROUND
data=$DATA
status=COMPLETE
EOF

for file in "${diagnostics[@]}" \
    "gsi_mem${ensmem}.log" \
    "gsi_mem${ensmem}.err"
do

    mv -T -- "$PUBLISH_TMP/$file" "$GSI_COMOUT/$file"

done

# Publish completion receipt last.

mv -T -- "$PUBLISH_TMP/mem${ensmem}.complete" "$receipt"

echo "[PASS] Published member $ensmem diagnostics"

echo "[PASS] GSI_OBSERVER completed"
