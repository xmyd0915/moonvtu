///|
fn triangle_xml() -> String {
  let xml =
    #|<VTKFile type="UnstructuredGrid" version="0.1" byte_order="LittleEndian">
    #|<UnstructuredGrid><FieldData>
    #|<DataArray type="Int64" Name="step" format="ascii" NumberOfTuples="1">9007199254740993</DataArray>
    #|</FieldData><Piece NumberOfPoints="3" NumberOfCells="1">
    #|<PointData Scalars="p&amp;q"><DataArray type="Int16" Name="p&amp;q" format="ascii">13 -2 5</DataArray></PointData>
    #|<CellData Vectors="force"><DataArray type="Float32" Name="force" NumberOfComponents="3" format="ascii">1 2 3</DataArray></CellData>
    #|<Points><DataArray type="Float64" NumberOfComponents="3" format="ascii">0 0 0 1 0 0 0 1 0</DataArray></Points>
    #|<Cells><DataArray type="UInt8" Name="types" format="ascii">5</DataArray>
    #|<DataArray type="Int64" Name="offsets" format="ascii">3</DataArray>
    #|<DataArray type="Int64" Name="connectivity" format="ascii">2 0 1</DataArray></Cells>
    #|</Piece></UnstructuredGrid></VTKFile>
  xml
}

///|
test "point, cell and field arrays survive both writer modes" {
  let grid = decode(@utf8.encode(triangle_xml()))
  for ascii in [true, false] {
    let output = encode(grid, ascii~)
    let result = decode(output)
    assert_eq(result.connectivity, [2, 0, 1])
    assert_eq(result.types, [5])
    assert_eq(result.offsets, [3])
    assert_eq(result.points.data, grid.points.data)
    assert_eq(result.point_roles.get("Scalars"), Some("p&q"))
    assert_eq(result.point_data[0].dtype, "Int16")
    assert_eq(result.point_data[0].integers(), [13, -2, 5])
    assert_eq(result.cell_roles.get("Vectors"), Some("force"))
    assert_eq(result.cell_data[0].components, 3)
    assert_eq(result.cell_data[0].data, grid.cell_data[0].data)
    assert_eq(result.field_data[0].to_ascii(), "9007199254740993")
  }
}

///|
test "VTK compressed big-endian UInt64 headers with separate base64 padding" {
  // Python zlib.compress(struct.pack(">hhh", 13, -2, 5)), with VTK block header.
  let xml = triangle_xml()
    .replace(
      old="byte_order=\"LittleEndian\"",
      new="byte_order=\"BigEndian\" header_type=\"UInt64\" compressor=\"vtkZLibDataCompressor\"",
    )
    .replace(
      old="format=\"ascii\">13 -2 5",
      new="format=\"binary\">AAAAAAAAAAEAAAAAAACAAAAAAAAAAAAGAAAAAAAAAA4=eJxj4P3/j4EVAAdCAhA=",
    )
  assert_eq(decode(@utf8.encode(xml)).point_data[0].integers(), [13, -2, 5])
}

///|
test "appended base64 and raw offsets address physical source bytes" {
  for
    (mode, offset, payload) in [
      ("base64", "16", b"CAAAAAEAAAAAACAABgAAAA0A/v8FAA=="),
      (
        "raw", "12", b"\x08\x00\x00\x00\x01\x00\x00\x00\x00\x00\x20\x00\x06\x00\x00\x00\x0d\x00\xfe\xff\x05\x00",
      ),
    ] {
    let xml = triangle_xml()
      .replace(
        old="format=\"ascii\" NumberOfTuples=\"1\">9007199254740993",
        new="format=\"appended\" NumberOfTuples=\"1\" offset=\"0\">",
      )
      .replace(
        old="format=\"ascii\">13 -2 5",
        new="format=\"appended\" offset=\"\{offset}\">",
      )
      .replace(old="</VTKFile>", new="<AppendedData encoding=\"\{mode}\">_")
    let grid = decode(
      @utf8.encode(xml) + payload + b"</AppendedData></VTKFile>",
    )
    assert_eq(grid.field_data[0].to_ascii(), "9007199254740993")
    assert_eq(grid.point_data[0].integers(), [13, -2, 5])
  }
}

