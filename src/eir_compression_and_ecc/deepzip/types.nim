## -------------------------------------------------------
## DeepZip Types <- lightweight neural predictor settings
## -------------------------------------------------------

type
  ## DeepZipConfig: simple config for DeepZip-style encoder.
  DeepZipConfig* = object
    hiddenUnits*: int

const
  ## deepZipDefaultConfig: default DeepZip-like encoder settings.
  deepZipDefaultConfig* = DeepZipConfig(hiddenUnits: 8)
