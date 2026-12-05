///|
/// A VTK numeric array with interleaved tuple components in little-endian order.
pub(all) struct DataArray {
  name : String
  dtype : String
  components : Int32
  component_names : Map[Int32, String]
  id_type : Bool
  data : Bytes
}

///|
/// Width in bytes of a VTK Int8/16/32/64, UInt8/16/32/64, Float32 or Float64.
pub fn scalar_width(dtype : String) -> Int32 raise {
  match dtype {
    "Int8" | "UInt8" => 1
    "Int16" | "UInt16" => 2
    "Int32" | "UInt32" | "Float32" => 4
    "Int64" | "UInt64" | "Float64" => 8
    _ => fail("Unsupported VTK scalar type '\{dtype}'")
  }
}

///|
fn DataArray::tuple_stride(self : DataArray) -> Int32 raise {
  let width = scalar_width(self.dtype)
  guard self.components > 0 && self.components <= 2147483647 / width else {
    fail("Invalid component count \{self.components} in '\{self.name}'")
  }
  let stride = self.components * width
  guard self.data.length() % stride == 0 else {
    fail("Incomplete \{self.components}-component tuple in '\{self.name}'")
  }
  stride
}

///|
fn DataArray::validated_stride(self : DataArray) -> Int32 raise {
  let stride = self.tuple_stride()
  for index in self.component_names.keys() {
    guard index >= 0 && index < self.components else {
      fail(
        "Component index \{index} is outside '\{self.name}' (\{self.components} components)",
      )
    }
  }
  guard !self.id_type || self.dtype is ("Int32" | "Int64") else {
    fail("VTK IdType in '\{self.name}' requires Int32 or Int64 storage")
  }
  stride
}

///|
/// Validate this numeric array's tuple layout and XML type/component metadata.
pub fn DataArray::validate(self : DataArray) -> Unit raise {
  ignore(self.validated_stride())
}

///|
fn write_signed(out : @buffer.Buffer, dtype : String, v : Int64) -> Unit raise {
  match dtype {
    "Int8" if v >= -128L && v <= 127L => out.write_byte(v.to_byte())
    "Int16" if v >= -32768L && v <= 32767L => out.write_uint16_le(v.to_uint16())
    "Int32" if v >= -2147483648L && v <= 2147483647L =>
      out.write_int_le(v.to_int())
    "Int64" => out.write_int64_le(v)
    _ => fail("Value \{v} is out of range for \{dtype}")
  }
}

///|
fn write_unsigned(
  out : @buffer.Buffer,
  dtype : String,
  v : UInt64,
) -> Unit raise {
  match dtype {
    "UInt8" if v <= 255UL => out.write_byte(v.to_byte())
    "UInt16" if v <= 65535UL => out.write_uint16_le(v.to_uint16())
    "UInt32" if v <= 4294967295UL => out.write_uint_le(v.to_uint())
    "UInt64" => out.write_uint64_le(v)
    _ => fail("Value \{v} is out of range for \{dtype}")
  }
}

///|
fn parse_scalar(
  out : @buffer.Buffer,
  dtype : String,
  text : StringView,
) -> Unit raise {
  match dtype {
    "Float32" =>
      out.write_float_le(Float::from_double(@string.parse_double(text)))
    "Float64" => out.write_double_le(@string.parse_double(text))
    "UInt8" | "UInt16" | "UInt32" | "UInt64" => {
      let magnitude = if text is ['+', .. rest] { rest } else { text }
      write_unsigned(out, dtype, @string.parse_uint64(magnitude, radix=10))
    }
    _ => write_signed(out, dtype, @string.parse_int64(text, radix=10))
  }
}

///|
/// Parse whitespace-delimited decimal scalars without passing integers through floats.
pub fn DataArray::from_ascii(
  name : String,
  dtype : String,
  components : Int32,
  text : String,
  component_names~ : Map[Int32, String] = Map([]),
  id_type~ : Bool = false,
) -> DataArray raise {
  let empty : DataArray = {
    name,
    dtype,
    components,
    component_names,
    id_type,
    data: b"",
  }
  let stride = empty.validated_stride()
  let width = scalar_width(dtype)
  let out = @buffer.Buffer()
  let mut start = 0
  for i in 0..<text.length() {
    if text[i] is (9 | 10 | 13 | 32) {
      if start < i {
        parse_scalar(out, dtype, text[start:i]) catch {
          e =>
            fail("Invalid \{dtype} in '\{name}' at text offset \{start}: \{e}")
        }
      }
      start = i + 1
    } else if start == i && out.length() > 2147483647 - width {
      fail("Array '\{name}' exceeds the addressable byte length")
    }
  }
  if start < text.length() {
    parse_scalar(out, dtype, text[start:]) catch {
      e => fail("Invalid \{dtype} in '\{name}' at text offset \{start}: \{e}")
    }
  }
  guard out.length() % stride == 0 else {
    fail("Incomplete \{components}-component tuple in '\{name}'")
  }
  { ..empty, data: out.to_bytes(), }
}

