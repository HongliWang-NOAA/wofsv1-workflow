#!/bin/ksh -l
################################################################################
####  UNIX Script Documentation Block
#                      .                                             .
# WoFS Ensemble Kalman Filter (EnKF)
# NOAA Ursa - Intel OneAPI
#
# Author:   Ming Hu / Geoff Manikin / Julia Zhu  Org: EMC       Date: 2011-10-01
#
# Script history log:
# 2014-08-01  C Alexander / M Hu / G Manikin / J Yang - HRRRv1
# 2016-02-05  C Alexander / G Manikin -  HRRRv2
# 2018-01-24  B Blake / G Manikin / C Alexander - HRRRv3

ulimit -s 512000
set -x

# Set paths to Unix commands
DATE=/bin/date

# ============================================================
# Working directory
# ============================================================

cd "${DATA}" || exit 1

# ============================================================
# Environment variables
# ============================================================

#export ATP_ENABLED=0
#export MALLOC_MMAP_MAX=0
#export MALLOC_TRIM_THRESHOLD_=134217728
#export OMP_STACKSIZE=500M
#export KMP_STACKSIZE=1024m
#export OMP_NUM_THREADS=2

#export MP_COLLECTIVE_OFFLOAD=yes

# ============================================================
# Analysis date and time
#
# PDY    = YYYYMMDD
# cyc    = HH
# subcyc = MM
# ============================================================

cyc=$(printf "%02d" "${cyc}")
subcyc=${subcyc:-00}
subcyc=$(printf "%02d" "${subcyc}")

START_TIME="${PDY} ${cyc}:${subcyc}"

echo "PDY        = ${PDY}"
echo "cyc        = ${cyc}"
echo "subcyc     = ${subcyc}"
echo "START_TIME = ${START_TIME}"

START_TIME=$(${DATE} -d "${START_TIME}" "+%Y-%m-%d %H:%M:%S")

echo "Final START_TIME = ${START_TIME}"

ANALYSIS_TIME=$(${DATE} "+%Y%m%d%H%M" -d "${START_TIME}")
time_str=$(${DATE} "+%Y-%m-%d_%H_%M_%S" -d "${START_TIME}")

echo "ANALYSIS_TIME = ${ANALYSIS_TIME}"
echo "time_str      = ${time_str}"

# ============================================================
# Ensemble configuration
# ============================================================

NMEM_ENKF=${NMEM_ENKF:-36}
no_member=${NMEM_ENKF}

domainid=01

echo "EnKF domain       = ${domainid}"
echo "Number of members = ${NMEM_ENKF}"

# ============================================================
# Input ensemble background fields
# ============================================================

# The GSI observer uses:
#   mean: ${COMIN}/wofs.t${cyc}z.wrfinput_d01.mean
#   mem : ${COMIN}/wofs.t${cyc}z.wrfinput_d01.mem0001
#
# Use the same WoFS naming convention here.

#inputfile=${COMIN}/wofs.t${cyc}z.wrfinput_d01.mean

#if [[ ! -r "${inputfile}" ]]; then
#    errmsg="FATAL ERROR: Ensemble mean background ${inputfile} does not exist!"
#    echo "${errmsg}"
#    err_exit "${errmsg}"
#fi

#cp -p "${inputfile}" firstguess.ensmean

ensmem=1

while [[ ${ensmem} -le ${no_member} ]]; do

    ensmemid=$(printf "%04d" "${ensmem}")
    member=$(printf "%03d" "${ensmem}")

    #inputfile=${COMIN}/wofs.t${cyc}z.wrfinput_d01.mem${ensmemid}
    inputfile=${COMIN}/wrfinput_d01.${ensmem}
    echo "Checking ensemble member ${ensmemid}: ${inputfile}"

    if [[ -r "${inputfile}" ]]; then
        # ens will be updated.  The other option is linking to GSI's input ensemmble if they are copied. 
        cp -p ${inputfile} . 
        # ln -sf "${inputfile}" "wrfinput_d01.${ensmem}" 
        #ln -sf "${inputfile}" firstguess.mem${member}
        #ln -sf "${inputfile}" analysis.mem${member}

    else

        echo "${inputfile} does not exist!"

        if [[ ${cyc} -eq 09 || ${cyc} -eq 21 ]]; then
            echo "Warning: skip EnKF for cold start"
            exit 0
        fi

        errmsg="FATAL ERROR: No background file for member ${ensmemid} at ${time_str}!"
        echo "${errmsg}"
        exit 1

    fi

    (( ensmem += 1 ))

