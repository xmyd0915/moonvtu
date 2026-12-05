///|
/// A VTU XML element. Text contains its direct character data in document order.
pub(all) struct Element {
  tag : String
  attrs : Map[String, String]
  children : Array[Element]
  text : String
}

///|
/// The appended byte stream starts immediately after the underscore marker.
/// Its mode is "raw", "base64", or the empty string for an inline-only file.
pub(all) struct Document {
  root : Element
  appended : Bytes
  appended_mode : String
}

///|
priv struct XmlReader {
  input : Bytes
  mut pos : Int32
  mut appended : Bytes
  mut mode : String
}

///|
fn xml_space(c : Byte) -> Bool {
  c is (b' ' | b'\n' | b'\r' | b'\t')
}

///|
fn xml_scalar(code : Int32) -> Bool {
  code
  is (9 | 10 | 13 | 0x20..<=0xd7ff | 0xe000..<=0xfffd | 0x10000..<=0x10ffff)
}

///|
fn xml_plain(input : BytesView, attribute~ : Bool = false) -> String raise {
  let s = @utf8.decode(input)
  let mut normalize = false
  for c in s {
    guard xml_scalar(c.to_int()) else { raise Failure("Invalid XML character") }
    if c == '\r' || (attribute && c is ('\n' | '\t')) {
      normalize = true
    }
  }
  if !normalize {
    return s
  }
  let out = StringBuilder()
  let mut previous_cr = false
  for c in s {
    let skip_lf = previous_cr && c == '\n'
    previous_cr = c == '\r'
    if !skip_lf {
      out.write_char(
        match c {
          '\r' | '\n' => if attribute { ' ' } else { '\n' }
          '\t' if attribute => ' '
          _ => c
        },
      )
    }
  }
  out.to_string()
}

///|
fn entity_char(name : BytesView) -> Char raise {
  match name {
    b"amp" => '&'
    b"lt" => '<'
    b"gt" => '>'
    b"quot" => '"'
    b"apos" => '\''
    _ => {
      guard name.has_prefix(b"#") else {
        raise Failure("Unknown VTU XML entity")
      }
      let hex = name.has_prefix(b"#x")
      let start = if hex { 2 } else { 1 }
      let base = if hex { 16 } else { 10 }
      guard start < name.length() else {
        raise Failure("Empty XML character reference")
      }
      let mut value = 0
      for i in start..<name.length() {
        let c = name[i].to_int()
        let digit = match c {
          '0'..<='9' => c - '0'
          'a'..<='f' if hex => c - 'a' + 10
          'A'..<='F' if hex => c - 'A' + 10
          _ => raise Failure("Invalid XML character reference")
        }
        value = value * base + digit
        guard value <= 0x10ffff else {
          raise Failure("XML character reference out of range")
        }
      }
      guard xml_scalar(value) && value.to_char() is Some(ch) else {
        raise Failure("Invalid XML character reference")
      }
      ch
    }
  }
}

///|
fn xml_text(input : BytesView, attribute~ : Bool = false) -> String raise {
  guard input.find(b"&") is Some(first) else {
    return xml_plain(input, attribute~)
  }
  let result = StringBuilder()
  let mut start = 0
  let mut amp = first
  while true {
    result.write_string(xml_plain(input[start:amp], attribute~))
    let name_start = amp + 1
    guard input[name_start:].find(b";") is Some(n) else {
      raise Failure("Unterminated VTU XML entity")
    }
    let end = name_start + n
    result.write_char(entity_char(input[name_start:end]))
    start = end + 1
    guard input[start:].find(b"&") is Some(next) else { break }
    amp = start + next
  }
  result.write_string(xml_plain(input[start:], attribute~))
  result.to_string()
}

///|
fn XmlReader::skip_space(self : XmlReader) -> Unit {
  while self.pos < self.input.length() && xml_space(self.input[self.pos]) {
    self.pos += 1
  }
}

///|
fn XmlReader::consume(self : XmlReader, marker : Bytes) -> Bool {
  if self.input[self.pos:].has_prefix(marker) {
    self.pos += marker.length()
    true
  } else {
    false
  }
}

///|
fn XmlReader::until(self : XmlReader, marker : Bytes) -> BytesView raise {
  let start = self.pos
  guard self.input[start:].find(marker) is Some(n) else {
    raise Failure("Unterminated VTU XML token")
  }
  let end = start + n
  self.pos = end + marker.length()
  self.input[start:end]
}

///|
fn XmlReader::misc(self : XmlReader) -> Bool raise {
  if self.consume(b"<!--") {
    let body = self.until(b"-->")
    guard body.find(b"--") is None else { raise Failure("Invalid XML comment") }
    ignore(xml_plain(body))
    true
  } else if self.consume(b"<?") {
    ignore(xml_plain(self.until(b"?>")))
    true
  } else {
    false
  }
}

///|
fn XmlReader::outside_root(self : XmlReader) -> Unit raise {
  self.skip_space()
  while self.misc() {
    self.skip_space()
  }
}

///|
fn name_start(c : Byte) -> Bool {
  c is (b'A'..<=b'Z' | b'a'..<=b'z' | b'_' | b':') || c.to_int() >= 128
}

///|
fn XmlReader::name(self : XmlReader) -> String raise {
  let start = self.pos
  guard start < self.input.length() && name_start(self.input[start]) else {
    raise Failure("Expected a VTU XML name")
  }
  self.pos += 1
  while self.pos < self.input.length() {
    let c = self.input[self.pos]
    guard name_start(c) || c is (b'0'..<=b'9' | b'-' | b'.') else { break }
    self.pos += 1
  }
  xml_plain(self.input[start:self.pos])
}

