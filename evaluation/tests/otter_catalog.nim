## --------------------------------------------------------------
## Otter Test Catalog <- isolated Eir repository test entry point
## --------------------------------------------------------------

import std/[os, osproc]

import otter_repo_evaluation

proc repoRoot(): string =
  ## Walks up to the folder holding the .nimble file, so moving this file
  ## can never point it at the wrong folder.
  var
    dir: string = parentDir(currentSourcePath())
  while not fileExists(joinPath(dir, "eir_compression_and_ecc.nimble")):
    if dir == parentDir(dir):
      raise newException(IOError, "eir_compression_and_ecc.nimble not found")
    dir = parentDir(dir)
  result = dir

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
