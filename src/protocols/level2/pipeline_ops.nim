## -----------------------------------------------------
## Pipeline Ops <- switchable compression + ECC pipeline
## -----------------------------------------------------

import std/strutils

import ../level0/types
import ../level1/compression_rle
import ../level1/compression_lz4
import ../level1/compression_zstd
import ../level1/ecc_parity
import ../level1/ecc_hamming12_8
import ../level1/ecc_ldpc_bitflip
import ../deepzip/codec as deepzip_codec
import ../deepzip/codec_simd as deepzip_codec_simd

proc normalizeCompressionAlgorithm*(s: string): CompressionAlgorithm =
  var
    n: string
  n = s.strip().toLowerAscii()
  case n
  of "", "none", "compnone":
    result = compNone
  of "rle", "comprle":
    result = compRle
  of "lz4", "complz4":
    result = compLz4
  of "zstd", "compzstd":
    result = compZstd
  of "deepzip", "compdeepzip":
    result = compDeepZip
  of "deepzip_sse2", "compdeepzipsse2":
    result = compDeepZipSse2
  of "deepzip_avx2", "compdeepzipavx2":
    result = compDeepZipAvx2
  else:
    result = compNone

proc normalizeEccAlgorithm*(s: string): EccAlgorithm =
  var
    n: string
  n = s.strip().toLowerAscii()
  case n
  of "", "none", "eccnone":
    result = eccNone
  of "parity", "eccparity":
    result = eccParity
  of "hamming", "hamming12_8", "ecchamming12_8":
    result = eccHamming12_8
  of "ldpc", "ldpc_bitflip", "eccldpcbitflip":
    result = eccLdpcBitFlip
  else:
    result = eccNone

proc compressionAlgorithmName*(a: CompressionAlgorithm): string =
  case a
  of compNone:
    result = "none"
  of compRle:
    result = "rle"
  of compLz4:
    result = "lz4"
  of compZstd:
    result = "zstd"
  of compDeepZip:
    result = "deepzip"
  of compDeepZipSse2:
    result = "deepzip_sse2"
  of compDeepZipAvx2:
    result = "deepzip_avx2"

proc eccAlgorithmName*(a: EccAlgorithm): string =
  case a
  of eccNone:
    result = "none"
  of eccParity:
    result = "parity"
  of eccHamming12_8:
    result = "hamming12_8"
  of eccLdpcBitFlip:
    result = "ldpc_bitflip"

proc applyCompression(bs: ByteSeq, a: CompressionAlgorithm): ByteSeq =
  case a
  of compNone:
    result = bs
  of compRle:
    result = encodeRle(bs)
  of compLz4:
    result = encodeLz4(bs)
  of compZstd:
    result = encodeZstd(bs)
  of compDeepZip:
    result = deepzip_codec.encodeDeepZip(bs)
  of compDeepZipSse2:
    result = deepzip_codec_simd.encodeDeepZipSse2(bs)
  of compDeepZipAvx2:
    result = deepzip_codec_simd.encodeDeepZipAvx2(bs)

proc undoCompression(bs: ByteSeq, a: CompressionAlgorithm): tuple[ok: bool, payload: ByteSeq, err: string] =
  case a
  of compNone:
    result = (true, bs, "")
  of compRle:
    result = decodeRle(bs)
  of compLz4:
    result = decodeLz4(bs)
  of compZstd:
    result = decodeZstd(bs)
  of compDeepZip:
    result = deepzip_codec.decodeDeepZip(bs)
  of compDeepZipSse2:
    result = deepzip_codec_simd.decodeDeepZipSse2(bs)
  of compDeepZipAvx2:
    result = deepzip_codec_simd.decodeDeepZipAvx2(bs)

proc applyEcc(bs: ByteSeq, a: EccAlgorithm): ByteSeq =
  case a
  of eccNone:
    result = bs
  of eccParity:
    result = encodeParity(bs)
  of eccHamming12_8:
    result = encodeHamming12_8(bs)
  of eccLdpcBitFlip:
    result = encodeLdpcBitFlip(bs)

proc undoEcc(bs: ByteSeq, a: EccAlgorithm): EccDecodeReport =
  case a
  of eccNone:
    result.ok = true
    result.payload = bs
  of eccParity:
    result = decodeParity(bs)
  of eccHamming12_8:
    result = decodeHamming12_8(bs)
  of eccLdpcBitFlip:
    result = decodeLdpcBitFlip(bs)

## encodePipeline: apply compression and then ECC.
## bs: input bytes.
## c: compression algorithm name.
## e: ECC algorithm name.
proc encodePipeline*(bs: ByteSeq, c: string, e: string): ByteSeq =
  var
    ca: CompressionAlgorithm
    ea: EccAlgorithm
    cs: ByteSeq = @[]
  ca = normalizeCompressionAlgorithm(c)
  ea = normalizeEccAlgorithm(e)
  cs = applyCompression(bs, ca)
  result = applyEcc(cs, ea)

## decodePipeline: reverse ECC and compression in order.
## bs: encoded bytes.
## c: compression algorithm name.
## e: ECC algorithm name.
proc decodePipeline*(bs: ByteSeq, c: string, e: string): PipelineDecodeReport =
  var
    ca: CompressionAlgorithm
    ea: EccAlgorithm
    er: EccDecodeReport
    cr: tuple[ok: bool, payload: ByteSeq, err: string]
  ca = normalizeCompressionAlgorithm(c)
  ea = normalizeEccAlgorithm(e)
  er = undoEcc(bs, ea)
  if not er.ok:
    result.ok = false
    result.err = er.err
    return
  cr = undoCompression(er.payload, ca)
  if not cr.ok:
    result.ok = false
    result.err = cr.err
    return
  result.ok = true
  result.payload = cr.payload
  result.correctedBits = er.correctedBits
