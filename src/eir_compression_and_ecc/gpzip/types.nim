## ---------------------------------------------------
## GP-Zip Types <- genetic-program style codec config
## ---------------------------------------------------

type
  ## GpZipConfig: config for GP-Zip style codec.
  GpZipConfig* = object
    windowBytes*: int

const
  ## gpZipDefaultConfig: default GP-Zip settings.
  gpZipDefaultConfig* = GpZipConfig(windowBytes: 256)
