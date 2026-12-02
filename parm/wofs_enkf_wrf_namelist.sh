#!/bin/bash

###############################################################################
# WoFS EnKF WRF namelist configuration
#
# Purpose:
#   Dynamically generate the WoFS EnKF namelist.
#
# Runtime variables:
#   PDY        = YYYYMMDD
#   cyc        = HH
#   subcyc     = MM
#   COMIN      = Ensemble background directory
#   NMEM_ENKF  = Number of ensemble members
#
# Output:
#   enkf_namelist
#
###############################################################################

###############################################################################
# Check required environment variables
###############################################################################

: "${PDY:?ERROR: PDY is not defined}"
: "${cyc:?ERROR: cyc is not defined}"
: "${COMIN:?ERROR: COMIN is not defined}"

subcyc=${subcyc:-00}
NMEM_ENKF=${NMEM_ENKF:-36}

###############################################################################
# Format analysis date
###############################################################################

cyc=$(printf "%02d" "${cyc}")
subcyc=$(printf "%02d" "${subcyc}")

datestring="${PDY}${cyc}${subcyc}"

###############################################################################
# Format data path
###############################################################################
# Preserve datapath from driver if provided.
# Otherwise, use COMIN as the default.

datapath=${datapath:-"${COMIN%/}/"}
# Ensure trailing slash
datapath="${datapath%/}/"

###############################################################################
# Validate configuration
###############################################################################

if [[ ! -d "${datapath}" ]]; then
    echo "ERROR: EnKF data directory does not exist: ${datapath}"
    return 1
fi

if [[ ! "${NMEM_ENKF}" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: Invalid NMEM_ENKF: ${NMEM_ENKF}"
    return 1
fi

###############################################################################
# Export configuration
###############################################################################

export datestring
export datapath
export NMEM_ENKF
export PRIOR_INF

echo "======================================"
echo "WoFS EnKF namelist configuration"
echo "======================================"
echo "datestring = ${datestring}"
echo "datapath   = ${datapath}"
echo "nanals     = ${NMEM_ENKF}"
echo "======================================"

###############################################################################
# Generate EnKF namelist
###############################################################################

enkf_namelist=$(cat << EOF
  &nam_enkf
datestring="${datestring}",
datapath="${datapath}",
analpertwtnh=0.0,
analpertwtsh=0.0,
analpertwttr=0.0,
  lupd_satbiasc=.true.,
  zhuberleft=1.e10,
  zhuberright=1.e10,
  huber=.false.,
  varqc=.false.,
  covinflatemax=1.e2,
  covinflatemin=1.0,
  pseudo_rh=.false.,
corrlengthnh=460,
corrlengthsh=460,
corrlengthtr=460,
  obtimelnh=1.e30,
  obtimelsh=1.e30,
  obtimeltr=1.e30,
  iassim_order=0,
lnsigcutoffnh=0.45,
lnsigcutoffsh=0.45,
lnsigcutofftr=0.45,
  lnsigcutoffsatnh=1.0,
  lnsigcutoffsatsh=1.0,
  lnsigcutoffsattr=1.0,
lnsigcutoffpsnh=0.45,
lnsigcutoffpssh=0.45,
lnsigcutoffpstr=0.45,
  simple_partition=.true.,
nlons=300,
nlats=300,
  regional=.true.,
  smoothparm=-1,
  readin_localization=.false.,
  saterrfact=1.0,
  numiter=4,
  newpc4pred=.true.,
  adp_anglebc=.true.,
  angord=4,
  sprd_tol=3.25,
  paoverpb_thresh=1,
  reducedgrid=.false.,
nlevs=50,
nanals=${NMEM_ENKF},
nvars=22,
  deterministic=.true.,
  sortinc=.true.,
  letkf_flag=.false.,
  univaroz=.false.,
fgfileprefixes = 'wrfinput_d01.','','','','','','',
anlfileprefixes = 'wrfinput_d01.','','','','','','',
prior_inf=${PRIOR_INF},
  prior_inf_initial=1.0,
  prior_inf_sd_initial=0.6,
  prior_inf_damping=0.9,
  prior_inf_lower_bound=1.0,
  prior_inf_upper_bound=100.0,
  prior_inf_sd_lower_bound=0.6,
prior_inf_file = 'prior_inf_d01',
prior_inf_sd_file = 'prior_inf_sd_d01',
 /
  &satobs_enkf
  sattypes_rad(1)    = 'abi_g16',       dsis(1)= 'abi_g16',
  sattypes_rad(2)    = 'abi_g18',       dsis(2)= 'abi_g18',
  sattypes_rad(3)    = 'abi_g19',       dsis(2)= 'abi_g19',
 /
  &ozobs_enkf

 /
  &nam_wrf
  arw=.true.,
  nmm=.false.,
 /
EOF
)

###############################################################################
# End of namelist configuration
###############################################################################
