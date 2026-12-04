#!/bin/bash
# Resolve the satellite case YAML for DOWNLOAD and PROCESSING.

resolve_obs_satellite_config() {

    local config
    local initial
    local root
    local version
    local run_name
    local region_name

    if [[ -n "${1:-}" ]]; then

        config="$1"

    elif [[ -n "${OBS_SATELLITE_CONFIG:-}" ]]; then

        config="$OBS_SATELLITE_CONFIG"

    elif [[ -n "${COMROOT:-}" ]]; then

        initial="${DOMAIN_START_CDATE:-${CDATE:-${PDY:-}${cyc:-}}}"

        region_name="${domain:-${region:-}}"

        run_name="${RUN:-wofs}"

        version="${OBS_SATELLITE_COM_VERSION:-v1.0}"

        if [[ ! "$initial" =~ ^[0-9]{10}([0-9]{2})?$ ]]; then
            echo "ERROR: Invalid domain initialization: $initial" >&2
            return 1
        fi

        if [[ ${#initial} == 12 && "${initial:10:2}" != 00 ]]; then
            echo "ERROR: Domain initialization must be hourly" >&2
            return 1
        fi

        if [[ ! "$region_name" =~ ^[A-Z0-9_]+$ ]]; then
            echo "ERROR: Invalid satellite domain: $region_name" >&2
            return 1
        fi

        if [[ "$run_name" != wofs ]]; then
            echo "ERROR: Unsupported RUN=$run_name" >&2
            return 1
        fi

        if [[ ! "$version" =~ ^v[0-9]+(\.[0-9]+)*$ ]]; then
            echo "ERROR: Invalid COM version: $version" >&2
            return 1
        fi

        root="${COMROOT%/}"

        if [[ "$root" != /* ]]; then
            echo "ERROR: COMROOT must be absolute" >&2
            return 1
        fi

        # Support both versioned and legacy unversioned COMROOT.

        if [[ "$root" == */wofs/"$version" ]]; then

            :

        elif [[ "$root" =~ /wofs/v[0-9]+(\.[0-9]+)*$ ]]; then

            echo "ERROR: COMROOT version mismatch: $root" >&2
            return 1

        else

            root="$root/wofs/$version"

        fi

        config="$root/$run_name.${initial:0:8}/${initial:8:2}/$region_name/config.satellite.yaml"

    else

        config="$HOMEwofs/parm/obs_satellite/config.satellite.yaml"

    fi

    if [[ ! -f "$config" || ! -r "$config" || ! -s "$config" ]]; then

        echo "ERROR: Missing satellite configuration: $config" >&2
        return 1

    fi

    realpath -e -- "$config"

}
