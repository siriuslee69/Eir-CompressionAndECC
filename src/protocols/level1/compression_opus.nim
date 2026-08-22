## ------------------------------------------------------------------
## Opus Audio <- optional libopus binding for interactive media frames
## ------------------------------------------------------------------

import ../level0/types

type
  ## OpusConfig: only the transport-relevant encoder settings are exposed.
  OpusConfig* = object
    sampleRate*: int
    channels*: int
    frameMs*: float32
    bitrate*: int
    application*: int
    maxPacketBytes*: int

  OpusEncoder* = ref object
    handle: pointer
    cfg*: OpusConfig

  OpusDecoder* = ref object
    handle: pointer
    cfg*: OpusConfig

const
  opusApplicationVoip* = 2048
  opusApplicationAudio* = 2049
  opusApplicationLowDelay* = 2051

when defined(eirEnableOpus):
  when defined(windows):
    const opusLibrary = "opus.dll"
  elif defined(macosx):
    const opusLibrary = "libopus.dylib"
  else:
    const opusLibrary = "libopus.so(|.0)"

  {.push importc, dynlib: opusLibrary.}
  proc opus_encoder_create(fs: cint, channels: cint, application: cint,
      error: ptr cint): pointer {.importc.}
  proc opus_encoder_destroy(st: pointer) {.importc.}
  proc opus_encoder_ctl(st: pointer, request: cint): cint {.importc, varargs.}
  proc opus_encode(st: pointer, pcm: ptr int16, frameSize: cint,
      data: ptr uint8, maxDataBytes: cint): cint {.importc.}
  proc opus_decoder_create(fs: cint, channels: cint, error: ptr cint): pointer {.importc.}
  proc opus_decoder_destroy(st: pointer) {.importc.}
  proc opus_decode(st: pointer, data: ptr uint8, len: cint, pcm: ptr int16,
      frameSize: cint, decodeFec: cint): cint {.importc.}
  {.pop.}

  const opusSetBitrate = 4002

