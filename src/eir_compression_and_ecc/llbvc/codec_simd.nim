## ----------------------------------------------------
## L-LBVC SIMD <- backend-specific L-LBVC entry points
## ----------------------------------------------------

import ../level0/types
import ./types
import ./codec

## encodeLlBvcSse2: encode with SSE2 backend selection.
proc encodeLlBvcSse2*(frames: seq[ByteSeq], cfg: LlBvcConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = encodeLlBvc(frames, cfg, llbvcSse2)

## encodeLlBvcAvx2: encode with AVX2 backend selection.
proc encodeLlBvcAvx2*(frames: seq[ByteSeq], cfg: LlBvcConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  result = encodeLlBvc(frames, cfg, llbvcAvx2)
