## -------------------------------------------------------
## DeepZip Types <- lightweight neural predictor settings
## -------------------------------------------------------

type
  ## Configuration for DeepZip predictor tuning.
  ##
  ## The current codec implementation uses fixed constants internally,
  ## but this type is the stable place where user-facing knobs live.
  DeepZipConfig* = object
    ## Number of hidden-state slots used by the predictor model.
    ## Higher values can improve prediction quality but increase CPU cost.
    hiddenUnits*: int

const
  ## Default predictor configuration for general-purpose payloads.
  deepZipDefaultConfig* = DeepZipConfig(hiddenUnits: 8)
