## -------------------------------------------------------------------------
## Sliding-window RLC <- RFC 8681-style byte-symbol erasure correction
## -------------------------------------------------------------------------

import ../level0/types
when defined(amd64) or defined(i386):
  import simd_nexus/sequences/byte_streams

type
  RlcPacketKind* = enum
    rlcSource,
    rlcRepair

  RlcBackend* = enum
    rlcScalar,
    rlcSse2,
    rlcAvx2

  RlcConfig* = object
    symbolSize*: int
    windowSize*: int
    repairEvery*: int
    seed*: uint32
    backend*: RlcBackend

  RlcPacket* = object
    kind*: RlcPacketKind
    sequence*: uint32
    windowStart*: uint32
    sourceCount*: int
    symbolSize*: int
    originalLength*: int
    lengths*: seq[int]
    coefficients*: ByteSeq
    payload*: ByteSeq

  RlcEncodeReport* = object
    ok*: bool
    packets*: seq[RlcPacket]
    err*: string

  RlcDecodeReport* = object
    ok*: bool
    recoveredSequences*: seq[uint32]
    recoveredPayloads*: seq[ByteSeq]
    err*: string

  RlcEncoder* = object
    cfg: RlcConfig
    nextSequence: uint32
    nextRepairSequence: uint32
    randomState: uint32
    window: seq[RlcPacket]

  RlcDecoder* = object
    cfg: RlcConfig
    newestSequence: uint32
    hasSequence: bool
    sources: seq[RlcPacket]
    repairs: seq[RlcPacket]

  RlcRow = object
    coeff: ByteSeq
    value: ByteSeq

const
  rlcMagic: array[4, uint8] = [69'u8, 82'u8, 76'u8, 49'u8] ## "ERL1"
  rlcHeaderSize = 21

