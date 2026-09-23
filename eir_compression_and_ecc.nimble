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

task testSimd, "Run SIMD-Nexus-backed media and FEC tests":
  exec "nim c -r evaluation/tests/test_sliding_window_rlc.nim"
  exec "nim c -r evaluation/tests/test_llbvc.nim"
  exec "nim c -d:eirEnableAvx2 -r evaluation/tests/test_sliding_window_rlc.nim"
  exec "nim c -d:eirEnableAvx2 -r evaluation/tests/test_llbvc.nim"
  exec "nim c -r evaluation/tests/test_reed_solomon.nim"
  exec "nim c -d:eirEnableAvx2 --out:build/test_rs_avx2 -r evaluation/tests/test_reed_solomon.nim"

## Shared tasks (test, autopush, switch, applyNightly, updateSubmodules, …):
## the sibling clone wins, the submodule is the fallback. `nimble sharedTasks`
when fileExists(thisDir() & "/../Nimble-Tasks/src/nimbleTasks.nims"):
  include "../Nimble-Tasks/src/nimbleTasks.nims"
elif fileExists(thisDir() & "/submodules/Nimble-Tasks/src/nimbleTasks.nims"):
  include "submodules/Nimble-Tasks/src/nimbleTasks.nims"
else:
  {.error: "Nimble-Tasks not found: git submodule update --init submodules/Nimble-Tasks".}
