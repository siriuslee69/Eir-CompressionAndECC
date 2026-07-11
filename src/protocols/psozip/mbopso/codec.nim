## ---------------------------------------------------------------
## MBOPSO Codec <- bit-level predictive codec with opposition guide
## ---------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
when defined(amd64) or defined(i386):
  import simd_nexus/sequences/byte_streams
  import nimsimd/sse2
  when defined(eirEnableAvx2):
    {.passC: "-mavx2".}
    import nimsimd/avx2

const
  ## mbOPsoSignature: payload signature tag for MBOPSO packets.
  mbOPsoSignature* : array[4, uint8] = [69'u8, 80'u8, 77'u8, 51'u8] ## "EPM3"
  mbOPsoHeaderLen = 20


proc appendSignature(bs: var ByteSeq, signature: array[4, uint8]) =
  ## bs: output payload buffer.
  ## signature: 4-byte signature tag to append.
  var
    i: int = 0
  while i < 4:
    bs.add(signature[i])
    i = i + 1

proc hasSignature(bs: ByteSeq, signature: array[4, uint8]): bool =
  ## bs: input payload buffer.
  ## signature: expected 4-byte signature tag.
  var
    i: int = 0
  if bs.len < 4:
    return false
  while i < 4:
    if bs[i] != signature[i]:
      return false
    i = i + 1
  result = true

