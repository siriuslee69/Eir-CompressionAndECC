## --------------------------------------------------
## Eir Module <- convenience exports for ECC/compress
## --------------------------------------------------

import ./protocols/level0/types
import ./protocols/level1/compression_rle
import ./protocols/level1/compression_document_bw
import ./protocols/level1/compression_lz4
import ./protocols/level1/compression_deflate
import ./protocols/level1/compression_zstd
import ./protocols/level1/compression_opus
import ./protocols/level1/http_content_coding
import ./protocols/level1/ecc_parity
import ./protocols/level1/ecc_hamming12_8
import ./protocols/level1/ecc_ldpc_bitflip
import ./protocols/level1/ecc_sliding_window_rlc
import ./protocols/level1/ecc_reed_solomon
import ./protocols/deepzip/types as deepzip_types
import ./protocols/deepzip/codec as deepzip_codec
import ./protocols/deepzip/codec_simd as deepzip_codec_simd
import ./protocols/llbvc/types as llbvc_types
import ./protocols/llbvc/codec as llbvc_codec
import ./protocols/level2/pipeline_ops

export types
export compression_rle
export compression_document_bw
export compression_lz4
export compression_deflate
export compression_zstd
export compression_opus
export http_content_coding
export ecc_parity
export ecc_hamming12_8
export ecc_ldpc_bitflip
export ecc_sliding_window_rlc
export ecc_reed_solomon
export deepzip_types
export deepzip_codec
export deepzip_codec_simd
export llbvc_types
export llbvc_codec
export pipeline_ops