proc gfMul*(a, b: uint8): uint8 =
  ## Multiply in GF(256) using the x^8+x^4+x^3+x^2+1 polynomial.
  var x = a
  var y = b
  var value: uint8 = 0
  var i = 0
  while i < 8:
    if (y and 1'u8) != 0:
      value = value xor x
    let carry = x and 0x80'u8
    x = x shl 1
    if carry != 0:
      x = x xor 0x1d'u8
    y = y shr 1
    i += 1
  result = value

proc gfPow(a: uint8, exponent: int): uint8 =
  var base = a
  var power = exponent
  var value = 1'u8
  while power > 0:
    if (power and 1) != 0:
      value = gfMul(value, base)
    base = gfMul(base, base)
    power = power shr 1
  result = value

proc gfInv(a: uint8): uint8 =
  if a == 0: return 0
  result = gfPow(a, 254)

proc xorInto*[T](dst: var seq[T], src: openArray[T]) =
  ## Generic same-width XOR helper; useful for byte and word SIMD frontends.
  if dst.len < src.len:
    dst.setLen(src.len)
  var i = 0
  while i < src.len:
    dst[i] = dst[i] xor src[i]
    i += 1

proc xorScaledScalar(dst: var ByteSeq, src: openArray[uint8], coefficient: uint8) =
  var i = 0
  while i < src.len:
    dst[i] = dst[i] xor gfMul(src[i], coefficient)
    i += 1

when defined(amd64) or defined(i386):
  proc xorScaledSse2(dst: var ByteSeq, src: openArray[uint8], coefficient: uint8) =
    var
      scaled: ByteSeq = newSeq[uint8](src.len)
      i: int = 0
    while i < src.len:
      scaled[i] = gfMul(src[i], coefficient)
      i += 1
    i = 0
    while i + sseByteLaneWidth <= src.len:
      xorBytes16InPlace(dst, i, scaled, i)
      i += sseByteLaneWidth
    while i < src.len:
      dst[i] = dst[i] xor scaled[i]
      i += 1

  when defined(eirEnableAvx2):
    proc xorScaledAvx2(dst: var ByteSeq, src: openArray[uint8], coefficient: uint8) =
      var
        scaled: ByteSeq = newSeq[uint8](src.len)
        i: int = 0
      while i < src.len:
        scaled[i] = gfMul(src[i], coefficient)
        i += 1
      i = 0
      while i + avxByteLaneWidth <= src.len:
        xorBytes32InPlace(dst, i, scaled, i)
        i += avxByteLaneWidth
      while i < src.len:
        dst[i] = dst[i] xor scaled[i]
        i += 1

proc xorScaledBackend(dst: var ByteSeq, src: openArray[uint8], coefficient: uint8,
    backend: RlcBackend) =
  when defined(amd64) or defined(i386):
    case backend
    of rlcScalar:
      xorScaledScalar(dst, src, coefficient)
    of rlcSse2:
      xorScaledSse2(dst, src, coefficient)
    of rlcAvx2:
      when defined(eirEnableAvx2):
        xorScaledAvx2(dst, src, coefficient)
      else:
        xorScaledSse2(dst, src, coefficient)
  else:
    discard backend
    xorScaledScalar(dst, src, coefficient)

proc defaultRlcConfig*(): RlcConfig =
  RlcConfig(symbolSize: 1200, windowSize: 16, repairEvery: 4, seed: 0x9e3779b9'u32,
    backend: rlcSse2)

proc validate(cfg: RlcConfig): tuple[ok: bool, err: string] =
  if cfg.symbolSize <= 0 or cfg.symbolSize > 65535:
    return (false, "rlc symbol size must be in 1..65535")
  if cfg.windowSize <= 0 or cfg.windowSize > 255:
    return (false, "rlc window size must be in 1..255")
  if cfg.repairEvery <= 0:
    return (false, "rlc repairEvery must be > 0")
  result = (true, "")

proc newRlcEncoder*(cfg: RlcConfig = defaultRlcConfig()): tuple[ok: bool, encoder: RlcEncoder, err: string] =
  let checked = validate(cfg)
  result.encoder.cfg = cfg
  result.encoder.randomState = if cfg.seed == 0: 1'u32 else: cfg.seed
  if not checked.ok:
    result.err = checked.err
    return
  result.ok = true

proc newRlcDecoder*(cfg: RlcConfig = defaultRlcConfig()): tuple[ok: bool, decoder: RlcDecoder, err: string] =
  let checked = validate(cfg)
  result.decoder.cfg = cfg
  if not checked.ok:
    result.err = checked.err
    return
  result.ok = true

proc nextRandomByte(encoder: var RlcEncoder): uint8 =
  encoder.randomState = encoder.randomState xor (encoder.randomState shl 13)
  encoder.randomState = encoder.randomState xor (encoder.randomState shr 17)
  encoder.randomState = encoder.randomState xor (encoder.randomState shl 5)
  result = uint8(encoder.randomState shr 24)

proc paddedPayload(packet: RlcPacket): ByteSeq =
  result = newSeq[uint8](packet.symbolSize)
  if packet.payload.len > packet.symbolSize:
    return @[]
  for i, value in packet.payload:
    result[i] = value

proc makeRepair(encoder: var RlcEncoder): RlcPacket =
  result.kind = rlcRepair
  result.sequence = encoder.nextRepairSequence
  encoder.nextRepairSequence += 1
  result.windowStart = encoder.window[0].sequence
  result.sourceCount = encoder.window.len
  result.symbolSize = encoder.cfg.symbolSize
  result.coefficients = newSeq[uint8](result.sourceCount)
  result.lengths = newSeq[int](result.sourceCount)
  result.payload = newSeq[uint8](result.symbolSize)
  for i, source in encoder.window:
    var coefficient = nextRandomByte(encoder)
    if coefficient == 0: coefficient = 1
    result.coefficients[i] = coefficient
    result.lengths[i] = source.originalLength
    let padded = paddedPayload(source)
    xorScaledBackend(result.payload, padded, coefficient, encoder.cfg.backend)

proc pushRlcSource*(encoder: var RlcEncoder, payload: ByteSeq): RlcEncodeReport =
  ## Emit a source packet and periodic repair packet for the current window.
  result.packets = @[]
  if payload.len > encoder.cfg.symbolSize:
    result.err = "rlc source payload exceeds symbol size"
    return
  var source = RlcPacket(kind: rlcSource, sequence: encoder.nextSequence,
    windowStart: encoder.nextSequence, sourceCount: 0, symbolSize: encoder.cfg.symbolSize,
    originalLength: payload.len, lengths: @[], coefficients: @[], payload: payload)
  result.packets.add(source)
  encoder.window.add(source)
  if encoder.window.len > encoder.cfg.windowSize:
    encoder.window.delete(0)
  if ((int(encoder.nextSequence) + 1) mod encoder.cfg.repairEvery) == 0:
    if encoder.window.len > 1:
      result.packets.add(makeRepair(encoder))
  encoder.nextSequence += 1
  result.ok = true

proc emitRlcRepair*(encoder: var RlcEncoder): tuple[ok: bool, packet: RlcPacket, err: string] =
  ## Emit another independent equation for the current window on demand.
  if encoder.window.len < 2:
    result.err = "rlc repair needs at least two source packets"
    return
  result.packet = makeRepair(encoder)
  result.ok = true

proc appendU16(bs: var ByteSeq, value: int) =
  bs.add(uint8(value and 0xff))
  bs.add(uint8((value shr 8) and 0xff))

proc appendU32(bs: var ByteSeq, value: uint32) =
  for i in 0 ..< 4: bs.add(uint8((value shr (i * 8)) and 0xff'u32))

proc readU16(bs: ByteSeq, offset: int): int =
  result = int(bs[offset]) or (int(bs[offset + 1]) shl 8)

proc readU32(bs: ByteSeq, offset: int): uint32 =
  for i in 0 ..< 4: result = result or (uint32(bs[offset + i]) shl (i * 8))

proc encodeRlcPacket*(packet: RlcPacket): ByteSeq =
  if packet.symbolSize <= 0 or packet.symbolSize > 65535 or
      packet.originalLength < 0 or packet.originalLength > packet.symbolSize:
    return @[]
  if packet.kind notin {rlcSource, rlcRepair}:
    return @[]
  if packet.kind == rlcSource:
    if packet.sourceCount != 0 or packet.originalLength != packet.payload.len: return @[]
  else:
    if packet.sourceCount <= 0 or packet.coefficients.len != packet.sourceCount or
        packet.sourceCount > 255 or packet.lengths.len != packet.sourceCount or
        packet.payload.len != packet.symbolSize:
      return @[]
    for length in packet.lengths:
      if length < 0 or length > packet.symbolSize: return @[]
  result = @[]
  for value in rlcMagic: result.add(value)
  result.add(uint8(packet.kind))
  appendU32(result, packet.sequence)
  appendU32(result, packet.windowStart)
  appendU16(result, packet.sourceCount)
  appendU16(result, packet.symbolSize)
  appendU32(result, uint32(packet.originalLength))
  if packet.kind == rlcRepair:
    result.add(packet.coefficients)
    for length in packet.lengths: appendU32(result, uint32(length))
  result.add(packet.payload)

proc decodeRlcPacket*(bs: ByteSeq): tuple[ok: bool, packet: RlcPacket, err: string] =
  if bs.len < rlcHeaderSize:
    return (false, RlcPacket(), "rlc packet too short")
  for i in 0 ..< rlcMagic.len:
    if bs[i] != rlcMagic[i]: return (false, RlcPacket(), "rlc invalid magic")
  if bs[4] > uint8(high(RlcPacketKind)):
    return (false, RlcPacket(), "rlc invalid packet kind")
  result.packet.kind = RlcPacketKind(bs[4])
  result.packet.sequence = readU32(bs, 5)
  result.packet.windowStart = readU32(bs, 9)
  result.packet.sourceCount = readU16(bs, 13)
  result.packet.symbolSize = readU16(bs, 15)
  let encodedOriginalLength = readU32(bs, 17)
  if encodedOriginalLength > uint32(result.packet.symbolSize):
    return (false, RlcPacket(), "rlc original length exceeds symbol size")
  result.packet.originalLength = int(encodedOriginalLength)
  var offset = rlcHeaderSize
  if result.packet.symbolSize <= 0 or result.packet.symbolSize > 65535:
    return (false, RlcPacket(), "rlc invalid symbol size")
  if result.packet.kind == rlcSource:
    if result.packet.sourceCount != 0 or result.packet.originalLength > result.packet.symbolSize:
      return (false, RlcPacket(), "rlc invalid source metadata")
    if result.packet.originalLength < 0 or bs.len - offset != result.packet.originalLength:
      return (false, RlcPacket(), "rlc source length mismatch")
  else:
    if result.packet.sourceCount <= 0 or result.packet.sourceCount > 255:
      return (false, RlcPacket(), "rlc invalid repair window")
    let metadataLen = result.packet.sourceCount * 5
    if bs.len < offset + metadataLen + result.packet.symbolSize:
      return (false, RlcPacket(), "rlc truncated repair packet")
    result.packet.coefficients = bs[offset ..< offset + result.packet.sourceCount]
    offset += result.packet.sourceCount
    result.packet.lengths = newSeq[int](result.packet.sourceCount)
    for i in 0 ..< result.packet.sourceCount:
      result.packet.lengths[i] = int(readU32(bs, offset))
      if result.packet.lengths[i] > result.packet.symbolSize:
        return (false, RlcPacket(), "rlc invalid source length")
      offset += 4
    if bs.len - offset != result.packet.symbolSize:
      return (false, RlcPacket(), "rlc repair length mismatch")
  if offset < bs.len:
    result.packet.payload = bs[offset .. ^1]
  else:
    result.packet.payload = @[]
  result.ok = true

proc validateRlcPacket(packet: RlcPacket, cfg: RlcConfig): tuple[ok: bool, err: string] =
  if packet.kind notin {rlcSource, rlcRepair}:
    return (false, "rlc invalid packet kind")
  if packet.symbolSize != cfg.symbolSize:
    return (false, "rlc packet symbol size mismatch")
  if packet.kind == rlcSource:
    if packet.sourceCount != 0 or packet.originalLength < 0 or
        packet.originalLength > packet.symbolSize or packet.payload.len != packet.originalLength:
      return (false, "rlc invalid source packet")
  else:
    if packet.sourceCount <= 0 or packet.sourceCount > cfg.windowSize or
        packet.coefficients.len != packet.sourceCount or packet.lengths.len != packet.sourceCount or
        packet.payload.len != packet.symbolSize:
      return (false, "rlc invalid repair packet")
    for length in packet.lengths:
      if length < 0 or length > packet.symbolSize:
        return (false, "rlc invalid repair source length")
  result = (true, "")

proc samePacket(a, b: RlcPacket): bool = a.kind == b.kind and a.sequence == b.sequence

proc pruneDecoder(decoder: var RlcDecoder) =
  ## Keep only equations that can participate in the configured live window.
  if not decoder.hasSequence or decoder.newestSequence < uint32(decoder.cfg.windowSize):
    return
  let minimum = decoder.newestSequence - uint32(decoder.cfg.windowSize) + 1'u32
  var keptSources: seq[RlcPacket] = @[]
  var keptRepairs: seq[RlcPacket] = @[]
  for source in decoder.sources:
    if source.sequence >= minimum: keptSources.add(source)
  for repair in decoder.repairs:
    if repair.windowStart + uint32(repair.sourceCount) > minimum: keptRepairs.add(repair)
  decoder.sources = move(keptSources)
  decoder.repairs = move(keptRepairs)

proc tryRecover(decoder: var RlcDecoder, repair: RlcPacket,
    report: var RlcDecodeReport) =
  let n = repair.sourceCount
  var rows: seq[RlcRow] = @[]
  for source in decoder.sources:
    if source.sequence >= repair.windowStart and source.sequence < repair.windowStart + uint32(n):
      var row = RlcRow(coeff: newSeq[uint8](n), value: paddedPayload(source))
      row.coeff[int(source.sequence - repair.windowStart)] = 1
      rows.add(row)
  for candidate in decoder.repairs:
    if candidate.windowStart == repair.windowStart and candidate.sourceCount == n and
        candidate.symbolSize == repair.symbolSize:
      rows.add(RlcRow(coeff: candidate.coefficients, value: candidate.payload))
  if rows.len < n: return

  var rank = 0
  for col in 0 ..< n:
    var pivot = -1
    for row in rank ..< rows.len:
      if rows[row].coeff[col] != 0: pivot = row; break
    if pivot < 0: continue
    swap(rows[rank], rows[pivot])
    let inverse = gfInv(rows[rank].coeff[col])
    for j in 0 ..< n: rows[rank].coeff[j] = gfMul(rows[rank].coeff[j], inverse)
    for j in 0 ..< repair.symbolSize: rows[rank].value[j] = gfMul(rows[rank].value[j], inverse)
    for row in 0 ..< rows.len:
      if row != rank and rows[row].coeff[col] != 0:
        let factor = rows[row].coeff[col]
        for j in 0 ..< n: rows[row].coeff[j] = rows[row].coeff[j] xor gfMul(rows[rank].coeff[j], factor)
        for j in 0 ..< repair.symbolSize: rows[row].value[j] = rows[row].value[j] xor gfMul(rows[rank].value[j], factor)
    rank += 1
  if rank < n: return
  for index in 0 ..< n:
    var found = false
    for row in rows:
      if row.coeff[index] == 1:
        var nonZero = false
        for col in 0 ..< n:
          if col != index and row.coeff[col] != 0: nonZero = true
        if not nonZero:
          let sequence = repair.windowStart + uint32(index)
          var alreadyKnown = false
          for source in decoder.sources:
            if source.sequence == sequence: alreadyKnown = true
          if not alreadyKnown:
            var recovered = RlcPacket(kind: rlcSource, sequence: sequence,
              windowStart: sequence, symbolSize: repair.symbolSize,
              originalLength: repair.lengths[index], payload: row.value[0 ..< repair.lengths[index]])
            decoder.sources.add(recovered)
            report.recoveredSequences.add(sequence)
            report.recoveredPayloads.add(row.value[0 ..< recovered.originalLength])
          found = true
          break
    if not found: return

proc addRlcPacket*(decoder: var RlcDecoder, packet: RlcPacket): RlcDecodeReport =
  result.ok = true
  result.recoveredSequences = @[]
  result.recoveredPayloads = @[]
  let checked = validateRlcPacket(packet, decoder.cfg)
  if not checked.ok:
    result.ok = false
    result.err = checked.err
    return
  let packetNewest = if packet.kind == rlcSource: packet.sequence else:
    packet.windowStart + uint32(packet.sourceCount - 1)
  if not decoder.hasSequence or packetNewest > decoder.newestSequence:
    decoder.newestSequence = packetNewest
    decoder.hasSequence = true
  if packet.kind == rlcSource:
    for source in decoder.sources:
      if source.sequence == packet.sequence: return
    decoder.sources.add(packet)
    for repair in decoder.repairs:
      tryRecover(decoder, repair, result)
  else:
    for repair in decoder.repairs:
      if samePacket(repair, packet): return
    decoder.repairs.add(packet)
    tryRecover(decoder, packet, result)
  pruneDecoder(decoder)

proc clearRlc*(encoder: var RlcEncoder) =
  ## Reset sequence and window state while retaining the configured codec.
  encoder.nextSequence = 0
  encoder.nextRepairSequence = 0
  encoder.randomState = if encoder.cfg.seed == 0: 1'u32 else: encoder.cfg.seed
  encoder.window.setLen(0)
