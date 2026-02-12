## -------------------------------------------------------------
## MBOnvPSO Types <- config and state for no-velocity PSO variant
## -------------------------------------------------------------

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
    ## ones: per-bit counters for the number of observed 1-bits.
    ones*: array[8, int]
    ## seen: number of processed individuals used to update `g`.
    seen*: int

const
  ## mbOnvPsoDefaultConfig: defaults aligned with IEEE_SMC MBOnvPSO.
  mbOnvPsoDefaultConfig* = MbOnvPsoConfig(
    seed: 0xB041_5EED_0000_0001'u64,
    alphaStart: 0.30,
    alphaStop: 0.70,
    alpha2: 0.50,
    beta: 0.50
  )
