## -------------------------------------------------------------------------
## PSO Real-World Benchmark <- ratio, roundtrip, and throughput comparison
## -------------------------------------------------------------------------

import std/[algorithm, os, osproc, streams, strformat, strutils, tables]

import ../src/eir_compression_and_ecc
import protocols/evaluation/benchmarks
import protocols/instrumentation

type
  DecodeResult = tuple[ok: bool, payload: ByteSeq, err: string]
  EncodeProc = proc(A: ByteSeq): ByteSeq {.closure.}
  DecodeProc = proc(A: ByteSeq): DecodeResult {.closure.}

  Corpus = object
    name: string
    kind: string
    source: string
    payload: ByteSeq

  Codec = object
    name: string
    encode: EncodeProc
    decode: DecodeProc

  BenchRow = object
    corpus: string
    kind: string
    codec: string
    rawBytes: int
    encodedBytes: int
    encodeLoops: int
    decodeLoops: int
    encodeNs: int64
    decodeNs: int64

  Aggregate = object
    rawBytes: int64
    encodedBytes: int64
    processedEncodeBytes: int64
    processedDecodeBytes: int64
    encodeNs: int64
    decodeNs: int64

var
  benchSink: uint64 = 0'u64

const
  mbOnvLz4Signature: array[4, byte] = [69'u8, 77'u8, 76'u8, 49'u8] # "EML1"
  mbOnvZstdSignature: array[4, byte] = [69'u8, 77'u8, 90'u8, 49'u8] # "EMZ1"
  mbOnvDiagnosticHeaderLen = 20

proc bytesFromString(s: string): ByteSeq =
  ## s: binary-safe Nim string to copy into a byte sequence.
  var i: int = 0
  result = newSeq[byte](s.len)
  while i < s.len:
    result[i] = byte(ord(s[i]))
    i = i + 1

proc stringFromBytes(A: openArray[byte]): string =
  ## A: byte sequence to copy into a binary-safe Nim string.
  var i: int = 0
  result = newString(A.len)
  while i < A.len:
    result[i] = char(A[i])
    i = i + 1

proc loadCorpusFile(name, kind, path: string): Corpus =
  ## name/kind/path: result label, data class, and source file.
  result.name = name
  result.kind = kind
  result.source = path
  result.payload = bytesFromString(readFile(path))

proc makeRawRgba(n: int): ByteSeq =
  ## n: square image edge length for a smooth synthetic RGBA frame.
  var
    x, y, o: int = 0
    checker: byte = 0
  result = newSeq[byte](n * n * 4)
  while y < n:
    x = 0
    while x < n:
      o = (y * n + x) * 4
      checker = if ((x div 32) xor (y div 32)) mod 2 == 0: 24'u8 else: 0'u8
      result[o] = byte((x * 255) div max(1, n - 1))
      result[o + 1] = byte((y * 255) div max(1, n - 1))
      result[o + 2] = byte(((x + y) div 2 + int(checker)) and 0xff)
      result[o + 3] = 255'u8
      x = x + 1
    y = y + 1

proc appendU16Le(A: var ByteSeq, v: uint16) =
  ## A/v: destination and little-endian sample value.
  A.add(byte(v))
  A.add(byte(v shr 8))

proc appendU64Le(A: var ByteSeq, v: uint64) =
  ## A/v: destination and little-endian predictor metadata value.
  var i: int = 0
  while i < 8:
    A.add(byte(v shr (i * 8)))
    i = i + 1

proc readDiagnosticU64Le(A: openArray[byte], o: int): uint64 =
  ## A/o: source bytes and offset of a little-endian metadata value.
  var i: int = 0
  while i < 8:
    result = result or (uint64(A[o + i]) shl (i * 8))
    i = i + 1

proc startsWithSignature(A: openArray[byte], S: array[4, byte]): bool =
  ## A/S: candidate diagnostic frame and required four-byte signature.
  var i: int = 0
  if A.len < S.len:
    return false
  while i < S.len:
    if A[i] != S[i]:
      return false
    i = i + 1
  result = true

