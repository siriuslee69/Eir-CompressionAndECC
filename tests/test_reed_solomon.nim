## -------------------------------------------------------------
## Reed-Solomon tests <- every k-subset of shards must rebuild
## -------------------------------------------------------------

import std/unittest
import ../src/protocols/level0/types
import ../src/protocols/level1/ecc_reed_solomon

proc rampShard(n: int, seed: uint8): ByteSeq =
  ## n/seed: shard length and starting byte for a deterministic ramp.
  var
    i: int = 0
    t: uint8 = seed
  result = newSeq[uint8](n)
  while i < n:
    result[i] = t
    t = t + 61'u8
    i = i + 1

proc buildShards(k, n: int): seq[ByteSeq] =
  ## k/n: data-shard count and shard length.
  var
    i: int = 0
  result = newSeq[ByteSeq](k)
  while i < k:
    result[i] = rampShard(n, uint8(7 + i * 13))
    i = i + 1

proc fullTable(D, P: seq[ByteSeq]): seq[ByteSeq] =
  ## D/P: data and parity shards concatenated into one slot table.
  result = D & P

proc dropShards(S: var seq[ByteSeq], present: var seq[bool],
    A: openArray[int]) =
  ## S: shard table whose dropped slots are emptied.
  ## present: arrival flags cleared for the same slots.
  ## A: shard indices to drop.
  var
    i: int = 0
  while i < A.len:
    S[A[i]] = @[]
    present[A[i]] = false
    i = i + 1

proc allPresent(n: int): seq[bool] =
  ## n: number of slots marked as arrived.
  result = newSeq[bool](n)
  var
    i: int = 0
  while i < n:
    result[i] = true
    i = i + 1

suite "reed-solomon geometry":
  test "rejects impossible geometry":
    expect ValueError:
      discard initRsCodec(0, 2, 64)
    expect ValueError:
      discard initRsCodec(4, 0, 64)
    expect ValueError:
      discard initRsCodec(4, 2, 0)
    expect ValueError:
      discard initRsCodec(200, 100, 64)

  test "rejects a wrong data-shard count or ragged lengths":
    var
      c: RsCodec = initRsCodec(4, 2, 32)
      D: seq[ByteSeq] = buildShards(4, 32)
    expect ValueError:
      discard encodeRsShards(c, D[0 ..< 3])
    D[2].setLen(31)
    expect ValueError:
      discard encodeRsShards(c, D)

suite "reed-solomon recovery":
  test "any two losses out of 4+2 rebuild exactly":
    var
      c: RsCodec = initRsCodec(4, 2, 96)
      D: seq[ByteSeq] = buildShards(4, 96)
      P: seq[ByteSeq] = encodeRsShards(c, D)
      want: seq[ByteSeq] = fullTable(D, P)
      S: seq[ByteSeq] = @[]
      present: seq[bool] = @[]
      report: RsRecoverReport
      a: int = 0
      b: int = 0
    while a < 6:
      b = a + 1
      while b < 6:
        S = want
        present = allPresent(6)
        dropShards(S, present, [a, b])
        report = recoverRsShards(c, S, present)
        check report.ok
        check report.recovered.len == 2
        check S == want
        b = b + 1
      a = a + 1

  test "losing every parity shard still rebuilds them":
    var
      c: RsCodec = initRsCodec(3, 3, 64)
      D: seq[ByteSeq] = buildShards(3, 64)
      P: seq[ByteSeq] = encodeRsShards(c, D)
      want: seq[ByteSeq] = fullTable(D, P)
      S: seq[ByteSeq] = want
      present: seq[bool] = allPresent(6)
      report: RsRecoverReport
    dropShards(S, present, [3, 4, 5])
    report = recoverRsShards(c, S, present)
    check report.ok
    check S == want

  test "losing every data shard still rebuilds them":
    var
      c: RsCodec = initRsCodec(3, 3, 64)
      D: seq[ByteSeq] = buildShards(3, 64)
      P: seq[ByteSeq] = encodeRsShards(c, D)
      want: seq[ByteSeq] = fullTable(D, P)
      S: seq[ByteSeq] = want
      present: seq[bool] = allPresent(6)
      report: RsRecoverReport
    dropShards(S, present, [0, 1, 2])
    report = recoverRsShards(c, S, present)
    check report.ok
    check S == want

  test "one loss too many is refused, not guessed":
    var
      c: RsCodec = initRsCodec(4, 2, 48)
      D: seq[ByteSeq] = buildShards(4, 48)
      P: seq[ByteSeq] = encodeRsShards(c, D)
      S: seq[ByteSeq] = fullTable(D, P)
      present: seq[bool] = allPresent(6)
      report: RsRecoverReport
    dropShards(S, present, [0, 2, 5])
    report = recoverRsShards(c, S, present)
    check not report.ok
    check report.err.len > 0

  test "nothing lost means nothing rebuilt":
    var
      c: RsCodec = initRsCodec(4, 2, 48)
      D: seq[ByteSeq] = buildShards(4, 48)
      P: seq[ByteSeq] = encodeRsShards(c, D)
      want: seq[ByteSeq] = fullTable(D, P)
      S: seq[ByteSeq] = want
      report: RsRecoverReport = recoverRsShards(c, S, allPresent(6))
    check report.ok
    check report.recovered.len == 0
    check S == want

  test "a wide group survives its full parity budget":
    var
      c: RsCodec = initRsCodec(16, 6, 256)
      D: seq[ByteSeq] = buildShards(16, 256)
      P: seq[ByteSeq] = encodeRsShards(c, D)
      want: seq[ByteSeq] = fullTable(D, P)
      S: seq[ByteSeq] = want
      present: seq[bool] = allPresent(22)
      report: RsRecoverReport
    dropShards(S, present, [1, 4, 5, 9, 17, 20])
    report = recoverRsShards(c, S, present)
    check report.ok
    check S == want

suite "reed-solomon payload split":
  test "split and join round-trip at every length":
    var
      n: int = 0
      A: ByteSeq = @[]
      D: seq[ByteSeq] = @[]
    while n <= 64:
      A = rampShard(n, 3'u8)
      D = splitRsShards(A, 5)
      check D.len == 5
      check joinRsShards(D, n) == A
      n = n + 1

  test "a split payload survives losing shards":
    var
      A: ByteSeq = rampShard(1000, 19'u8)
      D: seq[ByteSeq] = splitRsShards(A, 8)
      c: RsCodec = initRsCodec(8, 3, D[0].len)
      P: seq[ByteSeq] = encodeRsShards(c, D)
      S: seq[ByteSeq] = fullTable(D, P)
      present: seq[bool] = allPresent(11)
      report: RsRecoverReport
    dropShards(S, present, [2, 6, 10])
    report = recoverRsShards(c, S, present)
    check report.ok
    check joinRsShards(S[0 ..< 8], A.len) == A
