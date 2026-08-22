## -------------------------------------------------------------------------
## Reed-Solomon ECC <- systematic GF(256) erasure coding over whole shards
## -------------------------------------------------------------------------

import ../level0/types
import simd_nexus/sequences/gf256

const
  rsMaxShards* = 256
  rsAscii* = """
Data is cut into k shards. m parity shards are added. ANY k of the k+m
shards rebuild the original -- it does not matter which ones are lost.

  k = 4 data                    m = 2 parity
  +----+----+----+----+         +----+----+
  | D0 | D1 | D2 | D3 |  ---->  | P0 | P1 |
  +----+----+----+----+         +----+----+

  lose D1 and P0:
  +----+ .... +----+----+         .... +----+
  | D0 | ???? | D2 | D3 |         ???? | P1 |
  +----+ .... +----+----+         .... +----+
         ^-- rebuilt from D0, D2, D3, P1

Every shard is the same length. Shard i of the output only ever depends on
shard i's bytes in the inputs, so the whole thing is one long column-wise
multiply-accumulate in GF(256) -- which is what the SIMD tables do.
"""

type
  ## RsConfig: shard geometry for one Reed-Solomon group.
  ## dataShards: number of original shards, k.
  ## parityShards: number of redundant shards, m.
  ## shardBytes: byte length shared by every shard.
  RsConfig* = object
    dataShards*: int
    parityShards*: int
    shardBytes*: int

  ## RsCodec: shard geometry plus the parity coefficients built from it.
  ## cfg: shard geometry this codec was built for.
  ## parity: m-by-k coefficient matrix in row-major order.
  RsCodec* = object
    cfg*: RsConfig
    parity*: ByteSeq

  ## RsRecoverReport: outcome of one shard recovery run.
  ## ok: recovery status.
  ## recovered: shard indices that were rebuilt.
  ## err: error string when recovery fails.
  RsRecoverReport* = object
    ok*: bool
    recovered*: seq[int]
    err*: string

proc rsSwapRows(M: var ByteSeq, stride, a, b: int) =
  ## M: augmented matrix mutated in place.
  ## stride: byte width of one row.
  ## a/b: row indices to exchange.
  var
    i: int = 0
    t: uint8 = 0'u8
  while i < stride:
    t = M[a * stride + i]
    M[a * stride + i] = M[b * stride + i]
    M[b * stride + i] = t
    i = i + 1

proc rsScaleRow(M: var ByteSeq, stride, row: int, c: uint8) =
  ## M: augmented matrix mutated in place.
  ## stride: byte width of one row.
  ## row: row index to scale.
  ## c: field coefficient every entry is multiplied by.
  var
    i: int = 0
  while i < stride:
    M[row * stride + i] = gf256Mul(M[row * stride + i], c)
    i = i + 1

proc rsEliminateRow(M: var ByteSeq, stride, dst, src: int, c: uint8) =
  ## M: augmented matrix mutated in place.
  ## stride: byte width of one row.
  ## dst/src: destination row and the pivot row subtracted from it.
  ## c: multiple of the pivot row to remove.
  var
    i: int = 0
  while i < stride:
    M[dst * stride + i] = M[dst * stride + i] xor
      gf256Mul(M[src * stride + i], c)
    i = i + 1

proc rsPivotRow(M: ByteSeq, stride, n, col: int): int =
  ## M: augmented matrix being reduced.
  ## stride: byte width of one row.
  ## n: matrix rank.
  ## col: column whose pivot row is searched at or below the diagonal.
  ## Returns the pivot row index, or -1 when the column is all zero.
  var
    i: int = col
  result = -1
  while i < n:
    if M[i * stride + col] != 0'u8:
      return i
    i = i + 1

proc rsClearColumn(M: var ByteSeq, stride, n, col: int) =
  ## M: augmented matrix whose pivot row is already scaled to one.
  ## stride: byte width of one row.
  ## n: matrix rank.
  ## col: column cleared in every row except the pivot row itself.
  var
    i: int = 0
    f: uint8 = 0'u8
  while i < n:
    f = M[i * stride + col]
    if i != col and f != 0'u8:
      rsEliminateRow(M, stride, i, col, f)
    i = i + 1

proc rsInvert(A: openArray[uint8], n: int): ByteSeq =
  ## A: n-by-n matrix in row-major order.
  ## n: matrix rank.
  ## Returns the inverse in row-major order, or an empty sequence when
  ## A is singular.
  var
    stride: int = n * 2
    M: ByteSeq = newSeq[uint8](n * stride)
    i: int = 0
    j: int = 0
    pivot: int = 0
  while i < n:
    j = 0
    while j < n:
      M[i * stride + j] = A[i * n + j]
      j = j + 1
    M[i * stride + n + i] = 1'u8
    i = i + 1
  i = 0
  while i < n:
    pivot = rsPivotRow(M, stride, n, i)
    if pivot < 0:
      return @[]
    if pivot != i:
      rsSwapRows(M, stride, i, pivot)
    rsScaleRow(M, stride, i, gf256Inv(M[i * stride + i]))
    rsClearColumn(M, stride, n, i)
    i = i + 1
  result = newSeq[uint8](n * n)
  i = 0
  while i < n:
    j = 0
    while j < n:
      result[i * n + j] = M[i * stride + n + j]
      j = j + 1
    i = i + 1

