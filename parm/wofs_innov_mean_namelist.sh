
#!/bin/bash

###############################################################################
# WoFS ensemble innovation mean namelist generator
#
# Purpose:
#   Generate namelist for calculating ensemble-mean observation innovations.
#
# Runtime variables:
#   NMEM_ENKF = Number of ensemble members
#   OBTYPE    = Observation type (conv, etc.)
#
# Output:
#   innov_namelist
#
###############################################################################

###############################################################################
# Configuration
###############################################################################

NMEM_ENKF=${NMEM_ENKF:-36}
OBTYPE=${OBTYPE:-conv}

###############################################################################
# Validate configuration
###############################################################################

if [[ ! "${NMEM_ENKF}" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: Invalid NMEM_ENKF: ${NMEM_ENKF}"
    return 1
fi

INFILE_PREFIX="diag_${OBTYPE}_ges.mem"
OUTFILE="diag_${OBTYPE}_ges.ensmean"
NUM_DIGITS=3

#case "${OBTYPE}" in
#    conv)
        #INFILE_PREFIX="diag_conv_ges.mem"
        #OUTFILE="diag_conv_ges.ensmean"
        #NUM_DIGITS=3
        #;;
    #*)
        #echo "ERROR: Unsupported observation type: ${OBTYPE}"
        #echo "Supported types: conv"
        #return 1
        #;;
#esac

###############################################################################
# Generate innovation mean namelist
###############################################################################

innov_namelist=$(cat << EOF
 &iosetup
  nmem = ${NMEM_ENKF},
  infilename='${INFILE_PREFIX}',
  num_digit_in_filename = ${NUM_DIGITS},
  outfilename='${OUTFILE}',
 /
EOF
)

###############################################################################
# Diagnostics
###############################################################################

echo "======================================"
echo "WoFS innovation mean configuration"
echo "======================================"
echo "NMEM_ENKF = ${NMEM_ENKF}"
echo "OBTYPE    = ${OBTYPE}"
echo "INFILE    = ${INFILE_PREFIX}"
echo "OUTFILE   = ${OUTFILE}"
echo "======================================"

###############################################################################
# End
###############################################################################

