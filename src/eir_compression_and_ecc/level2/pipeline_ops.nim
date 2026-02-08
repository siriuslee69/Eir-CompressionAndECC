## -----------------------------------------------------
## Pipeline Ops <- switchable compression + ECC pipeline
## -----------------------------------------------------

import std/strutils

import ../level0/types
import ../level1/compression_rle
import ../level1/ecc_parity
import ../level1/ecc_hamming12_8

proc normalizeCompressionAlgorithm*(s: string): CompressionAlgorithm =
  var
    n: string
  n = s.strip().toLowerAscii()
  case n
  of "", "none", "compnone":
    result = compNone
  of "rle", "comprle":
    result = compRle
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
  else:
    result = eccNone

proc compressionAlgorithmName*(a: CompressionAlgorithm): string =
  case a
  of compNone:
    result = "none"
  of compRle:
    result = "rle"

proc eccAlgorithmName*(a: EccAlgorithm): string =
  case a
  of eccNone:
    result = "none"
  of eccParity:
    result = "parity"
  of eccHamming12_8:
    result = "hamming12_8"

proc applyCompression(bs: ByteSeq, a: CompressionAlgorithm): ByteSeq =
  case a
  of compNone:
    result = bs
  of compRle:
    result = encodeRle(bs)

proc undoCompression(bs: ByteSeq, a: CompressionAlgorithm): tuple[ok: bool, payload: ByteSeq, err: string] =
  case a
  of compNone:
    result = (true, bs, "")
  of compRle:
    result = decodeRle(bs)

proc applyEcc(bs: ByteSeq, a: EccAlgorithm): ByteSeq =
  case a
  of eccNone:
    result = bs
  of eccParity:
    result = encodeParity(bs)
  of eccHamming12_8:
    result = encodeHamming12_8(bs)

proc undoEcc(bs: ByteSeq, a: EccAlgorithm): EccDecodeReport =
  case a
  of eccNone:
    result.ok = true
    result.payload = bs
  of eccParity:
    result = decodeParity(bs)
  of eccHamming12_8:
    result = decodeHamming12_8(bs)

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
