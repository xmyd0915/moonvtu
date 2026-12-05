///|
fn xml_attribute(value : String) -> String raise {
  let out = StringBuilder()
  for ch in value {
    match ch {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' => out.write_string("&quot;")
      '\'' => out.write_string("&apos;")
      '\n' => out.write_string("&#10;")
      '\r' => out.write_string("&#13;")
      '\t' => out.write_string("&#9;")
      _ => {
        let n = ch.to_int()
        guard (n >= 0x20 && n <= 0xd7ff) ||
          (n >= 0xe000 && n <= 0xfffd) ||
          (n >= 0x10000 && n <= 0x10ffff) else {
          raise VtuError("invalid XML character in array name")
        }
        out.write_char(ch)
      }
    }
  }
  out.to_string()
}

///|
fn write_array(
  out : StringBuilder,
  array : DataArray,
  ascii : Bool,
  field~ : Bool = false,
) -> Unit raise {
  out.write_string("        <DataArray type=\"\{array.dtype}\"")
  if !array.name.is_empty() {
    out.write_string(" Name=\"\{xml_attribute(array.name)}\"")
  }
  out.write_string(" NumberOfComponents=\"\{array.components}\"")
  for index, label in array.component_names {
    out.write_string(" ComponentName\{index}=\"\{xml_attribute(label)}\"")
  }
  if array.id_type {
    out.write_string(" IdType=\"1\"")
  }
  if field {
    let n = array.data.length() /
      @model.scalar_width(array.dtype) /
      array.components
    out.write_string(" NumberOfTuples=\"\{n}\"")
  }
  if ascii {
    out.write_string(" format=\"ascii\">")
    out.write_string(array.to_ascii(finite_only=true))
  } else {
    out.write_string(" format=\"binary\">")
    out.write_string(@wire.encode_block(array.data))
  }
  out.write_string("</DataArray>\n")
}

///|
fn write_attributes(
  out : StringBuilder,
  tag : String,
  roles : Map[String, String],
  arrays : Array[DataArray],
  ascii : Bool,
) -> Unit raise {
  out.write_string("      <\{tag}")
  for key, name in roles {
    // VTK active-attribute names are ASCII identifiers, and occupy XML's
    // attribute-name position (where escaping text is not possible).
    guard !key.is_empty() && key.iter().all(ch => ch.is_ascii_alphabetic()) else {
      raise VtuError("invalid VTK active-attribute role: \{key}")
    }
    out.write_string(" \{key}=\"\{xml_attribute(name)}\"")
  }
  out.write_string(">\n")
  for array in arrays {
    write_array(out, array, ascii, field=tag == "FieldData")
  }
  out.write_string("      </\{tag}>\n")
}

///|
/// Write a single-piece VTU in little-endian inline zlib-compressed format.
/// Pass ascii=true for human-readable numeric arrays. Connectivity and offsets
/// are written as Int32 and VTK cell types as UInt8.
pub fn encode(grid : Grid, ascii~ : Bool = false) -> Bytes raise {
  grid.validate()
  let out = StringBuilder()
  out.write_string("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
  out.write_string(
    "<VTKFile type=\"UnstructuredGrid\" version=\"1.0\" byte_order=\"LittleEndian\" header_type=\"UInt32\"",
  )
  if !ascii {
    out.write_string(" compressor=\"vtkZLibDataCompressor\"")
  }
  out.write_string(">\n  <UnstructuredGrid>\n")
  if !grid.field_data.is_empty() {
    write_attributes(out, "FieldData", Map([]), grid.field_data, ascii)
  }
  let points = grid.points.data.length() /
    @model.scalar_width(grid.points.dtype) /
    3
  out.write_string(
    "    <Piece NumberOfPoints=\"\{points}\" NumberOfCells=\"\{grid.types.length()}\">\n",
  )
  write_attributes(out, "PointData", grid.point_roles, grid.point_data, ascii)
  write_attributes(out, "CellData", grid.cell_roles, grid.cell_data, ascii)
  out.write_string("      <Points>\n")
  write_array(out, grid.points, ascii)
  out.write_string("      </Points>\n      <Cells>\n")
  write_array(
    out,
    @model.int_array("connectivity", grid.connectivity, "Int32"),
    ascii,
  )
  write_array(out, @model.int_array("offsets", grid.offsets, "Int32"), ascii)
  write_array(out, @model.int_array("types", grid.types, "UInt8"), ascii)
  out.write_string(
    "      </Cells>\n    </Piece>\n  </UnstructuredGrid>\n</VTKFile>\n",
  )
  @utf8.encode(out.to_string())
}
