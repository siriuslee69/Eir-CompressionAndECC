import std/[os, strutils]

version       = "0.1.0"
author        = "siriuslee69"
description   = "Compression and ECC primitives for storage and transport pipelines."
license       = "Proprietary"
srcDir        = "src"
bin           = @[]
requires "nim >= 1.6.0", "nimsimd >= 1.3.2", "webui >= 2.5.0"

proc shellPath(p: string): string =
  result = quoteShell(p.replace('\\', '/'))

proc shellCommand(command: string; args: openArray[string]): string =
  var
    parts: seq[string] = @[shellPath(command)]
  for arg in args:
    parts.add(shellPath(arg))
  result = parts.join(" ")

proc runCommand(command: string; args: openArray[string]) =
  exec shellCommand(command, args)

proc otterRootDir(): string =
  var
    candidates: array[2, string] = [
      joinPath(parentDir(getCurrentDir()), "Otter-RepoEvaluation"),
      joinPath(getCurrentDir(), "submodules", "Otter-RepoEvaluation")
    ]
  for path in candidates:
    if fileExists(joinPath(path, "src", "clients", "test_ui", "app.nim")):
      return path
  raise newException(IOError, "Missing Otter-RepoEvaluation")

proc otterTestUiPath(): string =
  var
    name: string = "otter-test-ui"
  when defined(windows):
    name.add(".exe")
  result = joinPath(getCurrentDir(), "build", name)

proc buildOtterTestUi() =
  var
    root: string = otterRootDir()
  if not dirExists(joinPath(getCurrentDir(), "build")):
    mkDir(joinPath(getCurrentDir(), "build"))
  runCommand("nim", @["c", "--path:" & joinPath(root, "src"),
    "--out:" & otterTestUiPath(),
    joinPath(root, "src", "clients", "test_ui", "app.nim")])

task buildLib, "Build the eir_compression_and_ecc module":
  exec "nim c --app:lib src/eir_compression_and_ecc.nim"

task buildRelease, "Build an optimized eir_compression_and_ecc library":
  exec "nim c -d:release --app:lib --out:build/eir_compression_and_ecc src/eir_compression_and_ecc.nim"

task buildThirdParty, "Build vendored LZ4/Zstd static libraries":
  when defined(windows):
    exec "powershell -ExecutionPolicy Bypass -File tools/build_third_party.ps1"
  else:
    exec "sh tools/build_third_party.sh"

task buildTestUi, "Build the pragma-driven Otter test UI":
  buildOtterTestUi()

task testUi, "Discover Eir Otter tests and open the isolated test UI":
  buildOtterTestUi()
  runCommand(otterTestUiPath(), @["--repo-root:" & getCurrentDir()])

task test, "Run eir_compression_and_ecc tests":
  exec "nim c -r evaluation/tests/test_parity.nim"
  exec "nim c -r evaluation/tests/test_hamming12_8.nim"
  exec "nim c -r evaluation/tests/test_ldpc_bitflip.nim"
  exec "nim c -r evaluation/tests/test_sliding_window_rlc.nim"
  exec "nim c -r evaluation/tests/test_reed_solomon.nim"
  exec "nim c -r evaluation/tests/test_rle.nim"
  exec "nim c -r evaluation/tests/test_document_bw.nim"
  exec "nim c -r evaluation/tests/test_lz4_c.nim"
  exec "nim c -r evaluation/tests/test_zstd_c.nim"
  exec "nim c -r evaluation/tests/test_http_content_coding.nim"
  exec "nim c -r evaluation/tests/test_deepzip.nim"
  exec "nim c -r evaluation/tests/test_llbvc.nim"
  exec "nim c -r evaluation/tests/test_opus_binding.nim"
  exec "nim c -r evaluation/tests/test_simd_variants.nim"
  exec "nim c -r evaluation/tests/test_pipeline.nim"
  exec "nim c -r evaluation/tests/test_algorithm_properties.nim"

task testSimd, "Run SIMD-Nexus-backed media and FEC tests":
  exec "nim c -r evaluation/tests/test_sliding_window_rlc.nim"
  exec "nim c -r evaluation/tests/test_llbvc.nim"
  exec "nim c -d:eirEnableAvx2 -r evaluation/tests/test_sliding_window_rlc.nim"
  exec "nim c -d:eirEnableAvx2 -r evaluation/tests/test_llbvc.nim"
  exec "nim c -r evaluation/tests/test_reed_solomon.nim"
  exec "nim c -d:eirEnableAvx2 --out:build/test_rs_avx2 -r evaluation/tests/test_reed_solomon.nim"

task autopush, "Add, commit, and push with message from agents/PROGRESS.md":
  let primaryPath = "agents/PROGRESS.md"
  let fallbackPath = "agents/progress.md"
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
