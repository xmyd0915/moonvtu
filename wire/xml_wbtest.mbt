///|
test "raw payload remains opaque between its marker and its real closing tag" {
  let payload = b"\x00\xff\n</AppendedData></VTKFile>\x01_> \r\n"
  let doc = parse_document(
    b"<?xml version='1.0'?><!-- <AppendedData encoding='raw'>_ --><VTKFile><Piece Name='temp&gt; &amp; &#x3b1;' plain=\"&#34;\"/><AppendedData encoding = 'raw'>\n  _" +
    payload +
    b"</AppendedData   >\n<!-- </AppendedData> -->\n</VTKFile><!-- </AppendedData></VTKFile> -->",
  )
  assert_true(doc.appended_mode == "raw")
  assert_true(doc.appended == payload)
  assert_true(doc.root.tag == "VTKFile")
  assert_true(doc.root.children[0].attrs.get("Name") == Some("temp> & α"))
  assert_true(doc.root.children[0].attrs.get("plain") == Some("\""))
  assert_true(doc.root.children[1].text == "")
}

///|
test "a base64 appended offset counts actual bytes including whitespace" {
  let doc = parse_document(
    b"<VTKFile><AppendedData encoding='base64'>_\nAwAAAGFiYw== \r\nAwAAAA==ZGVm\n</AppendedData></VTKFile>",
  )
  assert_true(doc.appended_mode == "base64")
  assert_true(
    decode_block(doc.appended, 16, true, false, false, false) == b"def",
  )
}

///|
test "ordinary XML decodes text, numeric references and CDATA" {
  let doc = parse_document(
    b"\xef\xbb\xbf<VTKFile><DataArray>3&amp;4<!--ignored--><![CDATA[<5]]>&#x1F30D;<?done x?></DataArray></VTKFile>",
  )
  assert_true(doc.appended_mode == "")
  assert_true(doc.root.children[0].text == "3&4<5🌍")
}

///|
test "XML normalizes literal whitespace but preserves character references and interior BOM" {
  let doc = parse_document(
    b"<x a='\xef\xbb\xbfA\r\nB\tC&#9;D'>a\r\nb\rc<![CDATA[\r\nd]]></x>",
  )
  assert_true(doc.root.attrs.get("a") == Some("\uFEFFA B C\tD"))
  assert_true(doc.root.text == "a\nb\nc\nd")
  assert_true(rejects(() => parse_document(b"<x>]]></x>")))
}

///|
test "report malformed XML, entities, attributes, or missing appended sentinel" {
  for
    input in [
      b"<x></y>", b"<x/><y/>", b"<x>foo", b"<x a='one' a='two'/>", b"<x a='oops></x>",
      b"<x>&bogus;</x>", b"<x>&#xD800;</x>", b"<x><AppendedData encoding='raw'>abc</AppendedData></x>",
      b"<x><AppendedData encoding='other'>_abc</AppendedData></x>", b"<!-- unterminated",
      b"<x>\xff</x>", b"<x>\x00</x>",
    ] {
    assert_true(rejects(() => parse_document(input)))
  }
}
