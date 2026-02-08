## --------------------------------------------------
## GP-Zip SIMD <- backend-selectable GP-Zip wrappers
## --------------------------------------------------

import ../level0/types
import ./codec

## encodeGpZipSse2: GP-Zip encode path intended for SSE2 builds.
proc encodeGpZipSse2*(bs: ByteSeq): ByteSeq =
  result = encodeGpZip(bs)

## decodeGpZipSse2: GP-Zip decode path intended for SSE2 builds.
proc decodeGpZipSse2*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = decodeGpZip(bs)

## encodeGpZipAvx2: GP-Zip encode path intended for AVX2 builds.
proc encodeGpZipAvx2*(bs: ByteSeq): ByteSeq =
  result = encodeGpZip(bs)

## decodeGpZipAvx2: GP-Zip decode path intended for AVX2 builds.
proc decodeGpZipAvx2*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = decodeGpZip(bs)