proc appendU64Le(bs: var ByteSeq, v: uint64) =
  ## bs: output payload buffer.
  ## v: value encoded as little-endian uint64.
  var
    i: int = 0
  while i < 8:
    bs.add(uint8((v shr (i * 8)) and 0xff'u64))
    i = i + 1

proc readU64Le(bs: ByteSeq, o: int): uint64 =
  ## bs: input payload buffer.
  ## o: byte offset of little-endian uint64.
  var
    i: int = 0
    v: uint64 = 0'u64
  while i < 8:
    v = v or (uint64(bs[o + i]) shl (i * 8))
    i = i + 1
  result = v

proc initRng(seed: uint64): MbORng =
  ## seed: requested deterministic seed.
  result.s = seed
  if result.s == 0'u64:
    result.s = 0x9E37_79B9_7F4A_7C15'u64

proc nextU64(r: var MbORng): uint64 =
  ## r: mutable xorshift rng state.
  var
    x: uint64 = r.s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  r.s = x
  result = x

proc nextU8(r: var MbORng): uint8 =
  ## r: mutable rng state.
  result = uint8(nextU64(r) and 0xff'u64)

proc probToThreshold(p: float64): uint8 =
  ## p: probability in [0, 1].
  var
    v: int = 0
  if p <= 0.0:
    return 0'u8
  if p >= 1.0:
    return 255'u8
  v = int(p * 255.0 + 0.5)
  if v < 0:
    v = 0
  if v > 255:
    v = 255
  result = uint8(v)

proc randomMaskByThreshold(r: var MbORng, t: uint8): uint8 =
  ## r: mutable rng state.
  ## t: lane threshold where sampled byte <= t sets the bit.
  var
    i: int = 0
    u: uint8 = 0'u8
    m: uint8 = 0'u8
  if t == 0'u8:
    return 0'u8
  if t == 255'u8:
    return 255'u8
  while i < 8:
    u = nextU8(r)
    if u <= t:
      m = m or uint8(1'u8 shl i)
    i = i + 1
  result = m

proc randomMaskByProb(r: var MbORng, p: float64): uint8 =
  ## r: mutable rng state.
  ## p: probability of setting each bit.
  result = randomMaskByThreshold(r, probToThreshold(p))

proc lerpProb(a: float64, b: float64, i: int, n: int): float64 =
  ## a: start probability.
  ## b: stop probability.
  ## i: current position index.
  ## n: total stream length.
  var
    t: float64 = 0.0
  if n <= 1:
    return a
  t = float64(i) / float64(n - 1)
  result = a + (b - a) * t

when defined(amd64) or defined(i386):
  proc loadMask16(r: var MbORng, p: float64): M128i =
    ## r: mutable rng state.
    ## p: probability for each lane byte mask.
    var
      t: array[16, uint8]
      lane: int = 0
    while lane < 16:
      t[lane] = randomMaskByProb(r, p)
      lane = lane + 1
    result = mm_loadu_si128(cast[pointer](unsafeAddr t[0]))

  proc loadLerpMask16(r: var MbORng, a: float64, b: float64,
      baseIndex: int, n: int): M128i =
    ## r: mutable rng state.
    ## a: start probability.
    ## b: stop probability.
    ## baseIndex: first logical byte index represented by this SIMD lane.
    ## n: total stream length.
    var
      t: array[16, uint8]
      lane: int = 0
      idx: int = 0
      p: float64 = 0.0
    while lane < 16:
      idx = baseIndex + lane
      if idx < n:
        p = lerpProb(a, b, idx, n)
      elif n > 0:
        p = lerpProb(a, b, n - 1, n)
      else:
        p = a
      t[lane] = randomMaskByProb(r, p)
      lane = lane + 1
    result = mm_loadu_si128(cast[pointer](unsafeAddr t[0]))

  proc updateGlobalSse(s: var MbOStateSse, rawLane: M128i) =
    ## s: mutable SSE predictor state.
    ## rawLane: packed reconstructed bytes for the current step.
    var
      rawBytes: array[16, uint8] = laneToBytes(rawLane)
      gBytes: array[16, uint8] = laneToBytes(s.g)
      lane: int = 0
      bit: int = 0
      bitMask: uint8 = 0'u8
      half: int = 0
    while lane < 16:
      s.seen[lane] = s.seen[lane] + 1
      half = (s.seen[lane] + 1) div 2
      bit = 0
      while bit < 8:
        bitMask = uint8(1'u8 shl bit)
        if (rawBytes[lane] and bitMask) != 0'u8:
          s.ones[bit][lane] = s.ones[bit][lane] + 1
        if s.ones[bit][lane] >= half:
          gBytes[lane] = gBytes[lane] or bitMask
        else:
          gBytes[lane] = gBytes[lane] and (not bitMask)
        bit = bit + 1
      lane = lane + 1
    s.g = mm_loadu_si128(cast[pointer](unsafeAddr gBytes[0]))

  proc advanceStateSse(s: var MbOStateSse, rawLane: M128i, laneIndex: int,
      n: int, cfg: MbOPsoConfig, r: var MbORng) =
    ## s: mutable SSE predictor state.
    ## rawLane: packed reconstructed bytes for the current step.
    ## laneIndex: packed lane index in the byte stream.
    ## n: total stream length.
    ## cfg: MBOPSO update parameters.
    ## r: mutable rng state.
    let
      baseIndex = laneIndex * sseByteLaneWidth
      keepMask = loadLerpMask16(r, cfg.alphaStart, cfg.alphaStop, baseIndex, n)
      guideMask = loadMask16(r, cfg.alpha2)
      oppositeMask = loadMask16(r, cfg.opposite)
      jumpMask = loadMask16(r, cfg.beta)
      guide = mm_or_si128(
        mm_andnot_si128(guideMask, s.p),
        mm_and_si128(guideMask, s.g)
      )
      allOnes = mm_set1_epi8(-1'i8)
      oppositeGuide = mm_xor_si128(guide, allOnes)
      blendedGuide = mm_or_si128(
        mm_and_si128(oppositeMask, oppositeGuide),
        mm_andnot_si128(oppositeMask, guide)
      )
      candidate = mm_or_si128(
        mm_and_si128(keepMask, s.x),
        mm_andnot_si128(keepMask, blendedGuide)
      )
      jump = mm_xor_si128(candidate, s.g)
    s.x = mm_or_si128(
      mm_and_si128(jumpMask, jump),
      mm_andnot_si128(jumpMask, candidate)
    )
    s.p = rawLane
    updateGlobalSse(s, rawLane)

  when defined(eirEnableAvx2):
    proc loadMask32(r: var MbORng, p: float64): M256i =
      ## r: mutable rng state.
      ## p: probability for each lane byte mask.
      var
        t: array[32, uint8]
        lane: int = 0
      while lane < 32:
        t[lane] = randomMaskByProb(r, p)
        lane = lane + 1
      result = mm256_loadu_si256(cast[pointer](unsafeAddr t[0]))

    proc loadLerpMask32(r: var MbORng, a: float64, b: float64,
        baseIndex: int, n: int): M256i =
      ## r: mutable rng state.
      ## a: start probability.
      ## b: stop probability.
      ## baseIndex: first logical byte index represented by this SIMD lane.
      ## n: total stream length.
      var
        t: array[32, uint8]
        lane: int = 0
        idx: int = 0
        p: float64 = 0.0
      while lane < 32:
        idx = baseIndex + lane
        if idx < n:
          p = lerpProb(a, b, idx, n)
        elif n > 0:
          p = lerpProb(a, b, n - 1, n)
        else:
          p = a
        t[lane] = randomMaskByProb(r, p)
        lane = lane + 1
      result = mm256_loadu_si256(cast[pointer](unsafeAddr t[0]))

    proc updateGlobalAvx(s: var MbOStateAvx, rawLane: M256i) =
      ## s: mutable AVX predictor state.
      ## rawLane: packed reconstructed bytes for the current step.
      var
        rawBytes: array[32, uint8] = laneToBytes(rawLane)
        gBytes: array[32, uint8] = laneToBytes(s.g)
        lane: int = 0
        bit: int = 0
        bitMask: uint8 = 0'u8
        half: int = 0
      while lane < 32:
        s.seen[lane] = s.seen[lane] + 1
        half = (s.seen[lane] + 1) div 2
        bit = 0
        while bit < 8:
          bitMask = uint8(1'u8 shl bit)
          if (rawBytes[lane] and bitMask) != 0'u8:
            s.ones[bit][lane] = s.ones[bit][lane] + 1
          if s.ones[bit][lane] >= half:
            gBytes[lane] = gBytes[lane] or bitMask
          else:
            gBytes[lane] = gBytes[lane] and (not bitMask)
          bit = bit + 1
        lane = lane + 1
      s.g = mm256_loadu_si256(cast[pointer](unsafeAddr gBytes[0]))

    proc advanceStateAvx(s: var MbOStateAvx, rawLane: M256i, laneIndex: int,
        n: int, cfg: MbOPsoConfig, r: var MbORng) =
      ## s: mutable AVX predictor state.
      ## rawLane: packed reconstructed bytes for the current step.
      ## laneIndex: packed lane index in the byte stream.
      ## n: total stream length.
      ## cfg: MBOPSO update parameters.
      ## r: mutable rng state.
      let
        baseIndex = laneIndex * avxByteLaneWidth
        keepMask = loadLerpMask32(r, cfg.alphaStart, cfg.alphaStop, baseIndex, n)
        guideMask = loadMask32(r, cfg.alpha2)
        oppositeMask = loadMask32(r, cfg.opposite)
        jumpMask = loadMask32(r, cfg.beta)
        guide = mm256_or_si256(
          mm256_andnot_si256(guideMask, s.p),
          mm256_and_si256(guideMask, s.g)
        )
        allOnes = mm256_set1_epi8(-1'i8)
        oppositeGuide = mm256_xor_si256(guide, allOnes)
        blendedGuide = mm256_or_si256(
          mm256_and_si256(oppositeMask, oppositeGuide),
          mm256_andnot_si256(oppositeMask, guide)
        )
        candidate = mm256_or_si256(
          mm256_and_si256(keepMask, s.x),
          mm256_andnot_si256(keepMask, blendedGuide)
        )
        jump = mm256_xor_si256(candidate, s.g)
      s.x = mm256_or_si256(
        mm256_and_si256(jumpMask, jump),
        mm256_andnot_si256(jumpMask, candidate)
      )
      s.p = rawLane
      updateGlobalAvx(s, rawLane)

proc updateGlobal(s: var MbOState, rawIndividual: uint8) =
  ## s: mutable predictor state.
  ## rawIndividual: reconstructed/observed byte at current position.
  var
    i: int = 0
    bitMask: uint8 = 0'u8
    half: int = 0
  s.seen = s.seen + 1
  half = (s.seen + 1) div 2
  while i < 8:
    bitMask = uint8(1'u8 shl i)
    if (rawIndividual and bitMask) != 0'u8:
      s.ones[i] = s.ones[i] + 1
    if s.ones[i] >= half:
      s.g = s.g or bitMask
    else:
      s.g = s.g and (not bitMask)
    i = i + 1

proc advanceState(s: var MbOState, rawIndividual: uint8, i: int, n: int,
    cfg: MbOPsoConfig, r: var MbORng) =
  ## s: mutable predictor state.
  ## rawIndividual: reconstructed/observed byte at current position.
  ## i: current index in stream.
  ## n: total stream length.
  ## cfg: MBOPSO update parameters.
  ## r: mutable rng state.
  var
    keepProb: float64 = 0.0
    keepMask: uint8 = 0'u8
    guideMask: uint8 = 0'u8
    oppositeMask: uint8 = 0'u8
    jumpMask: uint8 = 0'u8
    guide: uint8 = 0'u8
    oppositeGuide: uint8 = 0'u8
    blendedGuide: uint8 = 0'u8
    candidate: uint8 = 0'u8
    jump: uint8 = 0'u8
  keepProb = lerpProb(cfg.alphaStart, cfg.alphaStop, i, n)
  keepMask = randomMaskByProb(r, keepProb)
  guideMask = randomMaskByProb(r, cfg.alpha2)
  oppositeMask = randomMaskByProb(r, cfg.opposite)
  jumpMask = randomMaskByProb(r, cfg.beta)

  ## MBOPSO-specific step: blend normal guide and opposition guide.
  guide = ((not guideMask) and s.p) or (guideMask and s.g)
  oppositeGuide = not guide
  blendedGuide = (oppositeMask and oppositeGuide) or ((not oppositeMask) and guide)

  ## Keep or move decision, then optional jump relative to current global estimate.
  candidate = (keepMask and s.x) or ((not keepMask) and blendedGuide)
  jump = candidate xor s.g
  s.x = (jumpMask and jump) or ((not jumpMask) and candidate)
  s.p = rawIndividual
  updateGlobal(s, rawIndividual)

proc xorScalar(a: ByteSeq, b: ByteSeq): ByteSeq =
  ## a: first byte stream.
  ## b: second byte stream.
  var
    n: int = min(a.len, b.len)
    i: int = 0
  result = newSeq[uint8](n)
  while i < n:
    result[i] = a[i] xor b[i]
    i = i + 1

proc buildMbOAdjustments*(bs: ByteSeq,
    cfg: MbOPsoConfig = mbOPsoDefaultConfig): ByteSeq =
  ## bs: original byte payload used to evolve predictor state.
  ## cfg: MBOPSO update parameters.
  var
    r: MbORng = initRng(cfg.seed)
    s: MbOState
    j: int = 0
  result = newSeq[uint8](bs.len)
  while j < bs.len:
    result[j] = s.x
    advanceState(s, bs[j], j, bs.len, cfg, r)
    j = j + 1

when defined(amd64) or defined(i386):
  proc buildMbOAdjustments*(bs: SseByteStream,
      cfg: MbOPsoConfig = mbOPsoDefaultConfig): SseByteStream =
    ## bs: packed SSE byte payload used to evolve predictor state.
    ## cfg: MBOPSO update parameters.
    var
      r: MbORng = initRng(cfg.seed)
      s: MbOStateSse
      i: int = 0
    result.len = bs.len
    result.lanes = newSeq[M128i](bs.lanes.len)
    s.x = mm_setzero_si128()
    s.p = mm_setzero_si128()
    s.g = mm_setzero_si128()
    while i < bs.lanes.len:
      result.lanes[i] = s.x
      advanceStateSse(s, bs.lanes[i], i, bs.len, cfg, r)
      i = i + 1

  when defined(eirEnableAvx2):
    proc buildMbOAdjustments*(bs: AvxByteStream,
        cfg: MbOPsoConfig = mbOPsoDefaultConfig): AvxByteStream =
      ## bs: packed AVX byte payload used to evolve predictor state.
      ## cfg: MBOPSO update parameters.
      var
        r: MbORng = initRng(cfg.seed)
        s: MbOStateAvx
        i: int = 0
      result.len = bs.len
      result.lanes = newSeq[M256i](bs.lanes.len)
      s.x = mm256_setzero_si256()
      s.p = mm256_setzero_si256()
      s.g = mm256_setzero_si256()
      while i < bs.lanes.len:
        result.lanes[i] = s.x
        advanceStateAvx(s, bs.lanes[i], i, bs.len, cfg, r)
        i = i + 1

proc packMbOPayloadPacked*(cfg: MbOPsoConfig, n: int, packedAdjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBOPSO config used during encoding.
  ## n: original payload length in bytes.
  ## packedAdjustedIndividual: pre-compressed adjusted stream.
  result = @[]
  appendSignature(result, mbOPsoSignature)
  appendU64Le(result, uint64(n))
  appendU64Le(result, cfg.seed)
  result.add(packedAdjustedIndividual)

proc packMbOPayload*(cfg: MbOPsoConfig, n: int, adjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBOPSO config used during encoding.
  ## n: original payload length in bytes.
  ## adjustedIndividual: adjustedIndividual stream before RLE packing.
  var
    packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
  result = packMbOPayloadPacked(cfg, n, packedAdjustedIndividual)

proc encodeMbOPso*(bs: ByteSeq,
    cfg: MbOPsoConfig = mbOPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOPSO update parameters.
  var
    adjustments: ByteSeq = buildMbOAdjustments(bs, cfg)
    adjustedIndividual: ByteSeq = xorScalar(bs, adjustments)
  result = packMbOPayload(cfg, bs.len, adjustedIndividual)

when defined(amd64) or defined(i386):
  proc encodeMbOPso*(bs: SseByteStream,
      cfg: MbOPsoConfig = mbOPsoDefaultConfig): ByteSeq =
    ## bs: packed SSE byte stream to encode.
    ## cfg: MBOPSO update parameters.
    var
      adjustments: SseByteStream = buildMbOAdjustments(bs, cfg)
      adjustedIndividual: SseByteStream = xorByteStreams(bs, adjustments)
      packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
    result = packMbOPayloadPacked(cfg, bs.len, packedAdjustedIndividual)

  when defined(eirEnableAvx2):
    proc encodeMbOPso*(bs: AvxByteStream,
        cfg: MbOPsoConfig = mbOPsoDefaultConfig): ByteSeq =
      ## bs: packed AVX byte stream to encode.
      ## cfg: MBOPSO update parameters.
      var
        adjustments: AvxByteStream = buildMbOAdjustments(bs, cfg)
        adjustedIndividual: AvxByteStream = xorByteStreams(bs, adjustments)
        packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
      result = packMbOPayloadPacked(cfg, bs.len, packedAdjustedIndividual)

proc decodeMbOPso*(bs: ByteSeq,
    cfg: MbOPsoConfig = mbOPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOPSO payload.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    outBs: ByteSeq = @[]
    targetLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbOPsoConfig = cfg
    r: MbORng
    s: MbOState
    i: int = 0
    adjustment: uint8 = 0'u8
    rawIndividual: uint8 = 0'u8
  if bs.len < mbOPsoHeaderLen:
    return (false, outBs, "mbopso payload too short")
  if not hasSignature(bs, mbOPsoSignature):
    return (false, outBs, "mbopso invalid signature")
  targetLen = int(readU64Le(bs, 4))
  localCfg.seed = readU64Le(bs, 12)
  packed = bs[mbOPsoHeaderLen .. ^1]
  decoded = decodeRle(packed)
  if not decoded.ok:
    return (false, outBs, "mbopso adjustedIndividual decode failed: " & decoded.err)
  if decoded.payload.len != targetLen:
    return (false, outBs, "mbopso adjustedIndividual length mismatch")
  r = initRng(localCfg.seed)
  outBs = newSeq[uint8](targetLen)
  while i < targetLen:
    adjustment = s.x
    rawIndividual = decoded.payload[i] xor adjustment
    outBs[i] = rawIndividual
    advanceState(s, rawIndividual, i, targetLen, localCfg, r)
    i = i + 1
  result = (true, outBs, "")

when defined(amd64) or defined(i386):
  proc decodeMbOPsoSse*(bs: ByteSeq,
      cfg: MbOPsoConfig = mbOPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
    ## bs: encoded MBOPSO payload decoded using SSE packed state updates.
    ## cfg: decode config template (seed overwritten from payload header).
    var
      outBs: ByteSeq = @[]
      targetLen: int = 0
      packed: ByteSeq = @[]
      decoded: tuple[ok: bool, payload: ByteSeq, err: string]
      localCfg: MbOPsoConfig = cfg
      adjustedStream: SseByteStream
      outStream: SseByteStream
      r: MbORng
      s: MbOStateSse
      i: int = 0
    if bs.len < mbOPsoHeaderLen:
      return (false, outBs, "mbopso payload too short")
    if not hasSignature(bs, mbOPsoSignature):
      return (false, outBs, "mbopso invalid signature")
    targetLen = int(readU64Le(bs, 4))
    localCfg.seed = readU64Le(bs, 12)
    packed = bs[mbOPsoHeaderLen .. ^1]
    decoded = decodeRle(packed)
    if not decoded.ok:
      return (false, outBs, "mbopso adjustedIndividual decode failed: " & decoded.err)
    if decoded.payload.len != targetLen:
      return (false, outBs, "mbopso adjustedIndividual length mismatch")
    adjustedStream = toSseByteStream(decoded.payload)
    outStream.len = targetLen
    outStream.lanes = newSeq[M128i](adjustedStream.lanes.len)
    r = initRng(localCfg.seed)
    s.x = mm_setzero_si128()
    s.p = mm_setzero_si128()
    s.g = mm_setzero_si128()
    while i < adjustedStream.lanes.len:
      outStream.lanes[i] = mm_xor_si128(adjustedStream.lanes[i], s.x)
      advanceStateSse(s, outStream.lanes[i], i, targetLen, localCfg, r)
      i = i + 1
    outBs = toByteSeq(outStream)
    result = (true, outBs, "")

  when defined(eirEnableAvx2):
    proc decodeMbOPsoAvx*(bs: ByteSeq,
        cfg: MbOPsoConfig = mbOPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
      ## bs: encoded MBOPSO payload decoded using AVX packed state updates.
      ## cfg: decode config template (seed overwritten from payload header).
      var
        outBs: ByteSeq = @[]
        targetLen: int = 0
        packed: ByteSeq = @[]
        decoded: tuple[ok: bool, payload: ByteSeq, err: string]
        localCfg: MbOPsoConfig = cfg
        adjustedStream: AvxByteStream
        outStream: AvxByteStream
        r: MbORng
        s: MbOStateAvx
        i: int = 0
      if bs.len < mbOPsoHeaderLen:
        return (false, outBs, "mbopso payload too short")
      if not hasSignature(bs, mbOPsoSignature):
        return (false, outBs, "mbopso invalid signature")
      targetLen = int(readU64Le(bs, 4))
      localCfg.seed = readU64Le(bs, 12)
      packed = bs[mbOPsoHeaderLen .. ^1]
      decoded = decodeRle(packed)
      if not decoded.ok:
        return (false, outBs, "mbopso adjustedIndividual decode failed: " & decoded.err)
      if decoded.payload.len != targetLen:
        return (false, outBs, "mbopso adjustedIndividual length mismatch")
      adjustedStream = toAvxByteStream(decoded.payload)
      outStream.len = targetLen
      outStream.lanes = newSeq[M256i](adjustedStream.lanes.len)
      r = initRng(localCfg.seed)
      s.x = mm256_setzero_si256()
      s.p = mm256_setzero_si256()
      s.g = mm256_setzero_si256()
      while i < adjustedStream.lanes.len:
        outStream.lanes[i] = mm256_xor_si256(adjustedStream.lanes[i], s.x)
        advanceStateAvx(s, outStream.lanes[i], i, targetLen, localCfg, r)
        i = i + 1
      outBs = toByteSeq(outStream)
      result = (true, outBs, "")


