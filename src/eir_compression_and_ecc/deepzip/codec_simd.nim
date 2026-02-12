## ---------------------------------------------------------
## DeepZip SIMD <- SSE2/AVX2 residual-XOR DeepZip backends
## ---------------------------------------------------------

import ../level0/types
import ../level1/compression_rle
when defined(amd64) or defined(i386):
  import nimsimd/sse2
  when defined(eirEnableAvx2):
    {.passC: "-mavx2".}
    import nimsimd/avx2

const
  ## Four-byte marker at the start of every DeepZip payload.
  deepZipSignature: array[4, uint8] = [69'u8, 68'u8, 90'u8, 49'u8] ## "EDZ1"
  ## Number of predictor state lanes used by this lightweight model.
  hiddenCount = 8

## Writes the fixed DeepZip format signature to an output buffer.
proc appendSignature(bs: var ByteSeq, signatureBytes: array[4, uint8]) =
  var
    i: int = 0
  i = 0
  while i < 4:
    bs.add(signatureBytes[i])
    i = i + 1

## Returns true when the input starts with the expected format signature.
proc hasSignature(bs: ByteSeq, signatureBytes: array[4, uint8]): bool =
  var
    i: int = 0
  if bs.len < 4:
    return false
  i = 0
  while i < 4:
    if bs[i] != signatureBytes[i]:
      return false
    i = i + 1
  result = true

