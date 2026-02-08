## --------------------------------------------------
## Eir Module <- convenience exports for ECC/compress
## --------------------------------------------------

import ./eir_compression_and_ecc/level0/types
import ./eir_compression_and_ecc/level1/compression_rle
import ./eir_compression_and_ecc/level1/ecc_parity
import ./eir_compression_and_ecc/level1/ecc_hamming12_8
import ./eir_compression_and_ecc/level2/pipeline_ops

export types
export compression_rle
export ecc_parity
export ecc_hamming12_8
export pipeline_ops
