## --------------------------------------------------------------
## MBnvPSO Types <- config and state for boolean PSO with velocity
## --------------------------------------------------------------

when defined(amd64) or defined(i386):
  import nimsimd/sse2
  when defined(eirEnableAvx2):
    {.passC: "-mavx2".}
    import nimsimd/avx2

type
  ## MbNvPsoConfig: MBnvPSO parameters used by encoder/decoder.
  MbNvPsoConfig* = object
    ## seed: deterministic random source seed.
    seed*: uint64
    ## inertia: probability to keep previous velocity bits.
    inertia*: float64
    ## alpha: probability to select personal guidance over global guidance.
    alpha*: float64
    ## gamma: probability to move by `x xor velocity` instead of direct guide.
    gamma*: float64
    ## beta: probability of exploration bit-flip.
    beta*: float64

  ## MbNvRng: xorshift state used for deterministic bit-mask sampling.
  MbNvRng* = object
    ## s: current 64-bit xorshift state.
    s*: uint64

  ## MbNvState: per-byte predictor state carried across the stream.
  MbNvState* = object
    ## x: current 8-bit predictor position.
    x*: uint8
    ## p: personal guide (last observed raw individual).
    p*: uint8
    ## g: global guide estimated from bitwise majority statistics.
    g*: uint8
    ## v: persistent boolean velocity vector.
    v*: uint8
    ## ones: per-bit counters for the number of observed 1-bits.
    ones*: array[8, int]
    ## seen: number of processed individuals used to update `g`.
    seen*: int

when defined(amd64) or defined(i386):
  type
    ## MbNvStateSse: packed MBnvPSO predictor state for 16 parallel byte lanes.
    MbNvStateSse* = object
      ## x: current packed predictor positions.
      x*: M128i
      ## p: packed personal guides.
      p*: M128i
      ## g: packed global guides.
      g*: M128i
      ## v: packed persistent boolean velocity vectors.
      v*: M128i
      ## ones: per-bit per-lane counters for majority aggregation.
      ones*: array[8, array[16, int]]
      ## seen: per-lane counters for processed individuals.
      seen*: array[16, int]

  when defined(eirEnableAvx2):
    type
      ## MbNvStateAvx: packed MBnvPSO predictor state for 32 parallel byte lanes.
      MbNvStateAvx* = object
        ## x: current packed predictor positions.
        x*: M256i
        ## p: packed personal guides.
        p*: M256i
        ## g: packed global guides.
        g*: M256i
        ## v: packed persistent boolean velocity vectors.
        v*: M256i
        ## ones: per-bit per-lane counters for majority aggregation.
        ones*: array[8, array[32, int]]
        ## seen: per-lane counters for processed individuals.
        seen*: array[32, int]

const
  ## mbNvPsoDefaultConfig: defaults for MBnvPSO bit update behavior.
  mbNvPsoDefaultConfig* = MbNvPsoConfig(
    seed: 0xB041_5EED_0000_0002'u64,
    inertia: 0.55,
    alpha: 0.60,
    gamma: 0.65,
    beta: 0.45
  )