done

# ============================================================
# Link observation diagnostics and calculate ensemble means
# ============================================================

# Supported observation types:
#   conv
#   abi_g16
#   abi_g18
#   abi_g19
#
# GSI observer output:
#
#   diag_conv_ges.YYYYMMDDHHMM.mem0001
#   diag_abi_g16_ges.YYYYMMDDHHMM.mem0001
#   diag_abi_g18_ges.YYYYMMDDHHMM.mem0001
#   diag_abi_g19_ges.YYYYMMDDHHMM.mem0001
#
# EnKF working directory:
#
#   diag_conv_ges.mem001
#   diag_abi_g16_ges.mem001
#   diag_abi_g18_ges.mem001
#   diag_abi_g19_ges.mem001
#
# Ensemble mean output:
#
#   diag_conv_ges.ensmean
#   diag_abi_g16_ges.ensmean
#   diag_abi_g18_ges.ensmean
#   diag_abi_g19_ges.ensmean

diag_date=${PDY}${cyc}${subcyc}



# Observation types
OBSTYPES="conv abi_g16 abi_g18 abi_g19"

# Innovation mean namelist generator
INNOV_NAMELIST="${PARMwofs}/wofs_innov_mean_namelist.sh"

if [[ ! -r "${INNOV_NAMELIST}" ]]; then
    errmsg="FATAL ERROR: Missing innovation namelist generator: ${INNOV_NAMELIST}"
    echo "${errmsg}"
    exit 1
fi

# Innovation mean executables
INNOV_CONV_EXE="${EXECwofs}/innov_mean_conv.exe"
INNOV_RAD_EXE="${EXECwofs}/innov_mean_radiance.exe"

# Check conventional executable
if [[ ! -x "${INNOV_CONV_EXE}" ]]; then
    errmsg="FATAL ERROR: Missing conventional innovation mean executable: ${INNOV_CONV_EXE}"
    echo "${errmsg}"
    exit 1
fi

# Check radiance executable
if [[ ! -x "${INNOV_RAD_EXE}" ]]; then
    errmsg="FATAL ERROR: Missing radiance innovation mean executable: ${INNOV_RAD_EXE}"
    echo "${errmsg}"
    exit 1
fi

# Copy executables to working directory
cp -p "${INNOV_CONV_EXE}" ./innov_mean_conv.exe
cp -p "${INNOV_RAD_EXE}" ./innov_mean_radiance.exe

echo "======================================"
echo "Observation innovation mean processing"
echo "======================================"

