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
      ("Name=\"force\"", "Name=\"force\" ComponentName0=\"east\""),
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
