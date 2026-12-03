#!/bin/ksh -l
################################################################################
####  UNIX Script Documentation Block
#                      .                                             .
# WoFS PREP BEFORE DA 
# 1. Prepare an ensemble mean file 
# 2. Init a prior file if not exist
# 3. Apply prior inflaiton
#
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
# Calculate ensemble mean 
# ============================================================
# need to be updated in furture

# ============================================================
# Calculate ensemble mean for selected WRF variables
# ============================================================

set -u

# Initialize ensemble mean file
cp -f wrfinput_d01.1 wrfinput_d01.ensmean

if [[ $? -ne 0 ]]; then
    echo "FATAL ERROR: Failed to initialize wrfinput_d01.ensmean"
    #exit 1
fi

# Variables to calculate ensemble mean
rm -f temp_MU_mean
rm -f temp_REFL_10CM_mean

for var in MU REFL_10CM; do

    tensout="temp_${var}_mean"

    echo "======================================"
    echo "Calculating ensemble mean for ${var}"
    echo "======================================"

    # Calculate ensemble mean
    ncea -v "${var}" wrfinput_d01* "${tensout}"

    if [[ $? -ne 0 ]]; then
        echo "FATAL ERROR: ncea failed for variable ${var}"
        echo "Output file: ${tensout}"
        #exit 1
    fi

    # Check output file
    if [[ ! -s "${tensout}" ]]; then
        echo "FATAL ERROR: Missing or empty output file: ${tensout}"
        #exit 1
    fi

    # Append ensemble mean variable to ensemble mean file
    ncks -A "${tensout}" wrfinput_d01.ensmean

    if [[ $? -ne 0 ]]; then
        echo "FATAL ERROR: ncks failed for variable ${var}"
        echo "Input file: ${tensout}"
        echo "Target file: wrfinput_d01.ensmean"
        #exit 1
    fi

    echo "Successfully processed ${var}"

done

# Final output validation
if [[ ! -s wrfinput_d01.ensmean ]]; then
    echo "FATAL ERROR: wrfinput_d01.ensmean is missing or empty"
    exit 1
fi

echo "======================================"
echo "Successfully generated ensemble mean:"
echo "wrfinput_d01.ensmean"
echo "======================================"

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


# ----------------------------------------------------------------------
# Prior inflation
# ----------------------------------------------------------------------

if [[ "${PRIOR_INF}" != "1" ]]; then
    echo "Prior inflation disabled for ${datea}"
    exit 0
fi

# ----------------------------------------------------------------------
# Initialize inflation files if either is missing
# ----------------------------------------------------------------------

if [[ ! -e "${DATA}/prior_inf_d01.1" || \
      ! -e "${DATA}/prior_inf_sd_d01.1" ]]; then

    echo "Initializing prior inflation files for ${time_str}"

    # --------------------------------------------------------------
    # Check and copy init_inf executable
    # --------------------------------------------------------------

    if [[ ! -x "${EXECwofs}/init_inf" ]]; then
        errmsg="FATAL ERROR: ${EXECwofs}/init_inf does not exist or is not executable!"
        echo "${errmsg}"
        exit 1
    fi

    cp -p "${EXECwofs}/init_inf" .

    if [[ $? -ne 0 ]]; then
        echo "FATAL ERROR: Failed to copy init_inf"
        exit 1
    fi

    # --------------------------------------------------------------
    # Check and copy prior_inf executable
    # --------------------------------------------------------------

    if [[ ! -x "${EXECwofs}/prior_inf" ]]; then
        errmsg="FATAL ERROR: ${EXECwofs}/prior_inf does not exist or is not executable!"
        echo "${errmsg}"
        exit 1
    fi

    cp -p "${EXECwofs}/prior_inf" .

    if [[ $? -ne 0 ]]; then
        echo "FATAL ERROR: Failed to copy prior_inf"
        exit 1
    fi

    # --------------------------------------------------------------
    # Run init_inf
    # --------------------------------------------------------------

    echo "Running init_inf"

    srun  --mpi=pmi2  ./init_inf

    rc=$?

    if [[ ${rc} -eq 0 ]]; then

        echo "Successfully completed init_inf"

        if [[ ! -s "${DATA}/prior_inf_d01.1" || \
              ! -s "${DATA}/prior_inf_sd_d01.1" ]]; then
            echo "FATAL ERROR: init_inf completed but inflation files are missing or empty"
            exit 1
        fi

        touch "${DATA}/init_inf_done"

    else

        echo "FATAL ERROR: init_inf failed with status ${rc}"
        exit 1

    fi

    # --------------------------------------------------------------
    # Run prior_inf
    # --------------------------------------------------------------

    echo "Running prior_inf"

    srun  --mpi=pmi2  ./prior_inf

    rc=$?

    if [[ ${rc} -eq 0 ]]; then

        echo "Successfully completed prior_inf"

        touch "${DATA}/prior_inf_done"

    else

        echo "FATAL ERROR: prior_inf failed with status ${rc}"
        exit 1

    fi

fi

# ----------------------------------------------------------------------
# Prior inflation initialization completed
# ----------------------------------------------------------------------

echo "Prior inflation initialization completed for ${time_str}"


exit 0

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

