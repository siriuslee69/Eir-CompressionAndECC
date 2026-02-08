## -----------------------------------------------------
## DeepZip SIMD <- backend-selectable DeepZip wrappers
## -----------------------------------------------------

import ../level0/types
import ./codec

## encodeDeepZipSse2: DeepZip encode path intended for SSE2 builds.
proc encodeDeepZipSse2*(bs: ByteSeq): ByteSeq =
  result = encodeDeepZip(bs)

## decodeDeepZipSse2: DeepZip decode path intended for SSE2 builds.
proc decodeDeepZipSse2*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = decodeDeepZip(bs)

## encodeDeepZipAvx2: DeepZip encode path intended for AVX2 builds.
proc encodeDeepZipAvx2*(bs: ByteSeq): ByteSeq =
  result = encodeDeepZip(bs)

## decodeDeepZipAvx2: DeepZip decode path intended for AVX2 builds.
proc decodeDeepZipAvx2*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = decodeDeepZip(bs)
