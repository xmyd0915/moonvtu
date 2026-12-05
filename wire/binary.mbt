///|
/// The encoded cursor may stop inside a quartet. Carrying its remaining bytes
/// lets header and data share one base64 stream or use separately padded ones.
priv struct BlockReader {
  source : Bytes
  encoded : Bool
  mut pos : Int32
  mut bits : Int32
  mut pending : Int32
}

///|
fn BlockReader::symbol(self : BlockReader) -> Int32 raise {
  while self.pos < self.source.length() {
    let c = self.source[self.pos].to_int()
    self.pos += 1
    match c {
      'A'..<='Z' => return c - 'A'
      'a'..<='z' => return c - 'a' + 26
      '0'..<='9' => return c - '0' + 52
      '+' => return 62
      '/' => return 63
      '=' => return -1
      ' ' | '\t' | '\r' | '\n' => continue
      _ => raise Failure("Invalid character in VTU base64")
    }
  }
  raise Failure("Truncated VTU base64 quartet")
}

///|
fn BlockReader::next_byte(self : BlockReader) -> Byte raise {
  if self.pending == 0 {
    let a = self.symbol()
    let b = self.symbol()
    let c = self.symbol()
    let d = self.symbol()
    guard a >= 0 && b >= 0 else { raise Failure("Invalid VTU base64 padding") }
    if c < 0 {
      guard d < 0 && (b & 15) == 0 else {
        raise Failure("Invalid VTU base64 padding")
      }
      self.bits = (a << 2) | (b >> 4)
      self.pending = 1
    } else if d < 0 {
      guard (c & 3) == 0 else { raise Failure("Invalid VTU base64 padding") }
      self.bits = (a << 10) | (b << 4) | (c >> 2)
      self.pending = 2
    } else {
      self.bits = (a << 18) | (b << 12) | (c << 6) | d
      self.pending = 3
    }
  }
  self.pending -= 1
  (self.bits >> (8 * self.pending)).to_byte()
}

///|
fn BlockReader::take(self : BlockReader, n : Int32) -> BytesView raise {
  // A byte of encoded input can produce at most one byte of output.
  guard n - self.pending <= self.source.length() - self.pos else {
    raise Failure("Truncated VTU binary array")
  }
  if self.encoded {
    let bytes = Bytes::makei(n, _ => self.next_byte())
    bytes[:]
  } else {
    let start = self.pos
    self.pos += n
    self.source[start:self.pos]
  }
}

///|
fn BlockReader::word(
  self : BlockReader,
  width : Int32,
  big_endian : Bool,
) -> Int32 raise {
  let bytes = self.take(width)
  let mut value = 0UL
  for i in 0..<width {
    let j = if big_endian { i } else { width - 1 - i }
    value = (value << 8) | bytes[j].to_uint64()
  }
  guard value <= 0x7fffffffUL else {
    raise Failure("VTU header exceeds addressable size")
  }
  value.to_int()
}

///|
const MAX_ARRAY_BYTES = 268435456

///|
/// Read one array at a physical offset measured from the appended underscore
/// (or zero for inline data). Stop before the next array in the same source.
/// Pass exact=true for isolated inline data to reject trailing bytes. Base64
/// permits XML whitespace after its last complete quartet.
/// Each decoded array is limited to 256 MiB and at most 1,048,576 blocks.
pub fn decode_block(
  source : Bytes,
  offset : Int32,
  base64_encoded : Bool,
  compressed : Bool,
  header64 : Bool,
  big_endian : Bool,
  exact~ : Bool = false,
) -> Bytes raise {
  guard offset >= 0 && offset <= source.length() else {
    raise Failure("Invalid VTU data offset")
  }
  let reader : BlockReader = {
    source,
    encoded: base64_encoded,
    pos: offset,
    bits: 0,
    pending: 0,
  }
  let width = if header64 { 8 } else { 4 }
  let result = reader.decode_payload(compressed, width, big_endian)
  if exact {
    if base64_encoded {
      while reader.pos < source.length() &&
            source[reader.pos] is (b' ' | b'\t' | b'\r' | b'\n') {
        reader.pos += 1
      }
    }
    guard reader.pending == 0 && reader.pos == source.length() else {
      raise Failure("Trailing data in VTU binary array")
    }
  }
  result
}

///|
fn BlockReader::decode_payload(
  reader : BlockReader,
  compressed : Bool,
  width : Int32,
  big_endian : Bool,
) -> Bytes raise {
  let first = reader.word(width, big_endian)
  if !compressed {
    guard first <= MAX_ARRAY_BYTES else {
      raise Failure("VTU array exceeds 256 MiB")
    }
    return reader.take(first).to_owned()
  }
  let count = first
  let block_size = reader.word(width, big_endian)
  let last = reader.word(width, big_endian)
  guard last <= block_size else {
    raise Failure("Invalid final VTU block size")
  }
  if count == 0 {
    // VTK writes zero here; meshio writes its nominal block size.
    guard last == 0 || last == block_size else {
      raise Failure("Invalid empty VTU array")
    }
    return b""
  }
  guard count <= 1048576 && (block_size > 0 || count == 1) else {
    raise Failure("Invalid VTU compressed block count or size")
  }
  let final_size = if last == 0 { block_size } else { last }
  let total = (count - 1).to_int64() * block_size.to_int64() +
    final_size.to_int64()
  guard total <= MAX_ARRAY_BYTES.to_int64() else {
    raise Failure("VTU array exceeds 256 MiB")
  }
  let sizes = []
  for _ in 0..<count {
    let size = reader.word(width, big_endian)
    guard size > 0 && size <= MAX_ARRAY_BYTES else {
      raise Failure("Invalid compressed VTU block size")
    }
    sizes.push(size)
  }
  let output = @buffer.Buffer()
  for i, size in sizes {
    let expected = if i + 1 == count { final_size } else { block_size }
    let block = @zlib.decompress(reader.take(size), max_output_bytes=expected)
    guard block.length() == expected else {
      raise Failure("VTU block length disagrees with its header")
    }
    if count == 1 {
      return block
    }
    output.write_bytesview(block)
  }
  output.to_bytes()
}

///|
/// Encode a little-endian UInt32 VTK compression header and independent zlib
/// blocks. Readers such as meshio expect header and payload to be padded separately.
pub fn encode_block(raw : Bytes) -> String {
  let nominal = 32768
  let size = raw.length()
  // One zero-length zlib stream also works with readers that concatenate a
  // list of inflated arrays and require at least one list entry.
  let count = if size == 0 { 1 } else { (size - 1) / nominal + 1 }
  let header = @buffer.Buffer()
  header.write_int_le(count)
  header.write_int_le(if size == 0 { 0 } else { nominal })
  header.write_int_le(size % nominal)
  let payload = @buffer.Buffer()
  for i in 0..<count {
    let start = i * nominal
    let end = start + (size - start).min(nominal)
    let block = @zlib.compress(raw[start:end])
    header.write_int_le(block.length())
    payload.write_bytesview(block)
  }
  @base64.encode(header.to_bytes()) + @base64.encode(payload.to_bytes())
}

///|
/// Reverse the bytes of each fixed-width scalar, preserving scalar order.
pub fn swap_endian(data : Bytes, width : Int32) -> Bytes raise {
  guard width is (1 | 2 | 4 | 8) && data.length() % width == 0 else {
    raise Failure("Invalid scalar width or partial scalar in VTU array")
  }
  if width == 1 {
    return data
  }
  Bytes::makei(data.length(), i => {
    let j = i % width
    data[i - j + (width - 1 - j)]
  })
}