proc makeSensorSamples(n: int): ByteSeq =
  ## n: number of slowly changing four-channel sensor records.
  var
    i: int = 0
    temperature, pressure, humidity, vibration: uint16 = 0
  result = newSeqOfCap[byte](n * 8)
  while i < n:
    temperature = uint16(2200 + ((i div 11) mod 70) - ((i div 127) mod 25))
    pressure = uint16(10000 + ((i * 3) mod 180) - ((i div 257) mod 90))
    humidity = uint16(4500 + ((i div 7) mod 140))
    vibration = uint16((i xor (i shr 4)) and 0x3f)
    result.appendU16Le(temperature)
    result.appendU16Le(pressure)
    result.appendU16Le(humidity)
    result.appendU16Le(vibration)
    i = i + 1

proc makeNoise(n: int): ByteSeq =
  ## n: deterministic SplitMix64 payload length.
  var
    i: int = 0
    x: uint64 = 0xC0FF_EE12_3456_789A'u64
    z: uint64 = 0'u64
    lane: int = 8
  result = newSeq[byte](n)
  while i < n:
    if lane == 8:
      x = x + 0x9E37_79B9_7F4A_7C15'u64
      z = x
      z = (z xor (z shr 30)) * 0xBF58_476D_1CE4_E5B9'u64
      z = (z xor (z shr 27)) * 0x94D0_49BB_1331_11EB'u64
      z = z xor (z shr 31)
      lane = 0
    result[i] = byte(z shr (lane * 8))
    lane = lane + 1
    i = i + 1

proc addFileIfPresent(C: var seq[Corpus], name, kind, path: string) =
  ## C/name/kind/path: corpus list and optional real-world file description.
  if fileExists(path):
    C.add(loadCorpusFile(name, kind, path))

proc buildCorpora(): seq[Corpus] =
  ## Builds repository-backed and deterministic representative payloads.
  var
    root: string = parentDir(parentDir(currentSourcePath()))
    workspace: string = parentDir(root)
  result.addFileIfPresent("package_lock", "json",
    workspace / "Lyra-ThreeJS-Sculpt" / "package-lock.json")
  result.addFileIfPresent("benchmark_json", "json",
    workspace / "Bifrost-ExchangeProtocols" / "submodules" / "Tyr-Crypto" /
    "docs" / "research" / "ntru_saber" / "benchmarks" / "baseline.json")
  result.addFileIfPresent("nim_crypto_source", "source",
    workspace / "Tyr-Crypto" / "src" / "protocols" / "custom_crypto" /
    "asymmetric" / "pq" / "kyber" / "poly.nim")
  result.addFileIfPresent("eir_readme", "text", root / "README.md")
  result.addFileIfPresent("anki_csv", "csv", workspace / "Uni" /
    "Oeffentliches_Recht_Pruefungsschemata_Anki.csv")
  result.addFileIfPresent("jpeg_photo", "compressed_media",
    root / "assets" / "8b9fa0631483d915027e28f7a459e226.jpg")
  result.addFileIfPresent("png_frame", "compressed_media",
    root / "assets" / "vlcsnap-2022-01-13-00h13m07s553.png")
  result.addFileIfPresent("native_executable", "executable",
    getAppFilename())
  result.add(Corpus(name: "raw_rgba", kind: "raw_image",
    source: "generated 512x512 RGBA", payload: makeRawRgba(512)))
  result.add(Corpus(name: "sensor_u16", kind: "binary_telemetry",
    source: "generated 32768 four-channel records",
    payload: makeSensorSamples(32768)))
  result.add(Corpus(name: "deterministic_noise", kind: "noise",
    source: "generated SplitMix64", payload: makeNoise(256 * 1024)))

proc decodeRleResult(A: ByteSeq): DecodeResult =
  ## A: Eir RLE frame.
  result = decodeRle(A)

proc decodeDeepZipResult(A: ByteSeq): DecodeResult =
  ## A: Eir DeepZip frame.
  result = decodeDeepZipSse2(A)

proc decodeGpZipResult(A: ByteSeq): DecodeResult =
  ## A: Eir GP-Zip frame.
  result = decodeGpZipSse2(A)

proc decodeMbOnvResult(A: ByteSeq): DecodeResult =
  ## A: Eir MBOnvPSO frame with embedded backend and seed.
  result = decodeMbOnvPso(A)

