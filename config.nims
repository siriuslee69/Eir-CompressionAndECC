import std/os

switch("path", "src")
switch("path", "../SIMD-Nexus/src")

## Shared pragmas and promises: one copy for the whole workspace.
if dirExists(thisDir() & "/../Rune-Pragmas/meta"):
  switch("path", thisDir() & "/../Rune-Pragmas/meta")
if dirExists(thisDir() & "/submodules/Rune-Pragmas/meta"):
  switch("path", thisDir() & "/submodules/Rune-Pragmas/meta")
if dirExists(thisDir() & "/../Var-Invariants/src"):
  switch("path", thisDir() & "/../Var-Invariants/src")
if dirExists(thisDir() & "/submodules/Var-Invariants/src"):
  switch("path", thisDir() & "/submodules/Var-Invariants/src")
if dirExists(joinPath(thisDir(), "..", "Otter-RepoEvaluation", "src")):
  switch("path", joinPath(thisDir(), "..", "Otter-RepoEvaluation", "src"))
else:
  switch("path", joinPath(thisDir(), "submodules", "Otter-RepoEvaluation", "src"))
# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config
