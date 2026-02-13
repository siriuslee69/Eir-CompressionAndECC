## ---------------------------------------------------------------
## Asset Compare <- image size comparison for plain vs PSO+compress
## ---------------------------------------------------------------

import std/unittest
import std/os
import std/strutils
import std/strformat
import std/algorithm

import ../src/eir_compression_and_ecc

type
  AssetCompressionRow = object
    path: string
    rawLen: int
    plainCompressedLen: int
    psoCompressedLen: int

proc bytesFromString(s: string): ByteSeq =
  ## s: byte-string loaded from disk.
  var
    i: int = 0
  result = newSeq[uint8](s.len)
  while i < s.len:
    result[i] = uint8(ord(s[i]))
    i = i + 1

proc loadFileBytes(path: string): ByteSeq =
  ## path: filesystem path to input file.
  result = bytesFromString(readFile(path))

proc findAssetImages(): seq[string] =
  ## Returns sorted image paths from the repository assets folder.
  let
    testsDir = parentDir(currentSourcePath())
    rootDir = parentDir(testsDir)
    assetsDir = rootDir / "assets"
  var
    ext: string
  if not dirExists(assetsDir):
    return @[]
  for p in walkFiles(assetsDir / "*"):
    ext = toLowerAscii(splitFile(p).ext)
    if ext == ".png" or ext == ".jpg" or ext == ".jpeg":
      result.add(p)
  result.sort(system.cmp[string])

proc formatRatio(n: int, d: int): string =
  ## n: numerator.
  ## d: denominator.
  if d <= 0:
    return "n/a"
  result = &"{(100.0 * float64(n) / float64(d)):.2f}%"

suite "Asset compare":
  test "images compare plain compression vs PSO+compression":
    var
      assets: seq[string] = findAssetImages()
      rows: seq[AssetCompressionRow] = @[]
      totalRaw: int = 0
      totalPlain: int = 0
      totalPso: int = 0
      i: int = 0
    check assets.len > 0
    i = 0
    while i < assets.len:
      let
        raw = loadFileBytes(assets[i])
        plain = encodeRle(raw)
        plainDec = decodeRle(plain)
        pso = encodeMbOnvPsoSse2Signed(raw)
        psoDec = decodeMbOnvPso(pso)
      check plainDec.ok
      check psoDec.ok
      check plainDec.payload == raw
      check psoDec.payload == raw
      rows.add(AssetCompressionRow(
        path: assets[i],
        rawLen: raw.len,
        plainCompressedLen: plain.len,
        psoCompressedLen: pso.len
      ))
      totalRaw = totalRaw + raw.len
      totalPlain = totalPlain + plain.len
      totalPso = totalPso + pso.len
      i = i + 1

    echo "asset,raw_bytes,plain_bytes,pso_bytes,plain_vs_raw,pso_vs_raw,pso_minus_plain"
    for row in rows:
      echo row.path & "," &
        $row.rawLen & "," &
        $row.plainCompressedLen & "," &
        $row.psoCompressedLen & "," &
        formatRatio(row.plainCompressedLen, row.rawLen) & "," &
        formatRatio(row.psoCompressedLen, row.rawLen) & "," &
        $(row.psoCompressedLen - row.plainCompressedLen)

    echo "TOTAL," &
      $totalRaw & "," &
      $totalPlain & "," &
      $totalPso & "," &
      formatRatio(totalPlain, totalRaw) & "," &
      formatRatio(totalPso, totalRaw) & "," &
      $(totalPso - totalPlain)