proc decodeMbNvResult(A: ByteSeq): DecodeResult =
  ## A: Eir MBnvPSO frame.
  result = decodeMbNvPso(A)

proc decodeMbOResult(A: ByteSeq): DecodeResult =
  ## A: Eir MBOPSO frame.
  result = decodeMbOPso(A)

proc decodeLz4Result(A: ByteSeq): DecodeResult =
  ## A: Eir LZ4 frame.
  result = decodeLz4(A)

proc decodeZstdResult(A: ByteSeq): DecodeResult =
  ## A: Eir Zstd frame.
  result = decodeZstd(A)

proc encodeRleBytes(A: ByteSeq): ByteSeq =
  ## A: bytes encoded through the scalar RLE overload.
  result = encodeRle(A)

proc encodeMbOnvScalarBytes(A: ByteSeq): ByteSeq =
  ## A: bytes encoded through the scalar MBOnvPSO overload.
  result = encodeMbOnvPso(A)

proc encodeMbOnvSignedBytes(A: ByteSeq): ByteSeq =
  ## A: bytes encoded through the signed-balance SSE2 MBOnvPSO path.
  result = encodeMbOnvPsoSse2Signed(A)

proc encodeMbNvBytes(A: ByteSeq): ByteSeq =
  ## A: bytes encoded through the scalar MBnvPSO overload.
  result = encodeMbNvPso(A)

proc encodeMbOBytes(A: ByteSeq): ByteSeq =
  ## A: bytes encoded through the scalar MBOPSO overload.
  result = encodeMbOPso(A)

proc mbOnvResidual(A: ByteSeq, C: MbOnvPsoConfig): ByteSeq =
  ## A/C: source bytes and deterministic MBOnv predictor configuration.
  var
    adjustments: ByteSeq = buildMbOnvAdjustments(A, C)
    i: int = 0
  result = newSeq[byte](A.len)
  while i < A.len:
    result[i] = A[i] xor adjustments[i]
    i = i + 1

proc encodeMbOnvCompressed(A: ByteSeq, useZstd: bool): ByteSeq =
  ## A/useZstd: source bytes and residual compressor selection.
  var
    C: MbOnvPsoConfig = mbOnvPsoDefaultConfig
    residual: ByteSeq = mbOnvResidual(A, C)
    compressed: ByteSeq = if useZstd: encodeZstd(residual) else: encodeLz4(residual)
    S: array[4, byte] = if useZstd: mbOnvZstdSignature else: mbOnvLz4Signature
  result.add(S)
  result.appendU64Le(uint64(A.len))
  result.appendU64Le(C.seed)
  result.add(compressed)

proc encodeMbOnvLz4(A: ByteSeq): ByteSeq =
  ## A: bytes transformed by MBOnv and compressed by LZ4.
  result = encodeMbOnvCompressed(A, false)

proc encodeMbOnvZstd(A: ByteSeq): ByteSeq =
  ## A: bytes transformed by MBOnv and compressed by Zstd level 3.
  result = encodeMbOnvCompressed(A, true)

proc decodeMbOnvCompressed(A: ByteSeq): DecodeResult =
  ## A: diagnostic MBOnv residual frame compressed by LZ4 or Zstd.
  var
    useZstd: bool = false
    targetLen: int = 0
    C: MbOnvPsoConfig = mbOnvPsoDefaultConfig
    compressed: ByteSeq = @[]
    residual: DecodeResult
  if A.len < mbOnvDiagnosticHeaderLen:
    return (false, @[], "MBOnv diagnostic frame is truncated")
  if A.startsWithSignature(mbOnvZstdSignature):
    useZstd = true
  elif not A.startsWithSignature(mbOnvLz4Signature):
    return (false, @[], "MBOnv diagnostic frame signature is invalid")
  targetLen = int(readDiagnosticU64Le(A, 4))
  C.seed = readDiagnosticU64Le(A, 12)
  compressed = A[mbOnvDiagnosticHeaderLen .. ^1]
  residual = if useZstd: decodeZstd(compressed) else: decodeLz4(compressed)
  if not residual.ok:
    return residual
  result = decodeMbOnvAdjustedScalar(residual.payload, targetLen, C)

