## ---------------------------------------------------
## GP-Zip Types <- genetic-program style codec config
## ---------------------------------------------------

type
  ## Configuration for GP-Zip predictor windowing.
  ##
  ## The codec evaluates several predictor programs per window and chooses
  ## the one with the best residual score. This value controls window size.
  GpZipConfig* = object
    ## Number of input bytes per predictor-selection window.
    ## Larger windows reduce metadata but react slower to pattern changes.
    windowBytes*: int

const
  ## Default GP-Zip window size.
  gpZipDefaultConfig* = GpZipConfig(windowBytes: 256)
