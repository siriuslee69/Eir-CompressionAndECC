## -------------------------------------------------
## Opus Binding Tests <- disabled builds stay usable
## -------------------------------------------------

import std/unittest
when not defined(eirEnableOpus):
  import std/strutils
import ../src/eir_compression_and_ecc

suite "Opus binding":
  test "default configuration is a 20 ms conversational frame":
    let cfg = defaultOpusConfig()
    check cfg.frameMs == 20'f32
    check opusFrameSamples(cfg) == 960

  test "2.5 ms low-delay frames have the correct sample count":
    var cfg = defaultOpusConfig()
    cfg.frameMs = 2.5'f32
    check opusFrameSamples(cfg) == 120

  test "disabled builds return a useful initialization error":
    let initialized = initOpusEncoder()
    when defined(eirEnableOpus):
      check initialized.ok
      initialized.encoder.destroy()
    else:
      check not initialized.ok
      check initialized.err.contains("eirEnableOpus")
