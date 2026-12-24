## ---------------------------------------------------------------------
## Deflate Ops <- zlib and raw deflate in plain Nim, no C library
## ---------------------------------------------------------------------
##
## Def. 1 (deflate, RFC 1951): bytes written as a row of blocks. A block is
##   either stored as it is, or a row of symbols: "this byte", or "copy L bytes
##   from D bytes back". Frequent symbols get short codes (Huffman codes).
## Def. 2 (zlib stream, RFC 1950): deflate with two bytes in front and a check
##   sum behind. PNG, git and HTTP's `deflate` use it.
##
##   byte   0        1        2 ...                      last 4
##        ┌────────┬────────┬──────────────────────────┬──────────────────────┐
##        │ 0x78   │ flags  │ deflate blocks           │ Adler-32 of the      │
##        │ method,│ level, │ (bits, lowest bit first) │ unpacked bytes,      │
##        │ window │ check  │                          │ highest byte first   │
##        └────────┴────────┴──────────────────────────┴──────────────────────┘
##
##   zlibPack(bytes)                      -> stream
##   zlibUnpack(stream, maxOut)           -> report.payload, report.consumed
##   deflatePack / deflateUnpack          -> the same without the wrapper
##
## `maxOut` is never optional: a stream of 1 kB can unpack to 1 MB, so whoever
## reads a stranger's stream says how much is acceptable. `consumed` tells where
## the stream ended, because in a git pack the next object starts right there.

import runePragmas
import ../level0/types