## Appends a 64-bit unsigned integer in little-endian byte order.
proc appendU64Le(bs: var ByteSeq, v: uint64) =
  var
    i: int = 0
  i = 0
  while i < 8:
    bs.add(uint8((v shr (i * 8)) and 0xff'u64))
    i = i + 1

## Reads a 64-bit unsigned integer in little-endian byte order.
proc readU64Le(bs: ByteSeq, o: int): uint64 =
  var
    i: int = 0
    v: uint64 = 0'u64
  i = 0
  while i < 8:
    v = v or (uint64(bs[o + i]) shl (i * 8))
    i = i + 1
  result = v

## Clamps a signed 32-bit value to a closed range [lo, hi].
proc clampI32(v: int32, lo: int32, hi: int32): int32 =
  if v < lo:
    return lo
  if v > hi:
    return hi
  result = v

## Predicts the next byte from four previous bytes and recurrent state.
proc predictByte(state: array[hiddenCount, int32], p1: uint8, p2: uint8, p3: uint8, p4: uint8): uint8 =
  const
    inWeights: array[hiddenCount, array[4, int32]] = [
      [19'i32, 7'i32, 3'i32, 1'i32],
      [17'i32, -5'i32, 9'i32, 2'i32],
      [13'i32, 11'i32, -3'i32, 5'i32],
      [23'i32, -9'i32, 4'i32, 1'i32],
      [29'i32, 3'i32, -7'i32, 6'i32],
      [31'i32, -11'i32, 5'i32, -2'i32],
      [37'i32, 13'i32, -1'i32, 3'i32],
      [41'i32, -15'i32, 8'i32, -4'i32]
    ]
    recWeights: array[hiddenCount, int32] = [11'i32, 9'i32, 7'i32, 5'i32, 3'i32, 2'i32, 4'i32, 6'i32]
    outWeights: array[hiddenCount, int32] = [9'i32, -7'i32, 11'i32, 5'i32, -3'i32, 13'i32, 4'i32, -2'i32]
  var
    i: int = 0
    h: int32 = 0'i32
    sum: int32 = 0'i32
    pred: int32 = 0'i32
  i = 0
  while i < hiddenCount:
    h = state[i] * recWeights[i]
    h = h + int32(p1) * inWeights[i][0]
    h = h + int32(p2) * inWeights[i][1]
    h = h + int32(p3) * inWeights[i][2]
    h = h + int32(p4) * inWeights[i][3]
    h = h div 256'i32
    h = clampI32(h, -128'i32, 127'i32)
    sum = sum + h * outWeights[i]
    i = i + 1
  sum = sum + int32(p1) * 96'i32
  sum = sum + int32(p2) * 32'i32
  sum = sum + 16384'i32
  pred = sum div 128'i32
  pred = clampI32(pred, 0'i32, 255'i32)
  result = uint8(pred)

## Updates recurrent state after one ground-truth byte is observed.
proc updateState(state: var array[hiddenCount, int32], actual: uint8, p1: uint8, p2: uint8) =
  var
    i: int = 0
    mixed: int32 = 0'i32
    target: int32 = 0'i32
    blended: int32 = 0'i32
  i = 0
  while i < hiddenCount:
    mixed = int32(p1 xor uint8((i * 29) and 0xff))
    target = int32(actual) - mixed
    blended = (state[i] * 7'i32) + (target * 13'i32) + (int32(p2) * 3'i32) - 384'i32
    blended = blended div 8'i32
    state[i] = clampI32(blended, -1024'i32, 1023'i32)
    i = i + 1

## XOR helper that uses SSE2 vectors and falls back to scalar tails.
proc xorBytesSse2(a: ByteSeq, b: ByteSeq): ByteSeq =
  var
    n: int = min(a.len, b.len)
    i: int = 0
  result = newSeq[uint8](n)
  when defined(amd64) or defined(i386):
    i = 0
    while i + 15 < n:
      mm_storeu_si128(
        cast[pointer](unsafeAddr result[i]),
        mm_xor_si128(
          mm_loadu_si128(cast[pointer](unsafeAddr a[i])),
          mm_loadu_si128(cast[pointer](unsafeAddr b[i]))
        )
      )
      i = i + 16
  while i < n:
    result[i] = a[i] xor b[i]
    i = i + 1

## XOR helper that uses AVX2 vectors and falls back to SSE2/scalar tails.
proc xorBytesAvx2(a: ByteSeq, b: ByteSeq): ByteSeq =
  when (defined(amd64) or defined(i386)) and defined(eirEnableAvx2):
    var
      n: int = min(a.len, b.len)
      i: int = 0
    result = newSeq[uint8](n)
    i = 0
    while i + 31 < n:
      mm256_storeu_si256(
        cast[pointer](unsafeAddr result[i]),
        mm256_xor_si256(
          mm256_loadu_si256(cast[pointer](unsafeAddr a[i])),
          mm256_loadu_si256(cast[pointer](unsafeAddr b[i]))
        )
      )
      i = i + 32
    while i < n:
      result[i] = a[i] xor b[i]
      i = i + 1
  else:
    result = xorBytesSse2(a, b)

## Shared SIMD encoder path. Prediction stays scalar; residual XOR uses SIMD.
proc encodeDeepZipWithBackend(bs: ByteSeq, avx2Backend: bool): ByteSeq =
  var
    preds: ByteSeq = newSeq[uint8](bs.len)
    residual: ByteSeq = @[]
    packed: ByteSeq = @[]
    state: array[hiddenCount, int32]
    i: int = 0
    p1: uint8 = 0'u8
    p2: uint8 = 0'u8
    p3: uint8 = 0'u8
    p4: uint8 = 0'u8
    pred: uint8 = 0'u8
    b: uint8 = 0'u8
  i = 0
  while i < bs.len:
    b = bs[i]
    pred = predictByte(state, p1, p2, p3, p4)
    preds[i] = pred
    updateState(state, b, p1, p2)
    p4 = p3
    p3 = p2
    p2 = p1
    p1 = b
    i = i + 1
  if avx2Backend:
    residual = xorBytesAvx2(bs, preds)
  else:
    residual = xorBytesSse2(bs, preds)
  packed = encodeRle(residual)
  result = @[]
  appendSignature(result, deepZipSignature)
  appendU64Le(result, uint64(bs.len))
  result.add(packed)

## Shared decoder path for all DeepZip backends.
proc decodeDeepZipCommon(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  var
    targetLen: int = 0
    packed: ByteSeq = @[]
    rleDecoded: tuple[ok: bool, payload: ByteSeq, err: string]
    outBs: ByteSeq = @[]
    state: array[hiddenCount, int32]
    i: int = 0
    p1: uint8 = 0'u8
    p2: uint8 = 0'u8
    p3: uint8 = 0'u8
    p4: uint8 = 0'u8
    pred: uint8 = 0'u8
    b: uint8 = 0'u8
  if bs.len < 12:
    return (false, outBs, "deepzip payload too short")
  if not hasSignature(bs, deepZipSignature):
    return (false, outBs, "deepzip invalid format signature")
  targetLen = int(readU64Le(bs, 4))
  packed = bs[12 .. ^1]
  rleDecoded = decodeRle(packed)
  if not rleDecoded.ok:
    return (false, outBs, "deepzip residual decode failed: " & rleDecoded.err)
  if rleDecoded.payload.len != targetLen:
    return (false, outBs, "deepzip residual length mismatch")
  outBs = newSeq[uint8](targetLen)
  i = 0
  while i < targetLen:
    pred = predictByte(state, p1, p2, p3, p4)
    b = rleDecoded.payload[i] xor pred
    outBs[i] = b
    updateState(state, b, p1, p2)
    p4 = p3
    p3 = p2
    p2 = p1
    p1 = b
    i = i + 1
  result = (true, outBs, "")

## encodeDeepZipSse2: DeepZip encode path for SSE2 backend.
proc encodeDeepZipSse2*(bs: ByteSeq): ByteSeq =
  result = encodeDeepZipWithBackend(bs, false)

## decodeDeepZipSse2: DeepZip decode path for SSE2 backend.
proc decodeDeepZipSse2*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = decodeDeepZipCommon(bs)

## encodeDeepZipAvx2: DeepZip encode path for AVX2 backend.
proc encodeDeepZipAvx2*(bs: ByteSeq): ByteSeq =
  result = encodeDeepZipWithBackend(bs, true)

## decodeDeepZipAvx2: DeepZip decode path for AVX2 backend.
proc decodeDeepZipAvx2*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = decodeDeepZipCommon(bs)
