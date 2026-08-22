## --------------------------------------------------------------
## Otter Test Catalog <- isolated Eir repository test entry point
## --------------------------------------------------------------

import std/[os, osproc]

import otter_repo_evaluation

proc repoRoot(): string =
  result = parentDir(parentDir(currentSourcePath()))

proc runSuite() =
  var
    process: Process = startProcess("nimble", workingDir = repoRoot(),
      args = @["test", "-y"], options = {poParentStreams, poUsePath})
    exitCode: int = 0
  exitCode = process.waitForExit()
  process.close()
  if exitCode != 0:
    raise newException(OSError, "Eir test suite failed")

proc otterEirSuite*() {.otterUiTest: ("Compression and ECC suite", "Eir",
    "functional, compression, ecc", "").} =
  runSuite()
