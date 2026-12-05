///|
fn[T] rejects(f : () -> T raise) -> Bool {
  try {
    ignore(f())
    false
  } catch {
    _ => true
  }
}

///|
test "Python zlib two-block reference with segmented and continuous base64" {
  let header = b"AgAAAAQAAAACAAAADAAAAAoAAAA="
  let payload = b"eJxLTEpOAQAD2AGLeJxLTQMAATIAzA=="
  for
    source in [
      b"skip" + header + b"\r\n" + payload + b"AAAA",
      b"skipAgAAAAQAAAACAAAADAAAAAoAAAB4nEtMSk4BAAPYAYt4nEtNAwABMgDM",
    ] {
    assert_true(decode_block(source, 4, true, true, false, false) == b"abcdef")
  }
}

///|
test "raw UInt64 big-endian frame ends before the next array" {
  let data = b"x\x00\x00\x00\x00\x00\x00\x00\x03abcXYZ"
  assert_true(decode_block(data, 1, false, false, true, true) == b"abc")
  for data in [b"AwAAAA==YWJj", b"AwAAAGFiYw=="] {
    assert_true(decode_block(data, 0, true, false, false, false) == b"abc")
  }
}

///|
test "empty and exact-size reference compressed headers" {
  for data in [b"AAAAAACAAAAAAAAA", b"AAAAAACAAAAAgAAA"] {
    assert_true(decode_block(data, 0, true, true, false, false) == b"")
  }
  let data = b"AQAAAAQAAAAAAAAADAAAAA==eJxLTEpOAQAD2AGL"
  assert_true(decode_block(data, 0, true, true, false, false) == b"abcd")
}

///|
test "refuse bad size, truncation, high UInt64 and invalid base64" {
  for
    data in [
      b"AQAAAAUAAAAAAAAADAAAAA==eJxLTEpOAQAD2AGL", b"AQAAAAQAAAAAAAAADAAAAA==eJxLTEpO",
      b"AQAAAAQAAAAAAAAADAAAAA==eJxLTEpOAQAD2AGA", b"/////wAAAAA=", b"Ag*A",
    ] {
    assert_true(rejects(() => decode_block(data, 0, true, true, false, false)))
  }
  assert_true(
    rejects(() => {
      decode_block(
        b"\x00\x00\x00\x01\x00\x00\x00\x00", 0, false, false, true, true,
      )
    }),
  )
  assert_true(
    rejects(() => decode_block(b"abcd", -1, false, false, false, false)),
  )
}

///|
test "encode multiple standard blocks and a physical empty zlib stream" {
  for raw in [b"", b"x", b"hello".repeat(13500)] {
    let encoded = encode_block(raw)
    assert_true(
      decode_block(@utf8.encode(encoded), 0, true, true, false, false) == raw,
    )
  }
  assert_true(encode_block(b"").has_prefix("AQAAAA"))
}

///|
test "swap scalar bytes independently" {
  assert_true(swap_endian(b"abcd", 2) == b"badc")
  assert_true(rejects(() => swap_endian(b"abc", 2)))
  assert_true(rejects(() => swap_endian(b"ab", 0)))
}

///|
test "inline exact reads include base64 padding and exclude extra decoded bytes" {
  for data in [b"AwAAAA==YWJj \n", b"AwAAAGFiYw=\t=\r\n"] {
    assert_true(
      decode_block(data, 0, true, false, false, false, exact=true) == b"abc",
    )
  }
  for
    data in [
      b"AwAAAGFiY1g=", b"AwAAAA==YWJjWA==", b"AwAAAGFiYw==!", b"AwAAAGFiYw===",
    ] {
    assert_true(
      rejects(() => decode_block(data, 0, true, false, false, false, exact=true)),
    )
  }
  assert_true(
    rejects(() => {
      decode_block(
        b"\x01\x00\x00\x00a ",
        0,
        false,
        false,
        false,
        false,
        exact=true,
      )
    }),
  )
}

///|
test "strict compressed frames reject tails for zero, one and multiple zlib blocks" {
  for raw in [b"", b"abcd", b"xy".repeat(20000)] {
    let frame = @utf8.encode(encode_block(raw))
    assert_true(
      decode_block(frame + b"\n", 0, true, true, false, false, exact=true) ==
      raw,
    )
    assert_true(
      rejects(() => {
        decode_block(frame + b"WA==", 0, true, true, false, false, exact=true)
      }),
    )
  }
  assert_true(
    rejects(() => {
      decode_block(
        b"AAAAAACAAAAAAAAA!",
        0,
        true,
        true,
        false,
        false,
        exact=true,
      )
    }),
  )
}

///|
test "adjacent appended arrays are addressed independently at their encoded offsets" {
  let first = b"AwAAAGFiYw=="
  let stream = first + b"AwAAAA==ZGVm"
  assert_true(decode_block(stream, 0, true, false, false, false) == b"abc")
  assert_true(
    decode_block(stream, first.length(), true, false, false, false) == b"def",
  )
  assert_true(
    rejects(() => decode_block(stream, 0, true, false, false, false, exact=true)),
  )
}
