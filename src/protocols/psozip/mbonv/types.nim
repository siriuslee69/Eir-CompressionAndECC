## -------------------------------------------------------------
## MBOnvPSO Types <- config and state for no-velocity PSO variant
## -------------------------------------------------------------

when defined(amd64) or defined(i386):
  import nimsimd/sse2
  when defined(eirEnableAvx2):
    {.passC: "-mavx2".}
    import nimsimd/avx2

type
  ## MbOnvPsoConfig: MBOnvPSO parameters used by encoder/decoder.
  MbOnvPsoConfig* = object
    ## seed: deterministic random source seed.
    seed*: uint64
    ## alphaStart: initial probability to keep the current position.
    alphaStart*: float64
    ## alphaStop: final probability to keep the current position.
    alphaStop*: float64
    ## alpha2: probability of choosing global over personal guidance.
    alpha2*: float64
    ## beta: probability for the exploration noise bit.
    beta*: float64

  ## MbOnvRng: xorshift state used for deterministic bit-mask sampling.
  MbOnvRng* = object
    ## s: current 64-bit xorshift state.
    s*: uint64

  ## MbOnvState: per-byte predictor state carried across the stream.
  MbOnvState* = object
    ## x: current 8-bit predictor position.
    x*: uint8
    ## p: personal guide (last observed raw individual).
    p*: uint8
    ## g: global guide estimated from bitwise majority statistics.
    g*: uint8
    ## numerator: per-bit count of observed 1s in the decayed window.
    numerator*: array[8, uint8]
    ## denominator: decayed total-count shared by all bit counters.
    denominator*: uint8

when defined(amd64) or defined(i386):
  type
    ## MbOnvStateSse: packed MBOnvPSO predictor state for 16 parallel byte lanes.
    MbOnvStateSse* = object
      ## x: current packed predictor positions.
      x*: M128i
      ## p: packed personal guides.
      p*: M128i
      ## g: packed global guides.
      g*: M128i
      ## numerator: per-bit unsigned counts for each lane byte.
      numerator*: array[8, M128i]
      ## denominator: decayed total-count shared by all bit counters.
      denominator*: uint8

  when defined(eirEnableAvx2):
    type
      ## MbOnvStateAvx: packed MBOnvPSO predictor state for 32 parallel byte lanes.
      MbOnvStateAvx* = object
        ## x: current packed predictor positions.
        x*: M256i
        ## p: packed personal guides.
        p*: M256i
        ## g: packed global guides.
        g*: M256i
        ## numerator: signed per-bit balances for each lane byte.
        ## Positive/zero keeps bit=1 in guide, negative keeps bit=0.
        numerator*: array[8, M256i]

const
  ## mbOnvPsoDefaultConfig: defaults aligned with IEEE_SMC MBOnvPSO.
  mbOnvPsoDefaultConfig* = MbOnvPsoConfig(
    seed: 0xB041_5EED_0000_0001'u64,
    alphaStart: 0.30,
    alphaStop: 0.70,
    alpha2: 0.50,
    beta: 0.50
  )