for OBTYPE in ${OBSTYPES}; do

    echo ""
    echo "======================================================"
    echo "Processing observation type: ${OBTYPE}"
    echo "======================================================"

    # --------------------------------------------------------
    # Select innovation mean executable
    # --------------------------------------------------------

    case "${OBTYPE}" in
        conv)
            INNOV_RUN="./innov_mean_conv.exe"
            ;;
        abi_g16|abi_g18|abi_g19)
            INNOV_RUN="./innov_mean_radiance.exe"
            ;;
        *)
            errmsg="FATAL ERROR: Unsupported observation type: ${OBTYPE}"
            echo "${errmsg}"
            exit 1
            ;;
    esac

    echo "Innovation mean executable: ${INNOV_RUN}"

    # Input diagnostic prefix
    diag_prefix="diag_${OBTYPE}_ges"

    # --------------------------------------------------------
    # Check availability of ensemble member diagnostics
    # --------------------------------------------------------

    missing=0
    available=0

    for ((ensmem=1; ensmem<=NMEM_ENKF; ensmem++)); do

        ensmemid=${ensmem}
        diagfile="${COMOUT_GSI}/${diag_prefix}.${diag_date}.mem${ensmemid}"

        if [[ -r "${diagfile}" ]]; then
            (( available += 1 ))
        else
            echo "WARNING: Missing ${OBTYPE} diagnostic: ${diagfile}"
            missing=1
        fi

    done

    echo "Available ${OBTYPE} diagnostics = ${available}/${NMEM_ENKF}"

    # --------------------------------------------------------
    # Skip unavailable or incomplete observation types
    # --------------------------------------------------------

    if [[ ${available} -eq 0 ]]; then
        echo "WARNING: No ${OBTYPE} diagnostics available."
        echo "Skipping ${OBTYPE}."
        continue
    fi

    if [[ ${missing} -ne 0 ]]; then
        echo "WARNING: Incomplete ${OBTYPE} diagnostics."
        echo "Skipping ensemble mean calculation for ${OBTYPE}."
        continue
    fi

    echo "All ${NMEM_ENKF} ${OBTYPE} diagnostics are available."

    # --------------------------------------------------------
    # Link ensemble member diagnostics
    # --------------------------------------------------------

    for ((ensmem=1; ensmem<=NMEM_ENKF; ensmem++)); do

        ensmemid=${ensmem}
        member=$(printf "%03d" "${ensmem}")

        diagfile="${COMOUT_GSI}/${diag_prefix}.${diag_date}.mem${ensmemid}"

        ln -sf "${diagfile}" "./${diag_prefix}.mem${member}"

    done

    # --------------------------------------------------------
    # Check linked ensemble member diagnostics
    # --------------------------------------------------------

    count=0

    for ((ensmem=1; ensmem<=NMEM_ENKF; ensmem++)); do

        member=$(printf "%03d" "${ensmem}")

        if [[ -r "./${diag_prefix}.mem${member}" ]]; then
            (( count += 1 ))
        fi

    done

    echo "Linked ${OBTYPE} ensemble diagnostics = ${count}"

    if [[ ${count} -ne ${NMEM_ENKF} ]]; then
        errmsg="FATAL ERROR: Expected ${NMEM_ENKF} ${OBTYPE} diagnostics, found ${count}"
        echo "${errmsg}"
        exit 1
    fi

    # --------------------------------------------------------
    # Generate innovation mean namelist
    # --------------------------------------------------------

    export OBTYPE
    export NMEM_ENKF

    unset innov_namelist

    . "${INNOV_NAMELIST}"

    if [[ -z "${innov_namelist}" ]]; then
        errmsg="FATAL ERROR: Empty innovation namelist for ${OBTYPE}"
        echo "${errmsg}"
        exit 1
    fi

    cat << EOF > namelist.innov
${innov_namelist}
EOF

    # Keep a copy of each observation type namelist
    cp -p namelist.innov "namelist.innov_${OBTYPE}"

    echo "Generated innovation namelist for ${OBTYPE}:"
    cat namelist.innov

    # --------------------------------------------------------
    # Calculate ensemble mean observation diagnostics
    # --------------------------------------------------------

    echo "Calculating ensemble mean for ${OBTYPE}"

    rm -f "./${diag_prefix}.ensmean"

    echo "Running: ${INNOV_RUN}"

    ${INNOV_RUN} > "diag_mean.${OBTYPE}.output" 2>&1
    rc=$?

    if [[ ${rc} -ne 0 ]]; then
        errmsg="FATAL ERROR: Innovation mean calculation failed for ${OBTYPE}, status=${rc}"
        echo "${errmsg}"
        cat "diag_mean.${OBTYPE}.output"
        exit ${rc}
    fi

    # --------------------------------------------------------
    # Check ensemble mean output
    # --------------------------------------------------------

    if [[ ! -s "./${diag_prefix}.ensmean" ]]; then
        errmsg="FATAL ERROR: Missing or empty ensemble mean output: ${diag_prefix}.ensmean"
        echo "${errmsg}"
        cat "diag_mean.${OBTYPE}.output"
        exit 1
    fi

    echo "Successfully generated ensemble mean:"
    ls -lh "./${diag_prefix}.ensmean"

    echo "Innovation mean calculation completed for ${OBTYPE}"

done

echo ""
echo "======================================"
echo "Observation innovation mean processing completed"
echo "======================================"


# ============================================================
# Calculate ensemble mean 
# ============================================================
# need to be updated in furture

cp -f wrfinput_d01.1 wrfinput_d01.ensmean

#foreach var ( MU REFL_10CM )
#     set tensout = temp_${var}_mean
     #srun -n 1 ncea -v ${var} wrfinput_d01*    ${tensout}
     #srun -n 1 ncks -A temp_${var}_mean wrfinput_d01.ensmean
#end


# ============================================================
# WoFS fixed files
# ============================================================

anavinfo=${FIXwofs}/wofs_anavinfo.txt
SATINFO=${FIXwofs}/wofs_satinfo
CONVINFO=${FIXwofs}/wofs_convinfo.txt
OBSLOCINFO=${FIXwofs}/wofs_obs_locinfo