proc encodeMbOnvBest8(A: ByteSeq): ByteSeq =
  ## A: input scored with eight deterministic normal-format MBOnv seeds.
  var
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig
    candidate: ByteSeq = @[]
    i: int = 0
  while i < 8:
    cfg.seed = mbOnvPsoDefaultConfig.seed + uint64(i)
    candidate = encodeMbOnvPsoSse2Signed(A, cfg)
    if result.len == 0 or candidate.len < result.len:
      result = candidate
    i = i + 1

proc buildCodecs(): seq[Codec] =
  ## Returns all in-process codecs included in ratio and speed measurements.
  result = @[
    Codec(name: "rle", encode: encodeRleBytes, decode: decodeRleResult),
    Codec(name: "deepzip_sse2", encode: encodeDeepZipSse2,
      decode: decodeDeepZipResult),
    Codec(name: "gpzip_sse2", encode: encodeGpZipSse2,
      decode: decodeGpZipResult),
    Codec(name: "mbonv_scalar", encode: encodeMbOnvScalarBytes,
      decode: decodeMbOnvResult),
    Codec(name: "mbonv_sse2_signed", encode: encodeMbOnvSignedBytes,
      decode: decodeMbOnvResult),
    Codec(name: "mbonv_best8", encode: encodeMbOnvBest8,
      decode: decodeMbOnvResult),
    Codec(name: "mbnv", encode: encodeMbNvBytes,
      decode: decodeMbNvResult),
    Codec(name: "mbopso", encode: encodeMbOBytes,
      decode: decodeMbOResult),
    Codec(name: "mbonv_plus_lz4", encode: encodeMbOnvLz4,
      decode: decodeMbOnvCompressed),
    Codec(name: "mbonv_plus_zstd", encode: encodeMbOnvZstd,
      decode: decodeMbOnvCompressed),
    Codec(name: "lz4", encode: encodeLz4, decode: decodeLz4Result),
    Codec(name: "zstd_3", encode: encodeZstd, decode: decodeZstdResult)
  ]

proc loopsFor(n: int, multiplier: int = 1): int =
  ## n/multiplier: payload bytes and extra work factor for one encode call.
  var targetBytes: int = 4 * 1024 * 1024
  if n <= 0:
    return 1
  result = targetBytes div max(1, n * multiplier)
  result = max(2, min(80, result))

proc touch(A: openArray[byte]) =
  ## A: result bytes mixed into a global benchmark sink.
  benchSink = benchSink xor uint64(A.len)
  if A.len > 0:
    benchSink = benchSink xor uint64(A[A.len div 2])

proc benchmarkEncode(E: EncodeProc, A: ByteSeq, loops: int): int64 {.
    otterBench.} =
  ## E/A/loops: encoder, source bytes, and measured repetition count.
  var
    output: ByteSeq = E(A)
    algorithms: array[1, BenchAlgo]
    measurements: seq[BenchResult] = @[]
  touch(output)
  algorithms[0] = BenchAlgo(name: "encode", run: proc() {.closure.} =
    output = E(A)
    touch(output)
  )
  measurements = compareAlgorithms(algorithms, loops = loops, warmup = 1)
  if measurements.len != 1:
    raise newException(ValueError, "Otter returned no encode measurement")
  result = measurements[0].totalTicks

proc benchmarkDecode(D: DecodeProc, A: ByteSeq, loops: int): int64 {.
    otterBench.} =
  ## D/A/loops: decoder, encoded bytes, and measured repetition count.
  var
    output: DecodeResult = D(A)
    algorithms: array[1, BenchAlgo]
    measurements: seq[BenchResult] = @[]
  if not output.ok:
    raise newException(ValueError, output.err)
  touch(output.payload)
  algorithms[0] = BenchAlgo(name: "decode", run: proc() {.closure.} =
    output = D(A)
    if not output.ok:
      raise newException(ValueError, output.err)
    touch(output.payload)
  )
  measurements = compareAlgorithms(algorithms, loops = loops, warmup = 1)
  if measurements.len != 1:
    raise newException(ValueError, "Otter returned no decode measurement")
  result = measurements[0].totalTicks

