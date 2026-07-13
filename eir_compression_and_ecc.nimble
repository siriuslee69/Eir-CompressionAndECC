import std/[os, strutils]

version       = "0.1.0"
author        = "siriuslee69"
description   = "Compression and ECC primitives for storage and transport pipelines."
license       = "Proprietary"
srcDir        = "src"
bin           = @[]
requires "nim >= 1.6.0", "nimsimd >= 1.3.2"

task buildLib, "Build the eir_compression_and_ecc module":
  exec "nim c --app:lib src/eir_compression_and_ecc.nim"

task buildRelease, "Build an optimized eir_compression_and_ecc library":
  exec "nim c -d:release --app:lib --out:build/eir_compression_and_ecc src/eir_compression_and_ecc.nim"

task buildThirdParty, "Build vendored LZ4/Zstd static libraries":
  when defined(windows):
    exec "powershell -ExecutionPolicy Bypass -File tools/build_third_party.ps1"
  else:
    exec "sh tools/build_third_party.sh"

task test, "Run eir_compression_and_ecc tests":
  exec "nim c -r tests/test_parity.nim"
  exec "nim c -r tests/test_hamming12_8.nim"
  exec "nim c -r tests/test_ldpc_bitflip.nim"
  exec "nim c -r tests/test_rle.nim"
  exec "nim c -r tests/test_document_bw.nim"
  exec "nim c -r tests/test_lz4_c.nim"
  exec "nim c -r tests/test_zstd_c.nim"
  exec "nim c -r tests/test_http_content_coding.nim"
  exec "nim c -r tests/test_deepzip.nim"
  exec "nim c -r tests/test_gpzip.nim"
  exec "nim c -r tests/test_psozip.nim"
  exec "nim c -r tests/test_llbvc.nim"
  exec "nim c -r tests/test_simd_variants.nim"
  exec "nim c -r tests/test_pipeline.nim"
  exec "nim c -r tests/test_algorithm_properties.nim"

task benchPsoSigma, "Run PSO codec benchmark using Sigma-BenchAndEval helpers":
  exec "nim c --path:../Sigma-BenchAndEval/src --path:../Sigma-BenchAndEval/submodules/fylgia/src -d:release -r tests/test_pso_bench_sigma.nim"

task benchPsoSigmaAvx2, "Run PSO benchmark with AVX2 enabled":
  exec "nim c --path:../Sigma-BenchAndEval/src --path:../Sigma-BenchAndEval/submodules/fylgia/src -d:release -d:eirEnableAvx2 -r tests/test_pso_bench_sigma.nim"

task benchPsoRealworld, "Compare PSO codecs with standard compressors on real data":
  exec "nim c --path:../Otter-RepoEvaluation/src -d:release -d:eirEnableAvx2 -d:eirEnableLz4 -d:eirEnableZstd --out:build/tools/bench_pso_realworld -r tools/bench_pso_realworld.nim"

task autopush, "Add, commit, and push with message from .iron/PROGRESS.md":
  let primaryPath = ".iron/PROGRESS.md"
  let fallbackPath = ".iron/progress.md"
  var path = primaryPath
  if (not fileExists(path)) and fileExists(fallbackPath):
    path = fallbackPath
  var msg = ""
  if fileExists(path):
    let content = readFile(path)
    for line in content.splitLines:
      if line.startsWith("Commit Message:"):
        msg = line["Commit Message:".len .. ^1].strip()
        break
  if msg.len == 0:
    msg = "No specific commit message given."
  exec "git add -A ."
  let staged = gorge("git diff --cached --name-only").strip()
  if staged.len == 0:
    echo "No staged changes. Skipping commit."
  else:
    exec "git commit -m \"" & msg.replace("\"", "\\\"") & "\""
  exec "git push"

task switch, "Toggle the working branch between nightly and main":
  var
    branch: string = gorge("git branch --show-current").strip()
    target: string = ""
  if branch == "nightly":
    target = "main"
  else:
    target = "nightly"
  echo "Switching from '" & (if branch.len > 0: branch else: "(detached HEAD)") &
    "' to '" & target & "'."
  exec "git checkout " & target

task applynightly, "Promote nightly onto main by fast-forward and push":
  var
    branch: string = gorge("git branch --show-current").strip()
  if branch == "main":
    quit "On 'main'. Run `nimble switch` to move to nightly before applying."
  exec "git fetch . nightly:main"
  exec "git push origin nightly:main"
  echo "main is now at the nightly state; nightly branch left intact."