const
  windowBytes = 32768
  minMatch = 3
  maxMatch = 258
  maxCodeBits = 15
  fastBits = 10
  fastSize = 1 shl fastBits
  blockTokens = 32768
    ## Symbols collected before one block is written.
  adlerBase = 65521'u32
  adlerRun = 5552
    ## The most bytes that can be summed before a 32-bit sum may overflow.
  lengthBase: array[29, uint16] = [3'u16, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17,
    19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
  lengthExtra: array[29, uint8] = [0'u8, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1,
    2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
  distBase: array[30, uint16] = [1'u16, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65,
    97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193,
    12289, 16385, 24577]
  distExtra: array[30, uint8] = [0'u8, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6,
    6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
  codeOrder: array[19, uint8] = [16'u8, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12,
    3, 13, 2, 14, 1, 15]

type
  InflateReport* = object
    ## ok: the stream was whole. payload: the unpacked bytes.
    ## consumed: how many input bytes the stream took. err: why it was refused.
    ok*: bool
    payload*: ByteSeq
    consumed*: int
    err*: string

  BitSource = object
    ## pos: next byte to load. hold: loaded bits, the next one lowest.
    ## bits: how many of them are real.
    pos: int
    hold: uint64
    bits: int

  HuffTable = object
    ## fast: for the next `fastBits` bits: symbol * 16 + code length; 0 = the
    ## code is longer, look it up by count/symbols.
    fast: array[fastSize, uint16]
    count: array[maxCodeBits + 1, uint16]
    symbols: array[288, uint16]

  Unpacker = object
    src: BitSource
    dst: ByteSeq
    n: int
      ## Bytes of dst that are written.
    maxOut: int
    err: string

  BitSink = object
    dst: ByteSeq
    hold: uint64
    bits: int

  CodeSet = object
    ## One Huffman code: for each symbol its bits (already reversed) and length.
    code: array[288, uint16]
    len: array[288, uint8]

  Matcher = object
    ## head: newest place of each hash. prev: the place before it, by place
    ## modulo the window. Places are stored + 1; 0 means none.
    head: seq[int32]
    prev: seq[int32]
    chain: int
      ## How many earlier places are tried.
    lazy: bool
      ## Look one byte further before a match is taken.
    good: int
      ## A match this long is taken without looking further.

proc makeSlots(): tuple[len: array[256, uint8], dist: array[512, uint8]]
    {.compileTime, role: helper.} =
  ## Which of the 29 length slots a length (minus 3) falls into, and which of
  ## the 30 distance slots a distance does (under 257 directly, above by 128s).
  var
    i: int = 0
    j: int = 0
  while i < 256:
    j = 28
    while int(lengthBase[j]) > i + minMatch:
      j = j - 1
    result.len[i] = uint8(j)
    i = i + 1
  i = 0
  while i < 256:
    j = 29
    while int(distBase[j]) > i + 1:
      j = j - 1
    result.dist[i] = uint8(j)
    j = 29
    while int(distBase[j]) > (i shl 7) + 1:
      j = j - 1
    result.dist[256 + i] = uint8(j)
    i = i + 1

const
  slots = makeSlots()

proc adler32*(A: openArray[byte]): uint32 {.role: math.} =
  ## A: bytes -> the check sum at the end of a zlib stream.
  var
    a: uint32 = 1
    b: uint32 = 0
    i: int = 0
    stop: int = 0
  while i < A.len:
    stop = min(i + adlerRun, A.len)
    while i < stop:
      a = a + uint32(A[i])
      b = b + a
      i = i + 1
    a = a mod adlerBase
    b = b mod adlerBase
  result = (b shl 16) or a

## ------------------------------ unpacking ------------------------------

proc refill(S: var BitSource, A: openArray[byte]) {.role: dataFetcher, inline.} =
  ## Loads whole bytes until at least 56 bits are held or the input ends. Eight
  ## bytes are read at once where they are there; bits above `bits` may then be
  ## set already, and are written again with the same value next time.
  var
    w: uint64 = 0
    n: int = 0
  if S.bits <= 56 and S.pos + 8 <= A.len and cpuEndian == littleEndian:
    copyMem(addr w, unsafeAddr A[S.pos], 8)
    n = (63 - S.bits) shr 3
    S.hold = S.hold or (w shl S.bits)
    S.pos = S.pos + n
    S.bits = S.bits + n * 8
    return
  while S.bits <= 56 and S.pos < A.len:
    S.hold = S.hold or (uint64(A[S.pos]) shl S.bits)
    S.pos = S.pos + 1
    S.bits = S.bits + 8

proc drop(S: var BitSource, n: int) {.role: helper, inline.} =
  S.hold = S.hold shr n
  S.bits = S.bits - n

proc take(U: var Unpacker, A: openArray[byte], n: int): int {.role: parser, inline.} =
  ## The next n bits (16 at most) as a number. Sets err when the input has ended.
  if U.src.bits < n:
    refill(U.src, A)
  if U.src.bits < n:
    U.err = "the stream ends too early"
    return 0
  result = int(U.src.hold and ((1'u64 shl n) - 1))
  drop(U.src, n)

proc reverseBits(v, n: int): int {.role: math.} =
  ## v: a code of n bits -> the same bits in the other order.
  var i: int = 0
  while i < n:
    result = (result shl 1) or ((v shr i) and 1)
    i = i + 1

proc fillFast(H: var HuffTable, sym, code, n: int) {.role: truthBuilder.} =
  ## Every index of the fast table whose low n bits are this code gets it.
  var
    i: int = reverseBits(code, n)
  while i < fastSize:
    H.fast[i] = uint16((sym shl 4) or n)
    i = i + (1 shl n)

proc buildTable(H: var HuffTable, L: openArray[uint8]): bool {.role: truthBuilder.} =
  ## L: the code length of each symbol -> the table. False when the lengths
  ## cannot be a code (too many short ones, or a gap).
  var
    offs, next: array[maxCodeBits + 2, int]
    left: int = 1
    code: int = 0
    used: int = 0
    n: int = 0
    i: int = 0
  zeroMem(addr H, sizeof(H))
  while i < L.len:
    H.count[int(L[i])] = H.count[int(L[i])] + 1
    i = i + 1
  used = L.len - int(H.count[0])
  H.count[0] = 0
  i = 1
  while i <= maxCodeBits:
    left = left * 2 - int(H.count[i])
    if left < 0:
      return false
    code = (code + int(H.count[i - 1])) shl 1
    next[i] = code
    offs[i + 1] = offs[i] + int(H.count[i])
    i = i + 1
  if left > 0 and used > 1:
    return false
  i = 0
  while i < L.len:
    n = int(L[i])
    if n > 0:
      H.symbols[offs[n]] = uint16(i)
      offs[n] = offs[n] + 1
      if n <= fastBits:
        fillFast(H, i, next[n], n)
      next[n] = next[n] + 1
    i = i + 1
  result = true

proc slowSymbol(U: var Unpacker, H: HuffTable): int {.role: parser.} =
  ## A code longer than the fast table: walked bit by bit.
  var
    code: int = 0
    first: int = 0
    index: int = 0
    n: int = 1
    c: int = 0
    hold: uint64 = U.src.hold
  while n <= maxCodeBits:
    code = code or int(hold and 1)
    hold = hold shr 1
    c = int(H.count[n])
    if code - c < first:
      if n > U.src.bits:
        break
      drop(U.src, n)
      return int(H.symbols[index + (code - first)])
    index = index + c
    first = (first + c) shl 1
    code = code shl 1
    n = n + 1
  U.err = "the stream holds a code that does not exist, or ends too early"
  result = -1

proc nextSymbol(U: var Unpacker, H: HuffTable): int {.role: parser, inline.} =
  ## The next symbol, or -1 with err set. The caller has refilled.
  var
    e: int = int(H.fast[int(U.src.hold and uint64(fastSize - 1))])
  if e != 0 and (e and 15) <= U.src.bits:
    drop(U.src, e and 15)
    return e shr 4
  result = slowSymbol(U, H)

proc makeRoom(U: var Unpacker, n: int): bool {.role: sanitizer, inline.} =
  ## n: bytes about to be written -> false when that passes maxOut.
  var
    want: int = U.n + n
  if want <= U.dst.len:
    return true
  if want > U.maxOut:
    U.err = "the stream unpacks to more than " & $U.maxOut & " bytes"
    return false
  want = max(want, min(U.maxOut, max(256, U.dst.len * 2)))
  U.dst.setLen(want)
  result = true

proc copyBack(U: var Unpacker, dist, n: int) {.role: dataWriter, inline.} =
  ## n bytes from `dist` back. Room and distance are checked. Overlap is meant:
  ## distance 1 repeats one byte n times.
  var
    i: int = 0
    o: int = U.n
  if dist >= n:
    copyMem(addr U.dst[o], addr U.dst[o - dist], n)
  else:
    while i < n:
      U.dst[o + i] = U.dst[o + i - dist]
      i = i + 1
  U.n = o + n

proc copyMatch(U: var Unpacker, A: openArray[byte], D: HuffTable, sym: int): bool
    {.role: actor, inline.} =
  ## sym: a length symbol (257 and later) -> the match, copied.
  var
    n: int = sym - 257
    d: int = 0
    dist: int = 0
  if n > 28:
    U.err = "the stream holds a length that does not exist"
    return false
  n = int(lengthBase[n]) + take(U, A, int(lengthExtra[n]))
  refill(U.src, A)
  d = nextSymbol(U, D)
  if d < 0 or d > 29:
    U.err = "the stream holds a distance that does not exist, or ends too early"
    return false
  dist = int(distBase[d]) + take(U, A, int(distExtra[d]))
  if U.err.len > 0:
    return false
  if dist > U.n:
    U.err = "the stream copies from before its beginning"
    return false
  if not makeRoom(U, n):
    return false
  copyBack(U, dist, n)
  result = true

proc readSymbols(U: var Unpacker, A: openArray[byte], L, D: HuffTable): bool
    {.role: actor.} =
  ## One coded block, up to its end symbol 256.
  var
    sym: int = 0
  while true:
    if U.src.bits < 48:
      refill(U.src, A)
    sym = nextSymbol(U, L)
    if sym == 256:
      return true
    if sym < 0:
      return false
    if sym < 256:
      if U.n >= U.dst.len and not makeRoom(U, 1):
        return false
      U.dst[U.n] = byte(sym)
      U.n = U.n + 1
    elif not copyMatch(U, A, D, sym):
      return false

proc readStored(U: var Unpacker, A: openArray[byte]): bool {.role: actor.} =
  ## A stored block: to the next whole byte, length, length again inverted, bytes.
  var
    n: int = 0
    m: int = 0
  drop(U.src, U.src.bits and 7)
  U.src.pos = U.src.pos - U.src.bits div 8
  U.src.hold = 0
  U.src.bits = 0
  if A.len - U.src.pos < 4:
    U.err = "the stream ends too early"
    return false
  n = int(A[U.src.pos]) or (int(A[U.src.pos + 1]) shl 8)
  m = int(A[U.src.pos + 2]) or (int(A[U.src.pos + 3]) shl 8)
  U.src.pos = U.src.pos + 4
  if n != (m xor 0xffff):
    U.err = "a stored block's two lengths disagree"
    return false
  if A.len - U.src.pos < n:
    U.err = "the stream ends too early"
    return false
  if not makeRoom(U, n):
    return false
  if n > 0:
    copyMem(addr U.dst[U.n], unsafeAddr A[U.src.pos], n)
  U.n = U.n + n
  U.src.pos = U.src.pos + n
  result = true

proc fixedLengths(): array[288, uint8] {.compileTime, role: helper.} =
  ## The code lengths of a block of kind 1, given by the standard.
  var i: int = 0
  while i < 288:
    result[i] = (if i < 144: 8'u8 elif i < 256: 9'u8 elif i < 280: 7'u8 else: 8'u8)
    i = i + 1

const
  fixedLen = fixedLengths()

proc repeatLength(U: var Unpacker, A: openArray[byte], sym, i: int,
    L: openArray[uint8]): tuple[v: uint8, times: int] {.role: parser.} =
  ## sym: one symbol of the length list -> which length, how often.
  case sym
  of 16:
    if i == 0:
      U.err = "the code lengths repeat before the first one"
      return
    result = (L[i - 1], 3 + take(U, A, 2))
  of 17: result = (0'u8, 3 + take(U, A, 3))
  of 18: result = (0'u8, 11 + take(U, A, 7))
  else: result = (uint8(max(sym, 0)), 1)

proc readLengths(U: var Unpacker, A: openArray[byte], C: HuffTable, n: int,
    L: var array[320, uint8]): bool {.role: parser.} =
  ## The n code lengths of a block that brings its own codes.
  var
    i: int = 0
    r: tuple[v: uint8, times: int] = (0'u8, 0)
  while i < n:
    refill(U.src, A)
    r = repeatLength(U, A, nextSymbol(U, C), i, L)
    if U.err.len > 0:
      return false
    if i + r.times > n:
      U.err = "the code lengths run past their count"
      return false
    while r.times > 0:
      L[i] = r.v
      i = i + 1
      r.times = r.times - 1
  result = true

proc readTables(U: var Unpacker, A: openArray[byte], L, D: var HuffTable): bool
    {.role: truthBuilder.} =
  ## The head of a block that brings its own codes.
  var
    nl: int = take(U, A, 5) + 257
    nd: int = take(U, A, 5) + 1
    nc: int = take(U, A, 4) + 4
    C: array[19, uint8]
    all: array[320, uint8]
    i: int = 0
  if U.err.len == 0 and (nl > 286 or nd > 30):
    U.err = "the block announces too many codes"
  while i < nc:
    C[int(codeOrder[i])] = uint8(take(U, A, 3))
    i = i + 1
  if U.err.len > 0:
    return false
  if not buildTable(L, C) or not readLengths(U, A, L, nl + nd, all):
    U.err = (if U.err.len > 0: U.err else: "the block's codes do not fit together")
    return false
  if all[256] == 0 or not buildTable(L, all.toOpenArray(0, nl - 1)) or
      not buildTable(D, all.toOpenArray(nl, nl + nd - 1)):
    U.err = "the block's codes do not fit together"
    return false
  result = true

proc readBlock(U: var Unpacker, A: openArray[byte], L, D: var HuffTable): bool
    {.role: orchestrator.} =
  ## One block of any of the three kinds.
  var
    five: array[30, uint8]
    i: int = 0
  case take(U, A, 2)
  of 0:
    result = U.err.len == 0 and readStored(U, A)
  of 1:
    while i < 30:
      five[i] = 5
      i = i + 1
    discard buildTable(L, fixedLen)
    discard buildTable(D, five)
    # 30 of the 32 distance codes exist; the table has a gap, and that is right
    i = 0
    while i < 30:
      fillFast(D, i, i, 5)
      i = i + 1
    result = readSymbols(U, A, L, D)
  of 2:
    result = readTables(U, A, L, D) and readSymbols(U, A, L, D)
  else:
    U.err = "the stream holds a block of a kind that does not exist"

proc unpackBlocks(U: var Unpacker, A: openArray[byte]): bool {.role: orchestrator.} =
  ## All blocks up to the one marked last; pos then stands behind them.
  var
    L, D: HuffTable
    last: bool = false
  while not last:
    last = take(U, A, 1) == 1
    if U.err.len > 0 or not readBlock(U, A, L, D):
      return false
  U.src.pos = U.src.pos - U.src.bits div 8
  result = true

proc startUnpacker(maxOut, sizeHint, pos: int): Unpacker {.role: helper.} =
  result.maxOut = max(0, maxOut)
  result.src.pos = pos
  result.dst = newSeqUninit[byte](max(0, min(sizeHint, result.maxOut)))

proc deflateUnpack*(A: openArray[byte], maxOut: int, sizeHint: int = 0): InflateReport
    {.role: sanitizer, input: thirdParty.} =
  ## A: raw deflate blocks. maxOut: the most bytes accepted. sizeHint: the
  ## expected size, when it is known (saves growing).
  var
    U: Unpacker = startUnpacker(maxOut, sizeHint, 0)
  if not unpackBlocks(U, A):
    result.err = U.err
    return
  U.dst.setLen(U.n)
  result = InflateReport(ok: true, payload: move(U.dst), consumed: U.src.pos, err: "")

proc zlibHeadProblem(A: openArray[byte]): string {.role: sanitizer.} =
  ## What is wrong with the first two bytes, "" when nothing.
  if A.len < 6:
    return "the stream is too short to be zlib"
  if (A[0] and 15) != 8 or (A[0] shr 4) > 7 or
      (int(A[0]) * 256 + int(A[1])) mod 31 != 0:
    return "the stream does not begin like zlib"
  if (A[1] and 32) != 0:
    return "the stream asks for a preset dictionary"

proc zlibUnpack*(A: openArray[byte], maxOut: int, sizeHint: int = 0): InflateReport
    {.role: sanitizer, input: thirdParty.} =
  ## A: a zlib stream, possibly followed by other bytes. maxOut/sizeHint: as above.
  var
    U: Unpacker = startUnpacker(maxOut, sizeHint, 2)
    want: uint32 = 0
    p: int = 0
  result.err = zlibHeadProblem(A)
  if result.err.len > 0:
    return
  if not unpackBlocks(U, A):
    result.err = U.err
    return
  p = U.src.pos
  if A.len - p < 4:
    result.err = "the stream ends before its check sum"
    return
  want = (uint32(A[p]) shl 24) or (uint32(A[p + 1]) shl 16) or
    (uint32(A[p + 2]) shl 8) or uint32(A[p + 3])
  U.dst.setLen(U.n)
  if adler32(U.dst) != want:
    result.err = "the check sum does not match: the bytes are damaged"
    return
  result = InflateReport(ok: true, payload: move(U.dst), consumed: p + 4, err: "")

## ------------------------------- packing -------------------------------

proc put(S: var BitSink, v: uint64, n: int) {.role: dataWriter, inline.} =
  ## The low n bits of v, lowest first.
  S.hold = S.hold or (v shl S.bits)
  S.bits = S.bits + n
  while S.bits >= 8:
    S.dst.add(byte(S.hold and 255))
    S.hold = S.hold shr 8
    S.bits = S.bits - 8

proc padByte(S: var BitSink) {.role: dataWriter.} =
  ## Zero bits up to the next whole byte.
  if S.bits > 0:
    put(S, 0, 8 - S.bits)

proc siftDown(H: var seq[int], W: seq[int], start: int) {.role: helper.} =
  ## Keeps the lightest node on top of the heap H.
  var
    i: int = start
    c: int = 0
    t: int = 0
  while i * 2 + 1 < H.len:
    c = i * 2 + 1
    if c + 1 < H.len and W[H[c + 1]] < W[H[c]]:
      c = c + 1
    if W[H[i]] <= W[H[c]]:
      return
    t = H[i]
    H[i] = H[c]
    H[c] = t
    i = c

proc popLightest(H: var seq[int], W: seq[int]): int {.role: helper.} =
  result = H[0]
  H[0] = H[^1]
  H.setLen(H.len - 1)
  siftDown(H, W, 0)

proc pushNode(H: var seq[int], W: seq[int], node: int) {.role: helper.} =
  var
    i: int = H.len
    t: int = 0
  H.add(node)
  while i > 0 and W[H[(i - 1) div 2]] > W[H[i]]:
    t = H[i]
    H[i] = H[(i - 1) div 2]
    H[(i - 1) div 2] = t
    i = (i - 1) div 2

proc rawLengths(F: openArray[int], most: int, C: var array[33, int]): seq[int]
    {.role: math.} =
  ## F: how often each symbol occurs -> the symbols that occur, rarest first,
  ## and in C how many codes of each length there shall be (`most` at most).
  var
    W: seq[int] = @F
    H, parent, depth: seq[int] = @[]
    a, b, i, n: int = 0
    kraft: int = 0
  while i < F.len:
    if F[i] > 0:
      pushNode(H, W, i)
    i = i + 1
  n = H.len
  parent = newSeq[int](F.len + n)
  while H.len > 1:
    a = popLightest(H, W)
    b = popLightest(H, W)
    if a < F.len: result.add(a)
    if b < F.len: result.add(b)
    parent[a] = W.len
    parent[b] = W.len
    W.add(W[a] + W[b])
    pushNode(H, W, W.len - 1)
  depth = newSeq[int](W.len)
  i = W.len - 2
  while i >= 0:
    if parent[i] > 0:
      depth[i] = depth[parent[i]] + 1
    if i < F.len and F[i] > 0:
      C[min(depth[i], most)] = C[min(depth[i], most)] + 1
    i = i - 1
  # codes cut to `most` bits take too much room: one longer code is split off
  # from a shorter one until everything fits again
  i = 1
  while i <= most:
    kraft = kraft + (C[i] shl (most - i))
    i = i + 1
  while kraft > (1 shl most):
    C[most] = C[most] - 1
    i = most - 1
    while C[i] == 0:
      i = i - 1
    C[i] = C[i] - 1
    C[i + 1] = C[i + 1] + 2
    kraft = kraft - 1

proc assignCodes(S: var CodeSet, n: int) {.role: truthBuilder.} =
  ## Lengths -> the codes the standard prescribes for them, bits reversed.
  var
    next: array[maxCodeBits + 2, int]
    count: array[maxCodeBits + 1, int]
    i: int = 0
    k: int = 0
  while i < n:
    count[int(S.len[i])] = count[int(S.len[i])] + 1
    i = i + 1
  count[0] = 0
  i = 1
  while i <= maxCodeBits:
    next[i] = (next[i - 1] + count[i - 1]) shl 1
    i = i + 1
  i = 0
  while i < n:
    k = int(S.len[i])
    if k > 0:
      S.code[i] = uint16(reverseBits(next[k], k))
      next[k] = next[k] + 1
    i = i + 1

proc buildCodes(F: openArray[int], most: int): CodeSet {.role: truthBuilder.} =
  ## F: how often each symbol occurs. most: the longest code allowed.
  var
    C: array[33, int]
    R: seq[int] = @[]
    G: seq[int] = @F
    i: int = 0
    n: int = most
    used: int = 0
  while i < F.len:
    used = used + ord(F[i] > 0)
    i = i + 1
  # one lone symbol still needs a code of one bit, and a partner to be complete
  i = 0
  while used < 2:
    if G[i] == 0:
      G[i] = 1
      used = used + 1
    i = i + 1
  R = rawLengths(G, most, C)
  i = 0
  while i < R.len:
    while C[n] == 0:
      n = n - 1
    result.len[R[i]] = uint8(n)
    C[n] = C[n] - 1
    i = i + 1
  assignCodes(result, F.len)

proc hashAt(A: openArray[byte], i: int): int {.role: math, inline.} =
  ## Three bytes at place i -> a place in the head table.
  result = int(((uint32(A[i]) or (uint32(A[i + 1]) shl 8) or
    (uint32(A[i + 2]) shl 16)) * 0x9E3779B1'u32) shr 17)

proc remember(M: var Matcher, A: openArray[byte], i: int) {.role: memory, inline.} =
  ## Place i becomes the newest of its hash.
  var h: int = 0
  if i + minMatch <= A.len:
    h = hashAt(A, i)
    M.prev[i and (windowBytes - 1)] = M.head[h]
    M.head[h] = int32(i + 1)

proc sameBytes(A: openArray[byte], a, b, most: int): int {.role: math, inline.} =
  ## How many bytes from a and from b are equal, `most` at most.
  var
    x, y: uint64 = 0
  while result + 8 <= most:
    copyMem(addr x, unsafeAddr A[a + result], 8)
    copyMem(addr y, unsafeAddr A[b + result], 8)
    if x != y:
      break
    result = result + 8
  while result < most and A[a + result] == A[b + result]:
    result = result + 1

proc findMatch(M: Matcher, A: openArray[byte], i, atLeast: int):
    tuple[n, dist: int] {.role: parser.} =
  ## The longest earlier match of place i that is longer than atLeast; n = 0 if none.
  var
    most: int = min(maxMatch, A.len - i)
    best: int = max(atLeast, minMatch - 1)
    p: int = 0
    tries: int = M.chain
    n: int = 0
  if most <= best:
    return
  p = int(M.head[hashAt(A, i)]) - 1
  while p >= 0 and i - p <= windowBytes and tries > 0:
    if A[p + best] == A[i + best]:
      n = sameBytes(A, p, i, most)
      if n > best:
        best = n
        result = (n, i - p)
      if n >= most or n >= M.good:
        return
    n = int(M.prev[p and (windowBytes - 1)]) - 1
    if n >= p:
      return
    p = n
    tries = tries - 1

proc distSlot(d: int): int {.role: math, inline.} =
  ## A distance (1 ..) -> its slot.
  if d <= 256:
    result = int(slots.dist[d - 1])
  else:
    result = int(slots.dist[256 + ((d - 1) shr 7)])

proc writeStored(S: var BitSink, A: openArray[byte], last: bool) {.role: dataWriter.} =
  ## A as stored blocks of 65535 bytes at most.
  var
    o: int = 0
    n: int = 0
    done: bool = false
  while not done:
    n = min(65535, A.len - o)
    done = o + n >= A.len
    put(S, uint64(ord(last and done)), 3)
    padByte(S)
    put(S, uint64(n) or (uint64(n xor 0xffff) shl 16), 32)
    if n > 0:
      S.dst.add(A.toOpenArray(o, o + n - 1))
    o = o + n

proc packLengths(L: openArray[uint8]): seq[tuple[sym, extra, bits: int]]
    {.role: parser.} =
  ## A list of code lengths, runs folded (symbols 16, 17, 18).
  var
    i: int = 0
    run: int = 0
    n: int = 0
  while i < L.len:
    run = 1
    while i + run < L.len and L[i + run] == L[i]:
      run = run + 1
    i = i + run
    if L[i - 1] != 0:
      result.add((int(L[i - 1]), 0, 0))
      run = run - 1
    while run >= 3:
      if L[i - 1] != 0:
        n = min(run, 6)
        result.add((16, n - 3, 2))
      elif run <= 10:
        n = run
        result.add((17, n - 3, 3))
      else:
        n = min(run, 138)
        result.add((18, n - 11, 7))
      run = run - n
    while run > 0:
      result.add((int(L[i - 1]), 0, 0))
      run = run - 1

proc bodyBits(F: openArray[int], S: CodeSet, extra: openArray[uint8],
    first: int): int {.role: math.} =
  ## How many bits the symbols F take when coded with S.
  var i: int = 0
  while i < F.len:
    result = result + F[i] * int(S.len[i])
    if i >= first and i - first < extra.len:
      result = result + F[i] * int(extra[i - first])
    i = i + 1

proc writeTokens(S: var BitSink, T: openArray[uint32], L, D: CodeSet)
    {.role: dataWriter.} =
  ## T: tokens (a byte, or length - 3 shl 16 or distance) and the end symbol.
  var
    i, n, d, k: int = 0
  while i < T.len:
    d = int(T[i] and 0xffff)
    n = int(T[i] shr 16)
    if d == 0:
      put(S, uint64(L.code[n]), int(L.len[n]))
    else:
      k = int(slots.len[n])
      put(S, uint64(L.code[257 + k]), int(L.len[257 + k]))
      put(S, uint64(n + minMatch - int(lengthBase[k])), int(lengthExtra[k]))
      k = distSlot(d)
      put(S, uint64(D.code[k]), int(D.len[k]))
      put(S, uint64(d - int(distBase[k])), int(distExtra[k]))
    i = i + 1
  put(S, uint64(L.code[256]), int(L.len[256]))

proc usedLen(S: CodeSet, most, least: int): int {.role: helper.} =
  ## How many symbols must be described: up to the last one with a code.
  result = most
  while result > least and S.len[result - 1] == 0:
    result = result - 1

proc fixedCodes(): tuple[l, d: CodeSet] {.role: helper.} =
  var i: int = 0
  while i < 288:
    result.l.len[i] = fixedLen[i]
    i = i + 1
  i = 0
  while i < 32:
    result.d.len[i] = 5
    i = i + 1
  assignCodes(result.l, 288)
  assignCodes(result.d, 32)

proc writeBlock(S: var BitSink, T: openArray[uint32], A: openArray[byte], last: bool)
    {.role: orchestrator.} =
  ## T: the tokens that stand for the bytes A -> the shortest of the three kinds.
  var
    FL: array[286, int]
    FD: array[30, int]
    FC: array[19, int]
    L, D, C: CodeSet
    fixed: tuple[l, d: CodeSet] = fixedCodes()
    runs: seq[tuple[sym, extra, bits: int]] = @[]
    all: seq[uint8] = @[]
    i, nl, nd, nc, own, plain: int = 0
  FL[256] = 1
  while i < T.len:
    if (T[i] and 0xffff) == 0:
      FL[int(T[i] shr 16)] = FL[int(T[i] shr 16)] + 1
    else:
      nl = 257 + int(slots.len[int(T[i] shr 16)])
      nd = distSlot(int(T[i] and 0xffff))
      FL[nl] = FL[nl] + 1
      FD[nd] = FD[nd] + 1
    i = i + 1
  L = buildCodes(FL, 15)
  D = buildCodes(FD, 15)
  nl = usedLen(L, 286, 257)
  nd = usedLen(D, 30, 1)
  all.add(L.len.toOpenArray(0, nl - 1))
  all.add(D.len.toOpenArray(0, nd - 1))
  runs = packLengths(all)
  for r in runs:
    FC[r.sym] = FC[r.sym] + 1
    own = own + r.bits
  C = buildCodes(FC, 7)
  nc = 19
  while nc > 4 and C.len[int(codeOrder[nc - 1])] == 0:
    nc = nc - 1
  own = own + 17 + nc * 3 + bodyBits(FC, C, lengthExtra, FC.len) +
    bodyBits(FL, L, lengthExtra, 257) + bodyBits(FD, D, distExtra, 0)
  plain = 3 + bodyBits(FL, fixed.l, lengthExtra, 257) + bodyBits(FD, fixed.d, distExtra, 0)
  if (A.len + 5) * 8 < min(own, plain):
    writeStored(S, A, last)
    return
  if plain <= own:
    put(S, uint64(ord(last)) or 2, 3)
    writeTokens(S, T, fixed.l, fixed.d)
    return
  put(S, uint64(ord(last)) or 4, 3)
  put(S, uint64(nl - 257) or (uint64(nd - 1) shl 5) or (uint64(nc - 4) shl 10), 14)
  i = 0
  while i < nc:
    put(S, uint64(C.len[int(codeOrder[i])]), 3)
    i = i + 1
  for r in runs:
    put(S, uint64(C.code[r.sym]), int(C.len[r.sym]))
    put(S, uint64(r.extra), r.bits)
  writeTokens(S, T, L, D)

proc matcherFor(level: int): Matcher {.role: configurator.} =
  ## level: 1 (quick) .. 9 (small).
  const
    chains: array[10, int] = [0, 4, 8, 16, 24, 32, 64, 128, 512, 2048]
  result.chain = chains[max(1, min(level, 9))]
  result.lazy = level >= 4
  result.good = (if level >= 8: maxMatch else: 8 * max(level, 1) + 16)
  result.head = newSeq[int32](windowBytes)
  result.prev = newSeqUninit[int32](windowBytes)

proc packBlocks(S: var BitSink, A: openArray[byte], level: int) {.role: orchestrator.} =
  ## A -> blocks, the last one marked.
  var
    M: Matcher = matcherFor(level)
    T: seq[uint32] = newSeqOfCap[uint32](min(blockTokens, A.len + 1))
    m, m2: tuple[n, dist: int] = (0, 0)
    i, start, stop: int = 0
  while i < A.len:
    m = findMatch(M, A, i, 0)
    remember(M, A, i)
    if M.lazy and m.n > 0 and m.n < M.good and i + 1 < A.len:
      m2 = findMatch(M, A, i + 1, m.n)
      if m2.n > m.n:
        m.n = 0
    if m.n == 0:
      T.add(uint32(A[i]) shl 16)
      i = i + 1
    else:
      T.add((uint32(m.n - minMatch) shl 16) or uint32(m.dist))
      stop = i + m.n
      i = i + 1
      while i < stop:
        remember(M, A, i)
        i = i + 1
    if T.len >= blockTokens and i < A.len:
      writeBlock(S, T, A.toOpenArray(start, i - 1), false)
      T.setLen(0)
      start = i
  writeBlock(S, T, A.toOpenArray(start, A.len - 1), true)
  padByte(S)

proc deflatePack*(A: openArray[byte], level: int = 6): ByteSeq {.role: math.} =
  ## A: bytes. level: 0 stores, 1 is quick, 9 is small -> raw deflate blocks.
  var
    S: BitSink = BitSink(dst: newSeqOfCap[byte](A.len div 2 + 16), hold: 0, bits: 0)
  if level <= 0:
    writeStored(S, A, true)
  else:
    packBlocks(S, A, level)
  result = move(S.dst)

proc zlibPack*(A: openArray[byte], level: int = 6): ByteSeq {.role: math.} =
  ## A/level: as above -> a zlib stream.
  var
    S: BitSink = BitSink(dst: newSeqOfCap[byte](A.len div 2 + 16), hold: 0, bits: 0)
    sum: uint32 = adler32(A)
  S.dst.add([0x78'u8, (if level <= 1: 0x01'u8 elif level < 6: 0x5e'u8
    elif level == 6: 0x9c'u8 else: 0xda'u8)])
  if level <= 0:
    writeStored(S, A, true)
  else:
    packBlocks(S, A, level)
  S.dst.add([byte(sum shr 24), byte((sum shr 16) and 255), byte((sum shr 8) and 255),
    byte(sum and 255)])
  result = move(S.dst)
