import std/os

switch("path", "src")
switch("path", "../SIMD-Nexus/src")
if dirExists(joinPath(thisDir(), "..", "Otter-RepoEvaluation", "src")):
  switch("path", joinPath(thisDir(), "..", "Otter-RepoEvaluation", "src"))
else:
  switch("path", joinPath(thisDir(), "submodules", "Otter-RepoEvaluation", "src"))
# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config
