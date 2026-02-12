## -------------------------------------------------------------
## MBOPSO Types <- config and state for opposition boolean variant
## -------------------------------------------------------------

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