///|
priv enum Scalar {
  Signed(Int64)
  Unsigned(UInt64)
  Single(Float)
  Real(Double)
}

///|
fn DataArray::scalar_at(self : DataArray, offset : Int32) -> Scalar raise {
  match (self.dtype, self.data[offset:]) {
    ("Int8", [x, ..]) => Signed(((x.to_int() ^ 128) - 128).to_int64())
    ("UInt8", [x, ..]) => Unsigned(x.to_uint64())
    ("Int16", [u16le(x), ..]) =>
      Signed(((x.reinterpret_as_int() ^ 32768) - 32768).to_int64())
    ("UInt16", [u16le(x), ..]) => Unsigned(x.to_uint64())
    ("Int32", [u32le(x), ..]) => Signed(x.reinterpret_as_int().to_int64())
    ("UInt32", [u32le(x), ..]) => Unsigned(x.to_uint64())
    ("Int64", [u64le(x), ..]) => Signed(x.reinterpret_as_int64())
    ("UInt64", [u64le(x), ..]) => Unsigned(x)
    ("Float32", [u32le(x), ..]) => Single(Float::reinterpret_from_uint(x))
    ("Float64", [u64le(x), ..]) => Real(x.reinterpret_as_double())
    _ =>
      fail("Incomplete or unsupported \{self.dtype} scalar in '\{self.name}'")
  }
}

///|
fn Scalar::as_text(self : Scalar) -> String {
  match self {
    Signed(x) => x.to_string()
    Unsigned(x) => x.to_string()
    Single(x) if x.reinterpret_as_uint() == 0x80000000U => "-0"
    Real(x) if x.reinterpret_as_uint64() == 0x8000000000000000UL => "-0"
    Single(x) => x.to_string()
    Real(x) => x.to_string()
  }
}

///|
/// Format one scalar, using a zero-based index into all interleaved components.
pub fn DataArray::value_text(
  self : DataArray,
  scalar_index : Int32,
) -> String raise {
  let width = self.tuple_stride() / self.components
  guard scalar_index >= 0 && scalar_index < self.data.length() / width else {
    fail("Scalar index \{scalar_index} is outside '\{self.name}'")
  }
  self.scalar_at(scalar_index * width).as_text()
}

///|
/// Produce whitespace-separated scalars. With finite_only=true the result is
/// suitable for VTK's ASCII reader, which rejects NaN and infinities.
pub fn DataArray::to_ascii(
  self : DataArray,
  finite_only~ : Bool = false,
) -> String raise {
  let width = self.tuple_stride() / self.components
  let out = StringBuilder()
  for i in 0..<(self.data.length() / width) {
    if i > 0 {
      out.write_char(' ')
    }
    let value = self.scalar_at(i * width)
    if finite_only {
      let finite = match value {
        Single(x) => x.to_double().is_finite()
        Real(x) => x.is_finite()
        _ => true
      }
      guard finite else {
        let name = if self.name.is_empty() { "Points" } else { self.name }
        raise Failure(
          "Cannot write nonfinite \{self.dtype} at scalar \{i} in '\{name}' as VTK ASCII; use default binary output",
        )
      }
    }
    out.write_string(value.as_text())
  }
  out.to_string()
}

///|
/// Decode integer scalars as signed 32-bit indices. Reject floating arrays and overflow.
pub fn DataArray::integers(self : DataArray) -> Array[Int32] raise {
  let width = self.tuple_stride() / self.components
  guard self.dtype != "Float32" && self.dtype != "Float64" else {
    fail("Integer array required for '\{self.name}', found \{self.dtype}")
  }
  Array::makei(self.data.length() / width, i => {
    match self.scalar_at(i * width) {
      Signed(v) if v >= -2147483648L && v <= 2147483647L => v.to_int()
      Unsigned(v) if v <= 2147483647UL => v.to_int()
      _ =>
        fail(
          "Integer at index \{i} in '\{self.name}' exceeds the signed 32-bit index range",
        )
    }
  })
}

///|
/// Encode an array of signed 32-bit values using the requested VTK integer type.
pub fn int_array(
  name : String,
  values : Array[Int32],
  dtype : String,
) -> DataArray raise {
  let width = scalar_width(dtype)
  guard dtype != "Float32" && dtype != "Float64" else {
    fail("Integer array required for '\{name}', found \{dtype}")
  }
  guard values.length() <= 2147483647 / width else {
    fail("Array '\{name}' is too large")
  }
  let out = @buffer.Buffer(capacity=values.length() * width)
  for v in values {
    if dtype.has_prefix("U") {
      guard v >= 0 else { fail("Negative value \{v} for \{dtype}") }
      write_unsigned(out, dtype, v.to_uint64())
    } else {
      write_signed(out, dtype, v.to_int64())
    }
  }
  {
    name,
    dtype,
    components: 1,
    component_names: Map([]),
    id_type: false,
    data: out.to_bytes(),
  }
}