proc benchmarkCodec(C: Corpus, K: Codec): BenchRow =
  ## C/K: one corpus and one codec to verify and measure.
  var
    encoded: ByteSeq = K.encode(C.payload)
    decoded: DecodeResult = K.decode(encoded)
    workFactor: int = if K.name == "mbonv_best8": 8 else: 1
  if not decoded.ok:
    raise newException(ValueError, C.name & "/" & K.name & ": " & decoded.err)
  if decoded.payload != C.payload:
    raise newException(ValueError, C.name & "/" & K.name &
      ": roundtrip mismatch")
  result.corpus = C.name
  result.kind = C.kind
  result.codec = K.name
  result.rawBytes = C.payload.len
  result.encodedBytes = encoded.len
  result.encodeLoops = loopsFor(C.payload.len, workFactor)
  result.decodeLoops = loopsFor(C.payload.len)
  result.encodeNs = benchmarkEncode(K.encode, C.payload, result.encodeLoops)
  result.decodeNs = benchmarkDecode(K.decode, encoded, result.decodeLoops)

proc ratio(R: BenchRow): float64 =
  ## R: measured row whose encoded/raw percentage is returned.
  if R.rawBytes == 0:
    return 0.0
  result = 100.0 * float64(R.encodedBytes) / float64(R.rawBytes)

proc throughput(n, loops: int, elapsedNs: int64): float64 =
  ## n/loops/elapsedNs: bytes, repetitions, and elapsed nanoseconds.
  if elapsedNs <= 0:
    return 0.0
  result = float64(n * loops) * 1_000_000_000.0 /
    float64(elapsedNs) / (1024.0 * 1024.0)

proc printRow(R: BenchRow) =
  ## R: one CSV benchmark row.
  echo R.corpus & "," & R.kind & "," & R.codec & "," &
    $R.rawBytes & "," & $R.encodedBytes & "," &
    &"{ratio(R):.3f}" & "," &
    &"{throughput(R.rawBytes, R.encodeLoops, R.encodeNs):.3f}" & "," &
    &"{throughput(R.rawBytes, R.decodeLoops, R.decodeNs):.3f}" & "," &
    $R.encodeLoops & "," & $R.decodeLoops

proc updateAggregate(A: var Aggregate, R: BenchRow) =
  ## A/R: aggregate totals and one measured row.
  A.rawBytes = A.rawBytes + int64(R.rawBytes)
  A.encodedBytes = A.encodedBytes + int64(R.encodedBytes)
  A.processedEncodeBytes = A.processedEncodeBytes +
    int64(R.rawBytes * R.encodeLoops)
  A.processedDecodeBytes = A.processedDecodeBytes +
    int64(R.rawBytes * R.decodeLoops)
  A.encodeNs = A.encodeNs + R.encodeNs
  A.decodeNs = A.decodeNs + R.decodeNs

proc aggregateThroughput(n, elapsedNs: int64): float64 =
  ## n/elapsedNs: total processed bytes and nanoseconds.
  if elapsedNs <= 0:
    return 0.0
  result = float64(n) * 1_000_000_000.0 / float64(elapsedNs) /
    (1024.0 * 1024.0)

proc printAggregates(A: Table[string, Aggregate]) =
  ## A: totals grouped by codec name.
  var
    names: seq[string] = @[]
    row: Aggregate
  for name in A.keys:
    names.add(name)
  names.sort(system.cmp[string])
  echo "AGGREGATE"
  echo "codec,raw_bytes,encoded_bytes,ratio_percent,encode_mib_s,decode_mib_s"
  for name in names:
    row = A[name]
    echo name & "," & $row.rawBytes & "," & $row.encodedBytes & "," &
      &"{100.0 * float64(row.encodedBytes) / float64(row.rawBytes):.3f}" &
      "," & &"{aggregateThroughput(row.processedEncodeBytes, row.encodeNs):.3f}" &
      "," & &"{aggregateThroughput(row.processedDecodeBytes, row.decodeNs):.3f}"

