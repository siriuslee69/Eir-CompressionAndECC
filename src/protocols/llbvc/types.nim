## --------------------------------------------------------
## L-LBVC Types <- simplified long-term motion codec types
## --------------------------------------------------------

import ../level0/types

type
  ## LlBvcBackend: backend selector for motion/residual paths.
  LlBvcBackend* = enum
    llbvcScalar,
    llbvcSse2,
    llbvcAvx2

  ## LlBvcSearch: fast diamond search or exhaustive reference search.
  LlBvcSearch* = enum
    llbvcDiamond,
    llbvcExhaustive

  ## LlBvcConfig: frame geometry and search parameters.
  LlBvcConfig* = object
    width*: int
    height*: int
    channels*: int
    blockSize*: int
    searchRadius*: int
    search*: LlBvcSearch

  ## LlBvcDecodeReport: decode status for frame sequences.
  LlBvcDecodeReport* = object
    ok*: bool
    frames*: seq[ByteSeq]
    err*: string

const
  ## llbvcDefaultConfig: starter config for grayscale-like streams.
  llbvcDefaultConfig* = LlBvcConfig(
    width: 32,
    height: 32,
    channels: 1,
    blockSize: 8,
    searchRadius: 2,
    search: llbvcDiamond
  )