///|
fn XmlReader::attributes(self : XmlReader) -> Map[String, String] raise {
  let attrs = Map([])
  while true {
    let before = self.pos
    self.skip_space()
    guard self.pos < self.input.length() else {
      raise Failure("Unterminated XML start tag")
    }
    if self.input[self.pos] is (b'/' | b'>') {
      break
    }
    guard self.pos > before else {
      raise Failure("Expected space between XML attributes")
    }
    let key = self.name()
    guard !attrs.contains(key) else {
      raise Failure("Duplicate VTU XML attribute: \{key}")
    }
    self.skip_space()
    guard self.consume(b"=") else {
      raise Failure("Expected '=' after XML attribute name")
    }
    self.skip_space()
    let quote = if self.consume(b"\"") {
      b"\""
    } else if self.consume(b"'") {
      b"'"
    } else {
      raise Failure("Expected quoted XML attribute")
    }
    let value = self.until(quote)
    guard value.find(b"<") is None else {
      raise Failure("Unexpected '<' in XML attribute")
    }
    attrs[key] = xml_text(value, attribute=true)
  }
  attrs
}

///|
/// Raw AppendedData is the last data section of a VTK file. Walk its XML
/// trailer backwards so arbitrary payload bytes can include complete closing
/// tags. Trailing comments and processing instructions can contain them too.
fn raw_appended_end(input : Bytes, start : Int32) -> Int32 raise {
  let mut end = input.length()
  while end > start {
    let c = input[end - 1]
    if xml_space(c) {
      end -= 1
      continue
    }
    let tail = input[start:end]
    if tail.has_suffix(b"-->") {
      guard tail.rev_find(b"<!--") is Some(i) else { break }
      end = start + i
    } else if tail.has_suffix(b"?>") {
      guard tail.rev_find(b"<?") is Some(i) else { break }
      end = start + i
    } else if c == b'>' {
      guard tail.rev_find(b"<") is Some(i) else { break }
      let open = start + i
      guard input[open:end].has_prefix(b"</") else { break }
      let mut name_end = end - 1
      while name_end > open + 2 && xml_space(input[name_end - 1]) {
        name_end -= 1
      }
      if input[open + 2:name_end].equal_to_bytes(b"AppendedData") {
        return open
      }
      end = open
    } else {
      break
    }
  }
  raise Failure("Missing closing tag for raw VTU AppendedData")
}

///|
fn XmlReader::appended_data(
  self : XmlReader,
  attrs : Map[String, String],
) -> Unit raise {
  guard self.mode == "" else {
    raise Failure("Multiple VTU AppendedData sections")
  }
  let mode = attrs.get("encoding").unwrap_or("base64")
  guard mode == "raw" || mode == "base64" else {
    raise Failure("Unsupported VTU appended encoding: \{mode}")
  }
  self.skip_space()
  guard self.consume(b"_") else {
    raise Failure("Missing VTU AppendedData underscore")
  }
  let start = self.pos
  let end = if mode == "raw" {
    raw_appended_end(self.input, start)
  } else {
    guard self.input[start:].find(b"<") is Some(i) else {
      raise Failure("Unterminated VTU AppendedData")
    }
    start + i
  }
  self.mode = mode
  self.appended = self.input[start:end].to_owned()
  self.pos = end
}

///|
fn XmlReader::element(self : XmlReader, depth : Int32) -> Element raise {
  guard depth <= 256 else {
    raise Failure("VTU XML nesting exceeds 256 elements")
  }
  guard self.consume(b"<") else { raise Failure("Expected VTU XML element") }
  let tag = self.name()
  let attrs = self.attributes()
  let children = []
  if self.consume(b"/>") {
    guard tag != "AppendedData" else {
      raise Failure("Missing VTU AppendedData underscore")
    }
    return { tag, attrs, children, text: "", }
  }
  guard self.consume(b">") else { raise Failure("Invalid VTU XML start tag") }
  let text = StringBuilder()
  if tag == "AppendedData" {
    self.appended_data(attrs)
  } else {
    while !self.input[self.pos:].has_prefix(b"</") {
      guard self.pos < self.input.length() else {
        raise Failure("Unclosed XML element: \{tag}")
      }
      if self.misc() {
        continue
      }
      if self.consume(b"<![CDATA[") {
        text.write_string(xml_plain(self.until(b"]]>")))
      } else if self.input[self.pos] == b'<' {
        children.push(self.element(depth + 1))
      } else {
        let start = self.pos
        guard self.input[start:].find(b"<") is Some(n) else {
          raise Failure("Unclosed XML element: \{tag}")
        }
        self.pos += n
        let content = self.input[start:self.pos]
        guard content.find(b"]]>") is None else {
          raise Failure("Unexpected ']]>' in XML text")
        }
        text.write_string(xml_text(content))
      }
    }
  }
  guard self.consume(b"</") && self.name() == tag else {
    raise Failure("Mismatched XML closing tag for \{tag}")
  }
  self.skip_space()
  guard self.consume(b">") else { raise Failure("Invalid XML closing tag") }
  { tag, attrs, children, text: text.to_string(), }
}

///|
/// Parse the UTF-8 XML envelope and retain any appended stream as original
/// bytes. Supports predefined and numeric entity references, comments, CDATA
/// and processing instructions. DTDs and external entities are unsupported.
pub fn parse_document(input : Bytes) -> Document raise {
  let reader : XmlReader = { input, pos: 0, appended: b"", mode: "", }
  ignore(reader.consume(b"\xef\xbb\xbf"))
  reader.outside_root()
  let root = reader.element(1)
  reader.outside_root()
  guard reader.pos == input.length() else {
    raise Failure("Unexpected data after VTU XML root")
  }
  { root, appended: reader.appended, appended_mode: reader.mode, }
}
