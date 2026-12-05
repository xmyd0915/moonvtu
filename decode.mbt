///|
pub using @model {type Grid, type DataArray}

///|
/// An invalid or unsupported VTU structure.
pub suberror VtuError {
  VtuError(String)
}

///|
pub impl Show for VtuError with fn output(self, logger) {
  let VtuError(message) = self
  logger.write_string(message)
}

///|
priv struct InputEncoding {
  appended : Bytes
  appended_mode : String
  compressed : Bool
  header64 : Bool
  big_endian : Bool
}

///|
fn sections(
  parent : @wire.Element,
  allowed : Array[String],
) -> Map[String, @wire.Element] raise {
  let result : Map[String, @wire.Element] = Map([])
  for child in parent.children {
    guard allowed.contains(child.tag) else {
      raise VtuError("unsupported <\{child.tag}> in <\{parent.tag}>")
    }
    if result.get(child.tag) is Some(previous) {
      // MFEM's material fixture uses separate CellData elements. Collect
      // arrays in file order; a later assignment becomes the active role.
      guard child.tag is ("PointData" | "CellData" | "FieldData") else {
        raise VtuError("multiple <\{child.tag}> elements in <\{parent.tag}>")
      }
      previous.children.append(child.children)
      for key, value in child.attrs {
        previous.attrs[key] = value
      }
    } else {
      result[child.tag] = child
    }
  }
  result
}

///|
fn[K] required(
  values : Map[String, K],
  name : String,
  scope : String,
) -> K raise {
  guard values.get(name) is Some(value) else {
    raise VtuError("missing \{name} in \{scope}")
  }
  value
}

///|
fn count_value(text : String, name : String) -> Int32 raise {
  let value = @string.parse_int(text.trim(), radix=10) catch {
    _ => raise VtuError("invalid \{name}: \{text}")
  }
  guard value >= 0 else { raise VtuError("negative \{name}: \{text}") }
  value
}

///|
fn count_attribute(node : @wire.Element, name : String) -> Int32 raise {
  count_value(required(node.attrs, name, node.tag), name)
}

///|
fn input_encoding(doc : @wire.Document) -> InputEncoding raise {
  let attrs = doc.root.attrs
  let big_endian = match attrs.get_or_default("byte_order", "LittleEndian") {
    "LittleEndian" => false
    "BigEndian" => true
    other => raise VtuError("unsupported byte_order: \{other}")
  }
  let header64 = match attrs.get_or_default("header_type", "UInt32") {
    "UInt32" => false
    "UInt64" => true
    other => raise VtuError("unsupported header_type: \{other}")
  }
  let compressed = match attrs.get("compressor") {
    None => false
    Some("vtkZLibDataCompressor") => true
    Some(other) => raise VtuError("unsupported VTK compressor: \{other}")
  }
  {
    big_endian,
    header64,
    compressed,
    appended: doc.appended,
    appended_mode: doc.appended_mode,
  }
}

///|
fn read_array(
  node : @wire.Element,
  encoding : InputEncoding,
) -> DataArray raise {
  guard node.tag == "DataArray" else {
    raise VtuError("expected numeric DataArray, found <\{node.tag}>")
  }
  let component_names : Map[Int32, String] = Map([])
  for attr, value in node.attrs {
    if attr.strip_prefix("ComponentName") is Some(suffix) {
      let index = @string.parse_int(suffix, radix=10) catch {
        _ => raise VtuError("invalid component index in \{attr}")
      }
      guard index >= 0 && index.to_string() == suffix.to_owned() else {
        raise VtuError("invalid component index in \{attr}")
      }
      component_names[index] = value
      continue
    }
    guard attr
      is ("Name"
      | "type"
      | "format"
      | "offset"
      | "NumberOfComponents"
      | "NumberOfTuples"
      | "RangeMin"
      | "RangeMax"
      | "IdType") else {
      raise VtuError("unsupported DataArray attribute: \{attr}")
    }
  }
  // VTK can serialize derived display ranges alongside the samples. Other
  // nested information keys may carry independent metadata we cannot store.
  for child in node.children {
    guard child.tag == "InformationKey" &&
      child.attrs.get("name")
      is (Some("L2_NORM_RANGE") | Some("L2_NORM_FINITE_RANGE")) &&
      child.attrs.get("location") == Some("vtkDataArray") else {
      raise VtuError("unsupported nested metadata in DataArray")
    }
  }
  let name = node.attrs.get_or_default("Name", "")
  let id_type = match node.attrs.get("IdType") {
    None | Some("0") => false
    Some("1") => true
    Some(value) => raise VtuError("invalid IdType '\{value}' in '\{name}'")
  }
  let dtype = required(node.attrs, "type", "DataArray")
  let width = @model.scalar_width(dtype)
  let components = count_value(
    node.attrs.get_or_default("NumberOfComponents", "1"),
    "NumberOfComponents",
  )
  guard components > 0 else {
    raise VtuError("zero components in DataArray \{name}")
  }
  let format = node.attrs.get_or_default("format", "ascii")
  let array : DataArray = if format == "ascii" {
    DataArray::from_ascii(
      name,
      dtype,
      components,
      node.text,
      component_names~,
      id_type~,
    )
  } else {
    let (source, offset, b64) = match format {
      "binary" => (@utf8.encode(node.text), 0, true)
      "appended" => {
        let offset = count_attribute(node, "offset")
        guard node.text.trim().is_empty() else {
          raise VtuError("unexpected inline values in appended array \{name}")
        }
        match encoding.appended_mode {
          "base64" => (encoding.appended, offset, true)
          "raw" => (encoding.appended, offset, false)
          _ => raise VtuError("missing AppendedData for array \{name}")
        }
      }
      _ => raise VtuError("unsupported DataArray format: \{format}")
    }
    let bytes = @wire.decode_block(
      source,
      offset,
      b64,
      encoding.compressed,
      encoding.header64,
      encoding.big_endian,
      exact=format == "binary",
    )
    let data = if encoding.big_endian && width > 1 {
      @wire.swap_endian(bytes, width)
    } else {
      bytes
    }
    let array : DataArray = {
      name,
      dtype,
      components,
      component_names,
      id_type,
      data,
    }
    array.validate()
    array
  }
  if node.attrs.get("NumberOfTuples") is Some(text) {
    guard count_value(text, "NumberOfTuples") ==
      array.data.length() / width / components else {
      raise VtuError("NumberOfTuples disagrees with data in \{name}")
    }
  }
  array
}