proc runExternal(command: string, args: openArray[string]) =
  ## command/args: external compressor invocation that must succeed.
  var
    P: Process = startProcess(command, args = @args,
      options = {poUsePath, poStdErrToStdOut})
    output: string = P.outputStream.readAll()
    code: int = P.waitForExit()
  P.close()
  if code != 0:
    raise newException(IOError, command & " failed: " & output)

proc externalFileRoundtrip(C: Corpus, command: string,
    compressArgs, decompressArgs: openArray[string], extension: string): int =
  ## C/command/arguments/extension: file-based binary-safe reference roundtrip.
  var
    dir: string = getTempDir() / "eir_pso_realworld_benchmark" /
      (C.name & "_" & command)
    rawPath: string = dir / "input.bin"
    encodedPath: string = rawPath & extension
    decoded: ByteSeq = @[]
  createDir(dir)
  writeFile(rawPath, stringFromBytes(C.payload))
  runExternal(command, @compressArgs & @[rawPath])
  result = getFileSize(encodedPath).int
  removeFile(rawPath)
  runExternal(command, @decompressArgs & @[encodedPath])
  decoded = bytesFromString(readFile(rawPath))
  if decoded != C.payload:
    raise newException(ValueError, command & " external roundtrip mismatch")

proc printExternalRow(C: Corpus, codec: string, encodedLen: int) =
  ## C/codec/encodedLen: corpus, external codec label, and frame size.
  echo C.name & "," & C.kind & "," & codec & "," & $C.payload.len & "," &
    $encodedLen & "," &
    &"{100.0 * float64(encodedLen) / float64(C.payload.len):.3f}"

proc benchmarkExternal(C: Corpus, dir: string) =
  ## C/dir: corpus and temporary directory for external reference frames.
  var encodedLen: int = 0
  discard dir
  if findExe("gzip").len > 0:
    encodedLen = externalFileRoundtrip(C, "gzip", ["-n", "-6", "-k", "-f"],
      ["-d", "-k", "-f"], ".gz")
    C.printExternalRow("gzip_6", encodedLen)
  if findExe("bzip2").len > 0:
    encodedLen = externalFileRoundtrip(C, "bzip2", ["-6", "-k", "-f"],
      ["-d", "-k", "-f"], ".bz2")
    C.printExternalRow("bzip2_6", encodedLen)
  if findExe("xz").len > 0:
    encodedLen = externalFileRoundtrip(C, "xz", ["-6", "-k", "-f"],
      ["-d", "-k", "-f"], ".xz")
    C.printExternalRow("xz_6", encodedLen)

proc runBenchmark() =
  ## Runs all verified in-process measurements and external size references.
  var
    corpora: seq[Corpus] = buildCorpora()
    codecs: seq[Codec] = buildCodecs()
    aggregates: Table[string, Aggregate]
    row: BenchRow
    c, k: int = 0
    tempDir: string = getTempDir() / "eir_pso_realworld_benchmark"
  if not lz4Enabled() or not zstdEnabled():
    raise newException(ValueError,
      "compile with -d:eirEnableLz4 -d:eirEnableZstd")
  echo "CPU,13th Gen Intel Core i9-13900K"
  echo "IN_PROCESS"
  echo "corpus,kind,codec,raw_bytes,encoded_bytes,ratio_percent," &
    "encode_mib_s,decode_mib_s,encode_loops,decode_loops"
  while c < corpora.len:
    k = 0
    while k < codecs.len:
      row = benchmarkCodec(corpora[c], codecs[k])
      printRow(row)
      aggregates.mgetOrPut(codecs[k].name, Aggregate()).updateAggregate(row)
      k = k + 1
    c = c + 1
  printAggregates(aggregates)
  if dirExists(tempDir):
    removeDir(tempDir)
  createDir(tempDir)
  defer:
    if dirExists(tempDir):
      removeDir(tempDir)
  echo "EXTERNAL_SIZE_ONLY"
  echo "corpus,kind,codec,raw_bytes,encoded_bytes,ratio_percent"
  c = 0
  while c < corpora.len:
    benchmarkExternal(corpora[c], tempDir)
    c = c + 1
  echo "BENCH_SINK," & $benchSink

when isMainModule:
  runBenchmark()