///|
test "inline payload ends at its own array boundary" {
  let xml = triangle_xml().replace(
    old="format=\"ascii\">13 -2 5",
    new="format=\"binary\">BgAAAA0A/v8FAA==qg==",
  )
  let rejected = try {
    ignore(decode(@utf8.encode(xml)))
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "MFEM repeated CellData retains both scalar arrays and the final active role" {
  let xml = triangle_xml()
    .replace(
      old="<CellData Vectors=\"force\">",
      new="<CellData Scalars=\"attribute\"><DataArray type=\"UInt8\" Name=\"attribute\">10</DataArray></CellData><CellData Vectors=\"force\" Scalars=\"material\"><DataArray type=\"UInt8\" Name=\"material\">2</DataArray>",
    )
    .replace(
      old="0 1 0</DataArray>",
      new="0 1 0<InformationKey name=\"L2_NORM_FINITE_RANGE\" location=\"vtkDataArray\" length=\"2\"><Value index=\"0\">0</Value><Value index=\"1\">1</Value></InformationKey></DataArray>",
    )
  let grid = decode(@utf8.encode(xml))
  assert_eq(grid.cell_data.map(a => a.name), ["attribute", "material", "force"])
  assert_eq(grid.cell_roles.get("Scalars"), Some("material"))
  assert_eq(grid.cell_roles.get("Vectors"), Some("force"))
  let roundtrip = decode(encode(grid))
  assert_eq(roundtrip.cell_data[0].integers(), [10])
  assert_eq(roundtrip.cell_data[1].integers(), [2])
}

///|
test "sparse named components survive extraction and both VTU writer modes" {
  let xml = triangle_xml().replace(
    old="Name=\"force\"",
    new="Name=\"force\" ComponentName2=\"剪切 &amp; &quot;XY&quot;\" ComponentName0=\"X,X\"",
  )
  let grid = decode(@utf8.encode(xml)).extract_cells([0])
  for ascii in [false, true] {
    let output = encode(grid, ascii~)
    let field = decode(output).cell_data[0]
    assert_eq(field.component_names.get(0), Some("X,X"))
    assert_eq(field.component_names.get(1), None)
    assert_eq(field.component_names.get(2), Some("剪切 & \"XY\""))
    assert_eq(field.data, grid.cell_data[0].data)
  }
}

///|
test "default binary retains IEEE nonfinite bits and ASCII diagnoses the field" {
  let original = decode(@utf8.encode(triangle_xml()))
  for
    (dtype, bits) in [
      ("Float32", b"\x31\x12\xc0\x7f\x00\x00\x80\xff"),
      (
        "Float64", b"\x77\x21\x00\x00\x00\x00\xf8\x7f\x00\x00\x00\x00\x00\x00\xf0\x7f",
      ),
    ] {
    let field = { ..original.field_data[0], name: "stress", dtype, data: bits, }
    let grid = { ..original, field_data: [field], }
    assert_eq(decode(encode(grid)).field_data[0].data, bits)
    let diagnostic = try {
      ignore(encode(grid, ascii=true))
      ""
    } catch {
      e => e.to_string()
    }
    assert_true(diagnostic.contains("stress") && diagnostic.contains("binary"))
  }
}

///|
test "IdType marker on original cell IDs survives both output modes and extraction" {
  let xml = triangle_xml().replace(
    old="</CellData>",
    new="<DataArray type=\"Int64\" IdType=\"1\" Name=\"vtkOriginalCellIds\">9007199254740993</DataArray></CellData>",
  )
  let grid = decode(@utf8.encode(xml)).extract_cells([0])
  for ascii in [true, false] {
    let output = encode(grid, ascii~)
    assert_true(@utf8.decode(output).contains("IdType=\"1\""))
    let ids = decode(output).cell_data[1]
    assert_eq(ids.dtype, "Int64")
    assert_eq(ids.to_ascii(), "9007199254740993")
  }
}

///|
test "reject ambiguous or unsupported topology and inconsistent tuple counts" {
  for
    (before, after) in [
      ("Name=\"offsets\"", "Name=\"types\""),
      (
        "</Cells>", "<DataArray type=\"Int32\" Name=\"faces\" format=\"ascii\">3 0 1 2</DataArray></Cells>",
      ),
      ("NumberOfPoints=\"3\"", "NumberOfPoints=\"9\""),
      ("NumberOfCells=\"1\"", "NumberOfCells=\"2\""),
      ("NumberOfTuples=\"1\"", "NumberOfTuples=\"2\""),
      ("</Piece>", "</Piece><Piece/>"),
      (
        "Name=\"connectivity\"", "Name=\"connectivity\" NumberOfComponents=\"3\"",
      ),
      ("<Cells>", "<CellsExtra>"),
      ("13 -2 5", "13 -2"),
      ("Name=\"force\"", "Name=\"force\" ComponentName3=\"east\""),
      ("Name=\"force\"", "Name=\"force\" ComponentNameX=\"east\""),
      ("<UnstructuredGrid>", "<UnstructuredGrid TimeValues=\"0 1\">"),
      ("Name=\"step\"", "Name=\"step\" TimeStep=\"0\""),
      ("type=\"UInt8\" Name=\"types\"", "type=\"Float32\" Name=\"types\""),
    ] {
    let xml = triangle_xml().replace(old=before, new=after)
    let rejected = try {
      ignore(decode(@utf8.encode(xml)))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}
