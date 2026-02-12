## ---------------------------------------------------------
## PSO Benchmark <- Sigma compareAlgorithms integration test
## ---------------------------------------------------------

import std/unittest

import sigma_bench_and_eval
import ../src/eir_compression_and_ecc

proc makeBenchPayload(): ByteSeq =
  var
    bs: ByteSeq = @[]
    i: int = 0
  bs = newSeq[uint8](32768)
  i = 0
  while i < bs.len:
    bs[i] = uint8((i xor (i shr 3) xor (i shl 1) + 73) and 0xff)
    i = i + 1
  result = bs

suite "PSO benchmark":
  test "mbonv, mbnv, mbopso scalar/sse2/avx2 compare":
    let
      src = makeBenchPayload()
      algos = [
        BenchAlgo(name: "mbonv_scalar", run: proc() = discard encodeMbOnvPso(src)),
        BenchAlgo(name: "mbonv_sse2", run: proc() = discard encodeMbOnvPsoSse2(src)),
        BenchAlgo(name: "mbonv_avx2", run: proc() = discard encodeMbOnvPsoAvx2(src)),
        BenchAlgo(name: "mbnv_scalar", run: proc() = discard encodeMbNvPso(src)),
        BenchAlgo(name: "mbnv_sse2", run: proc() = discard encodeMbNvPsoSse2(src)),
        BenchAlgo(name: "mbnv_avx2", run: proc() = discard encodeMbNvPsoAvx2(src)),
        BenchAlgo(name: "mbopso_scalar", run: proc() = discard encodeMbOPso(src)),
        BenchAlgo(name: "mbopso_sse2", run: proc() = discard encodeMbOPsoSse2(src)),
        BenchAlgo(name: "mbopso_avx2", run: proc() = discard encodeMbOPsoAvx2(src)),
        BenchAlgo(name: "deepzip_sse2", run: proc() = discard encodeDeepZipSse2(src)),
        BenchAlgo(name: "gpzip_sse2", run: proc() = discard encodeGpZipSse2(src))
      ]
      loops = 250
      warmup = 20
      results = compareAlgorithms(algos, loops = loops, warmup = warmup)
    check results.len == algos.len
    for r in results:
      check r.loops == loops
      check r.totalTicks > 0
      check r.avgTicks >= 0
    echo formatBenchResults(results)
