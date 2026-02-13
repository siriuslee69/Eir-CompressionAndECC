## --------------------------------------------------
## Eir Module <- convenience exports for ECC/compress
## --------------------------------------------------

import ./eir_compression_and_ecc/level0/types
import ./eir_compression_and_ecc/level1/compression_rle
import ./eir_compression_and_ecc/level1/compression_lz4
import ./eir_compression_and_ecc/level1/compression_zstd
import ./eir_compression_and_ecc/level1/ecc_parity
import ./eir_compression_and_ecc/level1/ecc_hamming12_8
import ./eir_compression_and_ecc/level1/ecc_ldpc_bitflip
import ./eir_compression_and_ecc/level1/ecc_ldpc_bitflip_simd
import ./eir_compression_and_ecc/deepzip/types as deepzip_types
import ./eir_compression_and_ecc/deepzip/codec as deepzip_codec
import ./eir_compression_and_ecc/deepzip/codec_simd as deepzip_codec_simd
import ./eir_compression_and_ecc/gpzip/types as gpzip_types
import ./eir_compression_and_ecc/gpzip/codec as gpzip_codec
import ./eir_compression_and_ecc/gpzip/codec_simd as gpzip_codec_simd
import ./eir_compression_and_ecc/llbvc/types as llbvc_types
import ./eir_compression_and_ecc/llbvc/codec as llbvc_codec
import ./eir_compression_and_ecc/llbvc/codec_simd as llbvc_codec_simd
import ./eir_compression_and_ecc/psozip/types as psozip_types
import ./eir_compression_and_ecc/psozip/codec as psozip_codec
import ./eir_compression_and_ecc/psozip/codec_simd as psozip_codec_simd
import ./eir_compression_and_ecc/level2/pipeline_ops

export types
export compression_rle
export compression_lz4
export compression_zstd
export ecc_parity
export ecc_hamming12_8
export ecc_ldpc_bitflip
export ecc_ldpc_bitflip_simd
export deepzip_types
export deepzip_codec
export deepzip_codec_simd
export gpzip_types
export gpzip_codec
export gpzip_codec_simd
export llbvc_types
export llbvc_codec
export llbvc_codec_simd
export psozip_types
export psozip_codec
export psozip_codec_simd
export pipeline_ops
