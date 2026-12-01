#!/bin/bash
#
# WoFS v1.0 DOMAIN_SETUP execution script
#

set -euo pipefail

: "${HOMEwofs:?HOMEwofs is required}"
# =========================================================
# Controller mode: submit all enabled domains.
# =========================================================

if [[ "${DOMAIN_SETUP_MODE:-worker}" == controller ]]; then

    : "${DOMAIN_SETUP_CONFIG:?DOMAIN_SETUP_CONFIG is required}"

    echo "===== DOMAIN_SETUP: Submit enabled domains ====="

    exec python3         "${HOMEwofs}/ush/submit_domain_setup.py"         --config "${DOMAIN_SETUP_CONFIG}"         "$@"

fi

# =========================================================
# Worker mode: execute domain-specific processing.
# =========================================================

: "${WOFS_PYTHON:?WOFS_PYTHON is required}"
: "${DATA:?DATA is required}"
: "${COMOUT_DOMAIN:?COMOUT_DOMAIN is required}"

USH="${HOMEwofs}/ush"

cd "${DATA}"

echo "===== Step 1: Generate domain and radar settings ====="

"${WOFS_PYTHON}" "${RADAR_SCRIPT}" \
    --latlon "${CENTER_LAT}" "${CENTER_LON}" \
    --width "${WIDTH_KM}" \
    --region "${region}" \
    --event "${PDY}" \
    --start-hour "${cyc}" \
    --station-dir "${STATION_DIR}" \
    --output-dir "${DATA}" \
    --plot

echo
echo "===== Step 2: Generate runtime configuration ====="

"${WOFS_PYTHON}" \
    "${USH}/generate_domain_runtime_config.py"

echo
echo "===== Step 3: Generate satellite configuration ====="

if [[ "${OBS_SATELLITE_ENABLED:-NO}" == YES ]]; then

    (
        set -euo pipefail

        # Reuse the common DA cycling schedule.
        source "${DATA}/${RUNTIME_CONFIG}"

        : "${DA_START_CDATE:?}"
        : "${DA_END_CDATE:?}"
        : "${cycleinterval:?}"
        : "${SATELLITE_CONFIG:?}"
        : "${DOMAIN_SETUP_CONFIG:?}"

        # DOMAIN_SETUP uses a versioned COMROOT.
        # The satellite YAML retains the unversioned COM root.
        case "${COMROOT%/}" in
            */wofs/v1.0)
                satellite_comroot="${COMROOT%/}"
                satellite_comroot="${satellite_comroot%/wofs/v1.0}"
                ;;
            *)
                echo "[ERROR] Unexpected DOMAIN_SETUP COMROOT: ${COMROOT}" >&2
                exit 1
                ;;
        esac

        expected_domain="${satellite_comroot}/wofs/v1.0/wofs.${PDY}/${cyc}/${region}"

        if [[ "${COMOUT_DOMAIN%/}" != "${expected_domain}" ]]; then
            echo "[ERROR] Satellite and DOMAIN_SETUP COM paths differ" >&2
            exit 1
        fi

        if [[ "${DA_START_CDATE}" != "${CDATE}00" ]]; then
            echo "[ERROR] Unexpected DA start time: ${DA_START_CDATE}" >&2
            exit 1
        fi

        satellite_work_root="${DATAROOT}/obs_satellite/${CDATE}/${region}"

        "${WOFS_PYTHON}" \
            "${USH}/prepare_obs_satellite_case.py" \
            --domain "${region}" \
            --domain-start-time "${CDATE}" \
            --cycle-end "${DA_END_CDATE}" \
            --cycle-interval "${cycleinterval}" \
            --domain-setup-config "${DOMAIN_SETUP_CONFIG}" \
            --comroot "${satellite_comroot}" \
            --validation-root "${satellite_work_root}" \
            --output "${DATA}/${SATELLITE_CONFIG}"

        echo "[PASS] Satellite configuration generated"

    )

    # The helper's lock belongs to this private DOMAIN_SETUP DATA.
    # Generation has finished and the helper has released its lock.
    rm -f -- "${DATA}/.config.satellite.lock"

else

    echo "OBS_SATELLITE_ENABLED=NO: generation skipped"

fi

echo
echo "===== Step 4: Generate radar configuration ====="

if [[ "${OBS_RADAR_ENABLED:-NO}" == YES ]]; then

    (
        set -euo pipefail

        # Reuse the DA schedule generated in Step 2.
        source "${DATA}/${RUNTIME_CONFIG}"

        "${WOFS_PYTHON}" \
            "${USH}/prepare_obs_radar_case.py"
    )

else

    echo "OBS_RADAR_ENABLED=NO: generation skipped"

fi

echo
echo "===== Step 5: Validate domain products ====="

products=(
    "${RADAR_CONFIG}"
    "${DOMAIN_PLOT}"
    "${RUNTIME_CONFIG}"
)

if [[ "${OBS_SATELLITE_ENABLED:-NO}" == YES ]]; then
    products+=("${SATELLITE_CONFIG}")
fi

if [[ "${OBS_RADAR_ENABLED:-NO}" == YES ]]; then
    products+=("${RADAR_CASE_CONFIG}")
fi

for name in "${products[@]}"; do

    src="${DATA}/${name}"

    if [[ ! -s "${src}" ]]; then
        echo "[ERROR] Missing or empty product: ${src}" >&2
        exit 1
    fi

    echo "[PASS] ${name}"
done

echo
echo "===== Step 6: Publish domain products ====="

if [[ "${SENDCOM}" == YES ]]; then

    mkdir -p "${COMOUT_DOMAIN}"

    # Serialize publication to the same COM domain.
    exec 8>>"${COMOUT_DOMAIN}/.domain_publish.lock"

    if ! flock -n 8; then
        echo "[ERROR] COM domain publication is locked" >&2
        exit 75
    fi

    publish_file() (

        set -euo pipefail

        local_src="$1"
        local_dst="$2"

        tmp="$(mktemp "${COMOUT_DOMAIN}/.publish.XXXXXXXX")"

        trap 'rm -f -- "$tmp"' EXIT

        cp -p -- "${local_src}" "${tmp}"

        cmp -s -- "${local_src}" "${tmp}"

        mv -fT -- "${tmp}" "${local_dst}"

        cmp -s -- "${local_src}" "${local_dst}"

        echo "[PASS] Published ${local_dst}"
    )

    for name in "${products[@]}"; do

        publish_file \
            "${DATA}/${name}" \
            "${COMOUT_DOMAIN}/${name}"

    done

    if [[ -n "${OBS_RADAR_TEMPLATE:-}" ]]; then
        "${WOFS_PYTHON}" "${USH}/publish_obs_radar_config.py" \
            "${OBS_RADAR_TEMPLATE}" "${COMOUT_DOMAIN}" "${CDATE}" "${region}"
    fi

else

    echo "SENDCOM=NO: COM publication skipped"

fi

echo
echo "======================================================"
echo " DOMAIN_SETUP SUCCESS"
echo " CDATE  = ${CDATE}"
echo " region = ${region}"
echo " WORK   = ${DATA}"
echo " COM    = ${COMOUT_DOMAIN}"
echo "======================================================"
