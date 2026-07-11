## -------------------------------------------------------------
## MBOPSO Types <- config and state for opposition boolean variant
## -------------------------------------------------------------

when defined(amd64) or defined(i386):
  import nimsimd/sse2
  when defined(eirEnableAvx2):
    {.passC: "-mavx2".}
    import nimsimd/avx2

type
  ## MbOPsoConfig: MBOPSO parameters used by encoder/decoder.
  MbOPsoConfig* = object
    ## seed: deterministic random source seed.
    seed*: uint64
    ## alphaStart: initial probability to keep the current position.
    alphaStart*: float64
    ## alphaStop: final probability to keep the current position.
    alphaStop*: float64
    ## alpha2: probability to choose global guidance over personal guidance.
    alpha2*: float64
    ## opposite: probability to use opposition guidance (`not guide`).
    opposite*: float64
    ## beta: probability of exploration jump.
    beta*: float64

  ## MbORng: xorshift state used for deterministic bit-mask sampling.
  MbORng* = object
    ## s: current 64-bit xorshift state.
    s*: uint64

  ## MbOState: per-byte predictor state carried across the stream.
  MbOState* = object
    ## x: current 8-bit predictor position.
    x*: uint8
    ## p: personal guide (last observed raw individual).
    p*: uint8
    ## g: global guide estimated from bitwise majority statistics.
    g*: uint8
    ## ones: per-bit counters for the number of observed 1-bits.
    ones*: array[8, int]
    ## seen: number of processed individuals used to update `g`.
    seen*: int

when defined(amd64) or defined(i386):
  type
    ## MbOStateSse: packed MBOPSO predictor state for 16 parallel byte lanes.
    MbOStateSse* = object
      ## x: current packed predictor positions.
      x*: M128i
      ## p: packed personal guides.
      p*: M128i
      ## g: packed global guides.
      g*: M128i
      ## ones: per-bit per-lane counters for majority aggregation.
      ones*: array[8, array[16, int]]
      ## seen: per-lane counters for processed individuals.
      seen*: array[16, int]

  when defined(eirEnableAvx2):
    type
      ## MbOStateAvx: packed MBOPSO predictor state for 32 parallel byte lanes.
      MbOStateAvx* = object
        ## x: current packed predictor positions.
        x*: M256i
        ## p: packed personal guides.
        p*: M256i
        ## g: packed global guides.
        g*: M256i
        ## ones: per-bit per-lane counters for majority aggregation.
        ones*: array[8, array[32, int]]
        ## seen: per-lane counters for processed individuals.
        seen*: array[32, int]

const
  ## mbOPsoDefaultConfig: defaults for MBOPSO opposition update behavior.
  mbOPsoDefaultConfig* = MbOPsoConfig(
    seed: 0xB041_5EED_0000_0003'u64,
    alphaStart: 0.25,
    alphaStop: 0.75,
    alpha2: 0.55,
    opposite: 0.20,
    beta: 0.40
  )