#OZINFO=${FIXwofs}/wofs_global_ozinfo.txt

# Check fixed files
#  "${OZINFO}"#
for file in \
    "${anavinfo}" \
    "${SATINFO}" \
    "${CONVINFO}" \
    "${OBSLOCINFO}"
do
    if [[ ! -r "${file}" ]]; then
        errmsg="FATAL ERROR: Fixed file ${file} does not exist!"
        echo "${errmsg}"
        exit 1
    fi
done

# Copy fixed files

cp -p "${anavinfo}" anavinfo
cp -p "${SATINFO}" satinfo
cp -p "${CONVINFO}" convinfo
cp -p "${OBSLOCINFO}" obs_locinfo
#cp -p "${OZINFO}" ozinfo

# ============================================================
# Build EnKF namelist
# ============================================================

ENKF_NAMELIST=${PARMwofs}/wofs_enkf_wrf_namelist.sh

if [[ ! -r "${ENKF_NAMELIST}" ]]; then
    errmsg="FATAL ERROR: EnKF namelist configuration ${ENKF_NAMELIST} does not exist!"
    echo "${errmsg}"
    exit 1
fi


# Set EnKF parameters
export PRIOR_INF="${PRIOR_INF}"
export datapath="${DATA}"

echo "PRIOR_INF=${PRIOR_INF}"
echo "datapath=${datapath}"

# Source WoFS EnKF namelist configuration
. "${ENKF_NAMELIST}"

if [[ -z "${enkf_namelist}" ]]; then
    errmsg="FATAL ERROR: enkf_namelist is empty!"
    echo "${errmsg}"
    exit 1
fi

cat << EOF > enkf.nml
${enkf_namelist}
EOF

echo "======================================"
echo "WoFS EnKF namelist"
echo "======================================"

cat enkf.nml

# ============================================================
# Run WoFS EnKF
# ============================================================

if [[ ! -x "${EXECwofs}/wofs_enkf" ]]; then
    errmsg="FATAL ERROR: ${EXECwofs}/wofs_enkf does not exist or is not executable!"
    echo "${errmsg}"
    exit 1
fi

cp "${EXECwofs}/wofs_enkf" .

runline="srun --mpi=pmi2 ./wofs_enkf"

echo "Running WoFS EnKF"
echo "Command: ${runline}"

${runline} < enkf.nml \
    >> "${DATA}/${pgmout}_conv_d${domainid}" \
    2> errfile

export err=$?

if [[ ${err} -ne 0 ]]; then
    errmsg="FATAL ERROR: WoFS EnKF failed for conventional observations!"
    echo "${errmsg}"
    exit "${err}"
fi

cp enkf.nml enkf.nml_conv

ls -l > filelist.d01

# ============================================================
# Calculate ensemble mean analysis
# ============================================================

#if [[ ! -x "${EXECwofs}/wofs_cal_ensmean" ]]; then
#    errmsg="FATAL ERROR: ${EXECwofs}/wofs_cal_ensmean does not exist or is not executable!"
#    echo "${errmsg}"
#    err_exit "${errmsg}"
#fi

#cp "${EXECwofs}/wofs_cal_ensmean" .

# Use member 1 as the initial mean output file
#cp analysis.mem001 analysis.ensmean

#echo "Calculating WoFS ensemble mean analysis"

#srun --mpi=pmi2 ./wofs_cal_ensmean \
#    2 ./ analysis.ensmean analysis.mem ${no_member} \
#    >> "${DATA}/wofs_cal_ensmean_analysis_d${domainid}.output" \
#    2> errfile_meanpost

#export err=$?

#if [[ ${err} -ne 0 ]]; then
#    errmsg="FATAL ERROR: WoFS ensemble mean calculation failed!"
#    echo "${errmsg}"
#    err_exit "${errmsg}"
#fi

# ============================================================
# Save ensemble mean analysis
# ============================================================

#outputfile=${COMIN}/wofs.t${cyc}z.analysis_d${domainid}.mean

#cp -p analysis.ensmean "${outputfile}"

#echo "Ensemble mean analysis saved to ${outputfile}"

# ============================================================
# Job completion
# ============================================================

ls -lrt

msg="JOB ${job} HAS COMPLETED NORMALLY."
echo "${msg}"

exit 0

