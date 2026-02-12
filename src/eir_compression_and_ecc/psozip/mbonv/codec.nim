## -------------------------------------------------------------
## MBOnvPSO Codec <- coordinator importing scalar/SSE/AVX backends
## -------------------------------------------------------------

import ./codec_common
import ./codec_scalar

when defined(amd64) or defined(i386):
  import ./codec_sse
  when defined(eirEnableAvx2):
    import ./codec_avx

export codec_common
export codec_scalar
when defined(amd64) or defined(i386):
  export codec_sse
  when defined(eirEnableAvx2):
    export codec_avx

