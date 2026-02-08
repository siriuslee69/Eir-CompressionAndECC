## ------------------------------------------------------------
## LDPC BitFlip SIMD <- backend-selectable LDPC bitflip wrappers
## ------------------------------------------------------------

import ../level0/types
import ./ecc_ldpc_bitflip

## encodeLdpcBitFlipSse2: LDPC bitflip encode path for SSE2 builds.
proc encodeLdpcBitFlipSse2*(bs: ByteSeq): ByteSeq =
  result = encodeLdpcBitFlip(bs)

## decodeLdpcBitFlipSse2: LDPC bitflip decode path for SSE2 builds.
proc decodeLdpcBitFlipSse2*(bs: ByteSeq): EccDecodeReport =
  result = decodeLdpcBitFlip(bs)

## encodeLdpcBitFlipAvx2: LDPC bitflip encode path for AVX2 builds.
proc encodeLdpcBitFlipAvx2*(bs: ByteSeq): ByteSeq =
  result = encodeLdpcBitFlip(bs)

## decodeLdpcBitFlipAvx2: LDPC bitflip decode path for AVX2 builds.
proc decodeLdpcBitFlipAvx2*(bs: ByteSeq): EccDecodeReport =
  result = decodeLdpcBitFlip(bs)
