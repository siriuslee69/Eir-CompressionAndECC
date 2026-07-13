## ----------------------------------------------------------------------
## HTTP Content Coding <- negotiation and bounded standard-codec boundary
## ----------------------------------------------------------------------

import std/strutils
import ../level0/types

type
  HttpContentCoding* = enum
    hccIdentity,
    hccGzip,
    hccBrotli,
    hccZstd

  HttpDecodeLimits* = object
    maxEncodedBytes*: int
    maxOutputBytes*: int
    maxExpansionRatio*: int

  HttpContentDecodeResult* = object
    ok*: bool
    payload*: ByteSeq
    err*: string

proc defaultHttpDecodeLimits*(): HttpDecodeLimits =
  ## Return conservative reusable limits for one decoded HTTP body.
  result.maxEncodedBytes = 16 * 1024 * 1024
  result.maxOutputBytes = 64 * 1024 * 1024
  result.maxExpansionRatio = 64

proc httpContentCodingName*(c: HttpContentCoding): string =
  ## c: standard HTTP Content-Encoding token.
  case c
  of hccIdentity: result = "identity"
  of hccGzip: result = "gzip"
  of hccBrotli: result = "br"
  of hccZstd: result = "zstd"

proc parseHttpContentCoding*(s: string, c: var HttpContentCoding): bool =
  ## s/c: untrusted Content-Encoding token and parsed coding.
  var t: string = s.strip().toLowerAscii()
  case t
  of "", "identity": c = hccIdentity
  of "gzip", "x-gzip": c = hccGzip
  of "br": c = hccBrotli
  of "zstd": c = hccZstd
  else: return false
  result = true

proc parseQuality(s: string): int =
  ## Parse q-value into 0..1000 without floating-point ambiguity.
  var
    t: string = s.strip()
    whole, frac, digits, i: int = 0
  if t == "0" or t == "0.0" or t == "0.00" or t == "0.000":
    return 0
  if t == "1" or t == "1.0" or t == "1.00" or t == "1.000":
    return 1000
  if not t.startsWith("0."):
    return -1
  i = 2
  while i < t.len and digits < 3:
    if t[i] < '0' or t[i] > '9':
      return -1
    frac = frac * 10 + ord(t[i]) - ord('0')
    digits = digits + 1
    i = i + 1
  if i != t.len or digits == 0:
    return -1
  whole = frac
  while digits < 3:
    whole = whole * 10
    digits = digits + 1
  result = whole

proc acceptedQuality(part: string): tuple[token: string, quality: int] =
  ## Parse one Accept-Encoding list member.
  var
    fields: seq[string] = part.split(';')
    i, q: int = 0
    f: string = ""
  result.quality = 1000
  if fields.len == 0:
    result.quality = -1
    return
  result.token = fields[0].strip().toLowerAscii()
  i = 1
  while i < fields.len:
    f = fields[i].strip().toLowerAscii()
    if f.startsWith("q="):
      q = parseQuality(f[2 .. ^1])
      if q < 0:
        result.quality = -1
        return
      result.quality = q
    i = i + 1

proc chooseHttpContentCoding*(acceptEncoding: string,
    available: openArray[HttpContentCoding]): HttpContentCoding =
  ## Select the highest-quality available standard coding; ties follow server order.
  var
    quality: array[HttpContentCoding, int]
    explicitlySeen: array[HttpContentCoding, bool]
    wildcardQuality: int = -1
    p: tuple[token: string, quality: int]
    c: HttpContentCoding
    best: int = -1
    i: int = 0
  quality[hccIdentity] = 1000
  for part in acceptEncoding.split(','):
    p = acceptedQuality(part)
    if p.quality < 0:
      continue
    if p.token == "*":
      wildcardQuality = p.quality
      continue
    if parseHttpContentCoding(p.token, c):
      quality[c] = p.quality
      explicitlySeen[c] = true
  i = 0
  while i < available.len:
    c = available[i]
    if c != hccIdentity and not explicitlySeen[c]:
      quality[c] = wildcardQuality
    if quality[c] > best:
      best = quality[c]
      result = c
    i = i + 1
  if best <= 0:
    result = hccIdentity

proc validateHttpDecodeSizes*(encodedLen, outputLen: int,
    L: HttpDecodeLimits): string =
  ## encodedLen/outputLen/L: body sizes and absolute/ratio limits.
  if encodedLen < 0 or outputLen < 0:
    return "HTTP content size is invalid"
  if L.maxEncodedBytes < 0 or L.maxOutputBytes < 0 or
      L.maxExpansionRatio < 1:
    return "HTTP decode limits are invalid"
  if encodedLen > L.maxEncodedBytes:
    return "HTTP encoded content exceeds maximum"
  if outputLen > L.maxOutputBytes:
    return "HTTP decoded content exceeds maximum"
  if encodedLen == 0 and outputLen > 0:
    return "HTTP decoded content exceeds expansion ratio"
  if encodedLen > 0 and outputLen > 0 and
      (outputLen - 1) div encodedLen >= L.maxExpansionRatio:
    return "HTTP decoded content exceeds expansion ratio"
  result = ""

proc decodeIdentityHttpContent*(A: openArray[byte],
    L: HttpDecodeLimits = defaultHttpDecodeLimits()): HttpContentDecodeResult =
  ## A/L: authenticated identity-coded HTTP body and resource limits.
  result.err = validateHttpDecodeSizes(A.len, A.len, L)
  if result.err.len > 0:
    return
  result.payload = @A
  result.ok = true

proc standardHttpCodecAvailable*(c: HttpContentCoding): bool =
  ## Report only genuinely standard wire codecs, never Eir private framing.
  result = c == hccIdentity
