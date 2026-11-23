#!/bin/bash
#SBATCH -J run_enkf
#SBATCH -o run_enkf.log
#SBATCH -e run_enkf.err
#SBATCH -p u1-compute
#SBATCH -q debug
#SBATCH --mem=300G
#SBATCH -n 36 
#SBATCH -t 00:10:00

###############################################################################
# Load modules
###############################################################################

module purge

module load intel-oneapi-compilers/2023.2.0
module load intel-oneapi-mpi/2021.13.1
module load intel-oneapi-mkl/2024.2.1
module load hdf5/1.14.3
module load netcdf-c/4.9.2
module load netcdf-fortran/4.6.1

###############################################################################
# Debugging
###############################################################################

set -x
export PS4='+ ${BASH_SOURCE}:${LINENO}: '
set -e

###############################################################################
# WoFS ENKF - Developer driver
###############################################################################

# Workflow installation
export HOMEwofs="/scratch4/NCEPDEV/fv3-cam/Hongli.Wang/WoFS/workflow/wofsv1-workflow"
export EXECwofs="${HOMEwofs}/exe"
export FIXwofs="${HOMEwofs}/fix"
export PARMwofs="${HOMEwofs}/parm"
export USHwofs="${HOMEwofs}/ush"

# CRTM coefficients
export FIXcrtm="${CRTM_FIX:-${HOMEwofs}/fix/crtm_coeffs_2.2.3}"

###############################################################################
# Run configuration
###############################################################################

export RUN_ENVIR=developer
export SENDECF=NO
export SENDCOM=NO
export SENDDBN=NO

export NET=wofs
export RUN=wofs
export model=wofs
export wofs_ver=v1

# Analysis cycle
export PDY=${PDY:-20260727}
export cyc=${cyc:-10}
export subcyc=${subcyc:-00}

# Ensemble configuration
export NMEM_ENKF=${NMEM_ENKF:-36}

# Domain
export dom=wofs

# Environment
export envir=para
export userid=${USER}

###############################################################################
# Input and output directories
###############################################################################

# WoFS ensemble background
export WOFSGES="/scratch4/NCEPDEV/stmp/Hongli.Wang/wofs/realtime/20260727/enkfdir"

# Input directory containing ensemble background files
export COMIN="/scratch4/NCEPDEV/stmp/Hongli.Wang/wofs/realtime/20260727/enkfdir"

# Conventional observation diagnostics from GSI observer
export COMOUT_GSI="${COMOUT_GSI:-${HOMEwofs}/test/gsi_output/${PDY}/${cyc}/${subcyc}}"

# EnKF output directory
export COMOUT="${COMOUT:-${HOMEwofs}/test/enkf_output/${PDY}/${cyc}/${subcyc}}"

# EnKF working directory
export DATAROOT="${DATAROOT:-${HOMEwofs}/test/enkf_work}"

###############################################################################
# EnKF configuration
###############################################################################

export NMEM_ENKF=${NMEM_ENKF:-36}

# Keep working files for debugging
export KEEPDATA=${KEEPDATA:-YES}

###############################################################################
# Additional environment variables
###############################################################################

#export KMP_STACKSIZE=1024m
#export OMP_STACKSIZE=500M
#export OMP_NUM_THREADS=2

# Prevent operational notification and database calls
export SENDECF=NO
export SENDCOM=NO
export SENDDBN=NO

###############################################################################
# Logging
###############################################################################

export pgmout="OUTPUT.enkf"

echo "======================================================"
echo "WoFS ENKF"
echo "======================================================"
echo "PDY          = ${PDY}"
echo "Cycle        = ${cyc}"
echo "Subcycle     = ${subcyc}"
echo "NMEM_ENKF    = ${NMEM_ENKF}"
echo "WOFSGES      = ${WOFSGES}"
echo "COMIN        = ${COMIN}"
echo "COMOUT_GSI   = ${COMOUT_GSI}"
echo "COMOUT       = ${COMOUT}"
echo "DATAROOT     = ${DATAROOT}"
echo "KEEPDATA     = ${KEEPDATA}"
echo "======================================================"

###############################################################################
# Check required input directories
###############################################################################

for dir in "${HOMEwofs}" \
           "${EXECwofs}" \
           "${FIXwofs}" \
           "${PARMwofs}" \
           "${WOFSGES}" \
           "${COMIN}" \
           "${COMOUT_GSI}"; do

    if [[ ! -d "${dir}" ]]; then
        echo "ERROR: Required directory does not exist: ${dir}"
        exit 1
    fi
done

###############################################################################
# Check EnKF executable
###############################################################################

if [[ ! -x "${EXECwofs}/wofs_enkf" ]]; then
    echo "ERROR: Missing EnKF executable: ${EXECwofs}/wofs_enkf"
    exit 1
fi

###############################################################################
# Check EnKF fixed files
###############################################################################
    #"${FIXwofs}/wofs_global_ozinfo.txt" \

for file in \
    "${FIXwofs}/wofs_anavinfo.txt" \
    "${FIXwofs}/wofs_satinfo" \
    "${FIXwofs}/wofs_convinfo.txt" \
    "${PARMwofs}/wofs_enkf_wrf_namelist.sh"; do

    if [[ ! -r "${file}" ]]; then
        echo "ERROR: Required EnKF configuration file does not exist: ${file}"
        exit 1
    fi
done

###############################################################################
# Check ensemble background files
###############################################################################

for ((mem=1; mem<=NMEM_ENKF; mem++)); do

    #ensmemid=$(printf "%04d" "${mem}")
    ensmemid=${mem}

    #inputfile="${COMIN}/wofs.t${cyc}z.wrfinput_d01.mem${ensmemid}"
    inputfile="${COMIN}/wrfinput_d01.${ensmemid}"

    if [[ ! -r "${inputfile}" ]]; then
        echo "ERROR: Missing ensemble background: ${inputfile}"
        exit 1
    fi

done

###############################################################################
# Check GSI conventional observation diagnostics
###############################################################################

diag_date="${PDY}${cyc}${subcyc}"

#diag_mean="${COMOUT_GSI}/diag_conv_ges.${diag_date}.mean"

#if [[ ! -r "${diag_mean}" ]]; then
#    echo "ERROR: Missing ensemble mean GSI diagnostics: ${diag_mean}"
#    exit 1
#fi

for ((mem=1; mem<=NMEM_ENKF; mem++)); do

    #ensmemid=$(printf "%04d" "${mem}")
    ensmemid=${mem}
    diagfile="${COMOUT_GSI}/diag_conv_ges.${diag_date}.mem${ensmemid}"

    if [[ ! -r "${diagfile}" ]]; then
        echo "ERROR: Missing GSI diagnostics: ${diagfile}"
        exit 1
    fi

done

###############################################################################
# Run JWOFS_ENKF
###############################################################################

JOB="${HOMEwofs}/jobs/JWOFS_ENKF"

if [[ ! -f "${JOB}" ]]; then
    echo "ERROR: Job script does not exist: ${JOB}"
    exit 1
fi

chmod +x "${JOB}"

echo "Starting JWOFS_ENKF ..."

"${JOB}"

rc=$?

if [[ ${rc} -ne 0 ]]; then
    echo "ERROR: JWOFS_ENKF failed with status ${rc}"
    exit ${rc}
fi

###############################################################################
# Job completion
###############################################################################

echo "======================================================"
echo "WoFS ENKF completed successfully"
echo "======================================================"