proc rsCauchyRow(P: var ByteSeq, o, row, k, m: int) =
  ## P: parity coefficient matrix written in place.
  ## o: byte offset of this row inside P.
  ## row: parity row index, 0..<m.
  ## k/m: data-shard and parity-shard counts.
  var
    j: int = 0
  while j < k:
    P[o + j] = gf256Inv(uint8(row) xor uint8(m + j))
    j = j + 1

proc initRsCodec*(dataShards, parityShards, shardBytes: int): RsCodec =
  ## dataShards: number of original shards, k, at least one.
  ## parityShards: number of redundant shards, m, at least one.
  ## shardBytes: byte length every shard must have.
  ## The coefficients form a Cauchy matrix, so any k of the k+m shards are
  ## enough to rebuild the rest -- there is no unlucky loss pattern.
  var
    i: int = 0
  if dataShards <= 0 or parityShards <= 0 or shardBytes <= 0:
    raise newException(ValueError, "Reed-Solomon shard geometry must be positive")
  if dataShards + parityShards > rsMaxShards:
    raise newException(ValueError, "Reed-Solomon shard count exceeds the field")
  result.cfg.dataShards = dataShards
  result.cfg.parityShards = parityShards
  result.cfg.shardBytes = shardBytes
  result.parity = newSeq[uint8](parityShards * dataShards)
  while i < parityShards:
    rsCauchyRow(result.parity, i * dataShards, i, dataShards, parityShards)
    i = i + 1

proc rsCombine(dst: var ByteSeq, D: openArray[ByteSeq],
    C: openArray[uint8], o, k: int) =
  ## dst: accumulator the caller zeroed to the shard length.
  ## D: source shards indexed 0..<k.
  ## C: coefficient matrix in row-major order.
  ## o: byte offset of the wanted row inside C.
  ## k: number of columns to combine.
  var
    j: int = 0
  while j < k:
    if C[o + j] != 0'u8:
      gf256MulAdd(dst, D[j], gf256Tables(C[o + j]))
    j = j + 1

proc rsShardLengthsMatch(c: RsCodec, D: openArray[ByteSeq], n: int): bool =
  ## c: codec whose shard length every entry must carry.
  ## D: shards to measure.
  ## n: number of leading entries checked.
  var
    i: int = 0
  result = true
  while i < n:
    if D[i].len != c.cfg.shardBytes:
      return false
    i = i + 1

proc encodeRsShards*(c: RsCodec, D: openArray[ByteSeq]): seq[ByteSeq] =
  ## c: codec built for this shard geometry.
  ## D: exactly k data shards, each of the codec's shard length.
  ## Returns m parity shards of the same length.
  var
    i: int = 0
  if D.len != c.cfg.dataShards:
    raise newException(ValueError, "Reed-Solomon data-shard count mismatch")
  if not rsShardLengthsMatch(c, D, D.len):
    raise newException(ValueError, "Reed-Solomon shard lengths must be equal")
  result = newSeq[ByteSeq](c.cfg.parityShards)
  while i < c.cfg.parityShards:
    result[i] = newSeq[uint8](c.cfg.shardBytes)
    rsCombine(result[i], D, c.parity, i * c.cfg.dataShards, c.cfg.dataShards)
    i = i + 1

proc rsSurvivingIndices(present: openArray[bool], k, total: int): seq[int] =
  ## present: arrival flag per shard, data shards first then parity.
  ## k: number of indices to collect.
  ## total: number of shards to scan.
  var
    i: int = 0
  while i < total and result.len < k:
    if present[i]:
      result.add(i)
    i = i + 1

proc rsEncodingRow(c: RsCodec, shard: int, R: var ByteSeq, o: int) =
  ## c: codec holding the parity coefficients.
  ## shard: shard index whose encoding-matrix row is wanted.
  ## R: destination matrix written in place.
  ## o: byte offset of the destination row inside R.
  var
    j: int = 0
    k: int = c.cfg.dataShards
  if shard < k:
    while j < k:
      R[o + j] = 0'u8
      j = j + 1
    R[o + shard] = 1'u8
    return
  while j < k:
    R[o + j] = c.parity[(shard - k) * k + j]
    j = j + 1

