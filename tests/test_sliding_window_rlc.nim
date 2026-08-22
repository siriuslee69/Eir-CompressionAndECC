## -----------------------------------------------------------
## Sliding-window RLC Tests <- loss recovery and wire framing
## -----------------------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "Sliding-window RLC":
  test "GF(256) multiplication has an identity":
    for value in 0'u8 .. 255'u8:
      check gfMul(value, 1) == value
      check gfMul(value, 0) == 0

  test "repair packets recover two missing source packets":
    var
      cfg = RlcConfig(symbolSize: 32, windowSize: 8, repairEvery: 100, seed: 7)
      encoderResult = newRlcEncoder(cfg)
      decoderResult = newRlcDecoder(cfg)
      sources: seq[RlcPacket] = @[]
      report: RlcDecodeReport
      i = 0
    check encoderResult.ok
    check decoderResult.ok
    while i < 8:
      let pushed = encoderResult.encoder.pushRlcSource(@[uint8(i), uint8(i xor 0x55)])
      check pushed.ok
      sources.add(pushed.packets[0])
      i += 1
    for packet in sources:
      if packet.kind == rlcSource and packet.sequence in [2'u32, 5'u32]: continue
      report = decoderResult.decoder.addRlcPacket(packet)
      check report.ok
    let repairA = encoderResult.encoder.emitRlcRepair()
    let repairB = encoderResult.encoder.emitRlcRepair()
    check repairA.ok and repairB.ok
    report = decoderResult.decoder.addRlcPacket(repairA.packet)
    check report.ok
    check report.recoveredSequences.len == 0
    report = decoderResult.decoder.addRlcPacket(repairB.packet)
    check report.ok
    check report.recoveredSequences == @[2'u32, 5'u32]
    check report.recoveredPayloads == @[@[2'u8, 0x57'u8], @[5'u8, 0x50'u8]]

  test "SIMD repair accumulation matches scalar":
    var
      scalarCfg = RlcConfig(symbolSize: 96, windowSize: 4, repairEvery: 100, seed: 17,
        backend: rlcScalar)
      simdCfg = scalarCfg
      scalarEncoder = newRlcEncoder(scalarCfg).encoder
      simdEncoder: RlcEncoder
      payload: ByteSeq = newSeq[uint8](96)
      i = 0
    simdCfg.backend = rlcSse2
    simdEncoder = newRlcEncoder(simdCfg).encoder
    while i < 96:
      payload[i] = uint8((i * 29 + 7) and 0xff)
      i += 1
    i = 0
    while i < 4:
      discard scalarEncoder.pushRlcSource(payload)
      discard simdEncoder.pushRlcSource(payload)
      i += 1
    let scalarRepair = scalarEncoder.emitRlcRepair()
    let simdRepair = simdEncoder.emitRlcRepair()
    check scalarRepair.ok and simdRepair.ok
    check scalarRepair.packet.coefficients == simdRepair.packet.coefficients
    check scalarRepair.packet.payload == simdRepair.packet.payload

  when defined(eirEnableAvx2):
    test "AVX2 repair accumulation matches scalar":
      var
        scalarCfg = RlcConfig(symbolSize: 96, windowSize: 4, repairEvery: 100, seed: 19,
          backend: rlcScalar)
        avxCfg = scalarCfg
        scalarEncoder = newRlcEncoder(scalarCfg).encoder
        avxEncoder: RlcEncoder
        payload: ByteSeq = newSeq[uint8](96)
        i = 0
      avxCfg.backend = rlcAvx2
      avxEncoder = newRlcEncoder(avxCfg).encoder
      while i < payload.len:
        payload[i] = uint8((i * 31 + 3) and 0xff)
        i += 1
      i = 0
      while i < 4:
        discard scalarEncoder.pushRlcSource(payload)
        discard avxEncoder.pushRlcSource(payload)
        i += 1
      let scalarRepair = scalarEncoder.emitRlcRepair()
      let avxRepair = avxEncoder.emitRlcRepair()
      check scalarRepair.ok and avxRepair.ok
      check scalarRepair.packet.payload == avxRepair.packet.payload

  test "packet framing roundtrips source and repair packets":
    var
      cfg = RlcConfig(symbolSize: 16, windowSize: 4, repairEvery: 1, seed: 99)
      encoderResult = newRlcEncoder(cfg)
      pushed: RlcEncodeReport
    check encoderResult.ok
    pushed = encoderResult.encoder.pushRlcSource(@[1'u8, 2'u8, 3'u8])
    check pushed.ok
    pushed = encoderResult.encoder.pushRlcSource(@[4'u8, 5'u8])
    check pushed.ok
    for packet in pushed.packets:
      let decoded = decodeRlcPacket(encodeRlcPacket(packet))
      check decoded.ok
      check decoded.packet.kind == packet.kind
      check decoded.packet.sequence == packet.sequence
      check decoded.packet.payload == packet.payload

  test "a delayed source triggers recovery from an earlier repair":
    var
      cfg = RlcConfig(symbolSize: 8, windowSize: 3, repairEvery: 100, seed: 11)
      encoder = newRlcEncoder(cfg).encoder
      decoder = newRlcDecoder(cfg).decoder
      sources: seq[RlcPacket] = @[]
    for value in 0'u8 .. 2'u8:
      sources.add(encoder.pushRlcSource(@[value]).packets[0])
    let repair = encoder.emitRlcRepair().packet
    check decoder.addRlcPacket(sources[0]).ok
    check decoder.addRlcPacket(repair).recoveredSequences.len == 0
    let recovered = decoder.addRlcPacket(sources[2])
    check recovered.ok
    check recovered.recoveredSequences == @[1'u32]
    check recovered.recoveredPayloads == @[@[1'u8]]

  test "malformed packet metadata is rejected":
    var
      cfg = RlcConfig(symbolSize: 8, windowSize: 3, repairEvery: 2, seed: 1)
      decoder = newRlcDecoder(cfg).decoder
      packet = RlcPacket(kind: rlcSource, symbolSize: 8, originalLength: 9,
        payload: @[1'u8])
    check encodeRlcPacket(packet).len == 0
    let report = decoder.addRlcPacket(packet)
    check not report.ok