///|
fn read_attributes(
  section : @wire.Element?,
  encoding : InputEncoding,
) -> (Array[DataArray], Map[String, String]) raise {
  guard section is Some(node) else { return ([], Map([])) }
  let arrays = node.children.map(child => read_array(child, encoding))
  (arrays, node.attrs)
}

///|
fn read_topology(
  section : @wire.Element,
  encoding : InputEncoding,
) -> (Array[Int32], Array[Int32], Array[Int32]) raise {
  let arrays : Map[String, Array[Int32]] = Map([])
  for node in section.children {
    let name = required(node.attrs, "Name", "Cells")
    guard name == "connectivity" || name == "offsets" || name == "types" else {
      raise VtuError("unsupported Cells array: \{name}")
    }
    guard !arrays.contains(name) else {
      raise VtuError("duplicate Cells array: \{name}")
    }
    let array = read_array(node, encoding)
    guard array.components == 1 else {
      raise VtuError("non-scalar Cells array: \{name}")
    }
    arrays[name] = array.integers()
  }
  (
    required(arrays, "connectivity", "Cells"),
    required(arrays, "offsets", "Cells"),
    required(arrays, "types", "Cells"),
  )
}

///|
/// Decode one XML UnstructuredGrid Piece, retaining the order and scalar
/// representation of its numeric arrays. Binary data is normalized to little endian.
pub fn decode(input : Bytes) -> Grid raise {
  let doc = @wire.parse_document(input)
  guard doc.root.tag == "VTKFile" &&
    doc.root.attrs.get("type") == Some("UnstructuredGrid") else {
    raise VtuError("expected a VTKFile of type UnstructuredGrid")
  }
  let encoding = input_encoding(doc)
  let top = sections(doc.root, ["UnstructuredGrid", "AppendedData"])
  let unstructured = required(top, "UnstructuredGrid", "VTKFile")
  guard !unstructured.attrs.contains("TimeValues") else {
    raise VtuError("multi-time UnstructuredGrid is unsupported")
  }
  let contents = sections(unstructured, ["Piece", "FieldData"])
  let piece = required(contents, "Piece", "UnstructuredGrid")
  let point_count = count_attribute(piece, "NumberOfPoints")
  let cell_count = count_attribute(piece, "NumberOfCells")
  let parts = sections(piece, [
    "Points", "Cells", "PointData", "CellData", "FieldData",
  ])
  let coords = required(parts, "Points", "Piece")
  guard coords.children is [coord_node] else {
    raise VtuError("Points requires one coordinate DataArray")
  }
  let points = read_array(coord_node, encoding)
  guard points.components == 3 &&
    points.data.length() / @model.scalar_width(points.dtype) / 3 == point_count else {
    raise VtuError("coordinate tuples disagree with NumberOfPoints")
  }
  let (connectivity, offsets, types) = read_topology(
    required(parts, "Cells", "Piece"),
    encoding,
  )
  guard offsets.length() == cell_count && types.length() == cell_count else {
    raise VtuError("cell arrays disagree with NumberOfCells")
  }
  let (point_data, point_roles) = read_attributes(
    parts.get("PointData"),
    encoding,
  )
  let (cell_data, cell_roles) = read_attributes(parts.get("CellData"), encoding)
  let (field_data, _) = read_attributes(contents.get("FieldData"), encoding)
  let (piece_fields, _) = read_attributes(parts.get("FieldData"), encoding)
  field_data.append(piece_fields)
  let grid : Grid = {
    points,
    connectivity,
    offsets,
    types,
    point_data,
    cell_data,
    point_roles,
    cell_roles,
    field_data,
  }
  grid.validate()
  grid
}