proc rsPresentLengthsMatch(c: RsCodec, S: openArray[ByteSeq],
    present: openArray[bool]): bool =
  ## c: codec whose shard length every arrived shard must carry.
  ## S: full shard table; missing slots may be empty.
  ## present: arrival flag per slot.
  var
    i: int = 0
  result = true
  while i < S.len:
    if present[i] and S[i].len != c.cfg.shardBytes:
      return false
    i = i + 1

proc rsMissingCount(present: openArray[bool], first, last: int): int =
  ## present: arrival flag per shard.
  ## first/last: half-open shard range counted.
  var
    i: int = first
  while i < last:
    if not present[i]:
      result = result + 1
    i = i + 1

proc rsRebuildData(c: RsCodec, S: var seq[ByteSeq], G: seq[ByteSeq],
    inverse: ByteSeq, present: openArray[bool], R: var RsRecoverReport) =
  ## c: codec geometry.
  ## S: full shard table mutated in place.
  ## G: the k surviving shards, in the order their rows were taken.
  ## inverse: inverted k-by-k selection matrix.
  ## present: arrival flag per shard.
  ## R: report collecting the rebuilt shard indices.
  var
    i: int = 0
    k: int = c.cfg.dataShards
  while i < k:
    if not present[i]:
      S[i] = newSeq[uint8](c.cfg.shardBytes)
      rsCombine(S[i], G, inverse, i * k, k)
      R.recovered.add(i)
    i = i + 1

proc rsRebuildParity(c: RsCodec, S: var seq[ByteSeq],
    present: openArray[bool], R: var RsRecoverReport) =
  ## c: codec geometry.
  ## S: full shard table whose data shards are already complete.
  ## present: arrival flag per shard.
  ## R: report collecting the rebuilt shard indices.
  var
    i: int = 0
    k: int = c.cfg.dataShards
    D: seq[ByteSeq] = S[0 ..< k]
  while i < c.cfg.parityShards:
    if not present[k + i]:
      S[k + i] = newSeq[uint8](c.cfg.shardBytes)
      rsCombine(S[k + i], D, c.parity, i * k, k)
      R.recovered.add(k + i)
    i = i + 1

proc recoverRsShards*(c: RsCodec, S: var seq[ByteSeq],
    present: openArray[bool]): RsRecoverReport =
  ## c: codec built for this shard geometry.
  ## S: k+m shard slots, data shards first; missing slots are filled in place.
  ## present: arrival flag per slot, in the same order as S.
  ## Recovery needs any k arrived shards and never asks which ones they are.
  var
    k: int = c.cfg.dataShards
    total: int = k + c.cfg.parityShards
    P: seq[int] = @[]
    R: ByteSeq = @[]
    G: seq[ByteSeq] = @[]
    inverse: ByteSeq = @[]
    i: int = 0
  if S.len != total or present.len != total:
    result.err = "Reed-Solomon shard table does not match the codec"
    return
  P = rsSurvivingIndices(present, k, total)
  if P.len < k:
    result.err = "Reed-Solomon needs " & $k & " shards, has " & $P.len
    return
  if not rsPresentLengthsMatch(c, S, present):
    result.err = "Reed-Solomon shard lengths must be equal"
    return
  if rsMissingCount(present, 0, k) > 0:
    R = newSeq[uint8](k * k)
    while i < k:
      rsEncodingRow(c, P[i], R, i * k)
      G.add(S[P[i]])
      i = i + 1
    inverse = rsInvert(R, k)
    if inverse.len == 0:
      result.err = "Reed-Solomon selection matrix is singular"
      return
    rsRebuildData(c, S, G, inverse, present, result)
  rsRebuildParity(c, S, present, result)
  result.ok = true

proc splitRsShards*(A: openArray[uint8], dataShards: int): seq[ByteSeq] =
  ## A: payload bytes cut into equal shards, zero padded at the tail.
  ## dataShards: number of shards, k.
  ## Returns k shards; the caller keeps the original length to trim later.
  var
    n: int = 0
    i: int = 0
    j: int = 0
  if dataShards <= 0:
    raise newException(ValueError, "Reed-Solomon shard count must be positive")
  n = (A.len + dataShards - 1) div dataShards
  if n == 0:
    n = 1
  result = newSeq[ByteSeq](dataShards)
  while i < dataShards:
    result[i] = newSeq[uint8](n)
    j = 0
    while j < n and i * n + j < A.len:
      result[i][j] = A[i * n + j]
      j = j + 1
    i = i + 1

proc joinRsShards*(D: openArray[ByteSeq], totalLen: int): ByteSeq =
  ## D: data shards in order.
  ## totalLen: original payload length used to trim the zero padding.
  ## Returns the rejoined payload.
  var
    i: int = 0
  while i < D.len:
    result.add(D[i])
    i = i + 1
  if totalLen >= 0 and totalLen <= result.len:
    result.setLen(totalLen)