proc opusFrameSamples*(cfg: OpusConfig): int =
  ## Number of interleaved PCM samples in one configured frame.
  result = int(float32(cfg.sampleRate) * cfg.frameMs / 1000'f32) * cfg.channels

when defined(eirEnableOpus):
  proc opusFrameSamplesPerChannel(cfg: OpusConfig): int =
    result = opusFrameSamples(cfg) div cfg.channels

proc validateOpusConfig(cfg: OpusConfig): tuple[ok: bool, err: string] =
  if cfg.sampleRate notin [8000, 12000, 16000, 24000, 48000]:
    return (false, "opus sample rate must be 8000, 12000, 16000, 24000, or 48000")
  if cfg.channels notin [1, 2]:
    return (false, "opus supports one or two channels")
  if cfg.frameMs notin [2.5'f32, 5'f32, 10'f32, 20'f32, 40'f32, 60'f32]:
    return (false, "opus frame duration must be 2.5, 5, 10, 20, 40, or 60 ms")
  if cfg.bitrate < 0:
    return (false, "opus bitrate must be non-negative")
  if cfg.application notin [opusApplicationVoip, opusApplicationAudio, opusApplicationLowDelay]:
    return (false, "opus application is invalid")
  if cfg.maxPacketBytes <= 0:
    return (false, "opus max packet size must be > 0")
  result = (true, "")

proc defaultOpusConfig*(): OpusConfig =
  OpusConfig(sampleRate: 48000, channels: 1, frameMs: 20'f32, bitrate: 24000,
    application: opusApplicationVoip, maxPacketBytes: 1275)

proc opusEnabled*(): bool =
  when defined(eirEnableOpus):
    result = true
  else:
    result = false

proc initOpusEncoder*(cfg: OpusConfig = defaultOpusConfig()): tuple[ok: bool, encoder: OpusEncoder, err: string] =
  var checked = validateOpusConfig(cfg)
  if not checked.ok:
    result.err = checked.err
    return
  result.encoder = OpusEncoder(cfg: cfg)
  when defined(eirEnableOpus):
    var errorCode: cint = 0
    result.encoder.handle = opus_encoder_create(cint(cfg.sampleRate), cint(cfg.channels),
      cint(cfg.application), addr errorCode)
    if result.encoder.handle == nil or errorCode != 0:
      result.err = "opus encoder creation failed: " & $errorCode
      return
    if cfg.bitrate > 0 and opus_encoder_ctl(result.encoder.handle, opusSetBitrate, cint(cfg.bitrate)) != 0:
      opus_encoder_destroy(result.encoder.handle)
      result.encoder.handle = nil
      result.err = "opus bitrate configuration failed"
      return
    result.ok = true
  else:
    result.err = "opus support disabled at compile-time; build with -d:eirEnableOpus"

proc initOpusDecoder*(cfg: OpusConfig = defaultOpusConfig()): tuple[ok: bool, decoder: OpusDecoder, err: string] =
  var checked = validateOpusConfig(cfg)
  if not checked.ok:
    result.err = checked.err
    return
  result.decoder = OpusDecoder(cfg: cfg)
  when defined(eirEnableOpus):
    var errorCode: cint = 0
    result.decoder.handle = opus_decoder_create(cint(cfg.sampleRate), cint(cfg.channels), addr errorCode)
    if result.decoder.handle == nil or errorCode != 0:
      result.err = "opus decoder creation failed: " & $errorCode
      return
    result.ok = true
  else:
    result.err = "opus support disabled at compile-time; build with -d:eirEnableOpus"

proc destroy*(encoder: OpusEncoder) =
  when defined(eirEnableOpus):
    if not encoder.isNil and encoder.handle != nil:
      opus_encoder_destroy(encoder.handle)
      encoder.handle = nil

proc destroy*(decoder: OpusDecoder) =
  when defined(eirEnableOpus):
    if not decoder.isNil and decoder.handle != nil:
      opus_decoder_destroy(decoder.handle)
      decoder.handle = nil

proc encodeOpus*(encoder: OpusEncoder, pcm: openArray[int16]): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## Encode exactly one interleaved PCM frame. The caller owns encoder lifetime.
  if encoder.isNil or encoder.handle == nil:
    return (false, @[], "opus encoder is not initialized")
  if pcm.len != opusFrameSamples(encoder.cfg):
    return (false, @[], "opus PCM frame length mismatch")
  when defined(eirEnableOpus):
    var encoded: ByteSeq = newSeq[uint8](encoder.cfg.maxPacketBytes)
    var n: cint
    n = opus_encode(encoder.handle, unsafeAddr pcm[0],
      cint(opusFrameSamplesPerChannel(encoder.cfg)),
      addr encoded[0], cint(encoded.len))
    if n < 0:
      return (false, @[], "opus encode failed: " & $n)
    encoded.setLen(int(n))
    result = (true, encoded, "")
  else:
    result = (false, @[], "opus support disabled at compile-time")

proc decodeOpus*(decoder: OpusDecoder, packet: ByteSeq): tuple[ok: bool, pcm: seq[int16], err: string] =
  ## Decode one packet. Missing packets can be concealed by passing an empty packet.
  if decoder.isNil or decoder.handle == nil:
    return (false, @[], "opus decoder is not initialized")
  if packet.len > int(high(cint)):
    return (false, @[], "opus packet is too large")
  when defined(eirEnableOpus):
    var pcm: seq[int16] = newSeq[int16](opusFrameSamples(decoder.cfg))
    var n: cint
    if packet.len == 0:
      n = opus_decode(decoder.handle, nil, 0,
        addr pcm[0], cint(opusFrameSamplesPerChannel(decoder.cfg)), 0)
    else:
      n = opus_decode(decoder.handle, unsafeAddr packet[0], cint(packet.len),
        addr pcm[0], cint(opusFrameSamplesPerChannel(decoder.cfg)), 0)
    if n < 0:
      return (false, @[], "opus decode failed: " & $n)
    pcm.setLen(int(n) * decoder.cfg.channels)
    result = (true, pcm, "")
  else:
    result = (false, @[], "opus support disabled at compile-time")
