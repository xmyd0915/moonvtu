///|
fn ip_grid() -> @model.Grid raise {
  let g = mixed_grid()
  let metadata : @model.DataArray = {
    name: "IntegrationPointMetaData",
    dtype: "Int8",
    components: 1,
    component_names: Map([]),
    id_type: false,
    data: b"{\"integration_point_arrays\":[{\"integration_order\":2,\"name\":\"sigma_ip\",\"number_of_components\":2}]}",
  }
  let stress = @model.DataArray::from_ascii(
    "sigma_ip", "UInt8", 2, "0 1 2 3 4 5 6 7 10 11 12 13 14 15 16 17 20 21 22 23 24 25 26 27",
  )
  {
    ..g,
    types: [9, 9, 9],
    offsets: [4, 8, 12],
    connectivity: [0, 1, 2, 3, 1, 2, 3, 4, 0, 3, 4, 5],
    field_data: [stress, metadata, g.field_data[0]],
  }
}

///|
test "OpenGeoSys extraction preserves cell blocks, local IP order and global metadata" {
  let g = ip_grid()
  let reordered = g.extract_cells([2, 0])
  assert_eq(
    reordered.field_data[0].to_ascii(),
    "20 21 22 23 24 25 26 27 0 1 2 3 4 5 6 7",
  )
  let repeated = g.extract_cells([1, 1])
  assert_eq(
    repeated.field_data[0].to_ascii(),
    "10 11 12 13 14 15 16 17 10 11 12 13 14 15 16 17",
  )
  let material = g.extract_material("9007199254740993")
  assert_eq(material.field_data[0].to_ascii(), "10 11 12 13 14 15 16 17")
  let empty = g.extract_cells([]).extract_cells([])
  assert_eq(empty.field_data[0].data, b"")
  assert_eq(empty.field_data[0].components, 2)
  assert_eq(empty.field_data[1].data, g.field_data[1].data)
  assert_eq(empty.field_data[2].data, g.field_data[2].data)
}

///|
test "OpenGeoSys regular elements use cell-specific Gauss point counts in a mixed grid" {
  let g = ip_grid()
  let field = @model.DataArray::from_ascii(
    "sigma_ip", "UInt8", 2, "0 1 2 3 4 5 6 7 10 11 12 13 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35",
  )
  let mixed = {
    ..g,
    types: [9, 3, 12],
    offsets: [4, 6, 14],
    connectivity: [0, 1, 2, 3, 2, 3, 0, 1, 2, 3, 4, 5, 1, 0],
    field_data: [field, g.field_data[1]],
  }
  let subset = mixed.extract_cells([2, 1])
  assert_eq(
    subset.field_data[0].to_ascii(),
    "20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 10 11 12 13",
  )
}

///|
test "OpenGeoSys extraction refuses inconsistent metadata and unsupported cell layouts" {
  let g = ip_grid()
  let field = g.field_data[0]
  let meta = g.field_data[1]
  for
    invalid in [
      { ..g, field_data: [{ ..field, name: "temperature", }, meta], },
      { ..g, field_data: [{ ..field, components: 1, }, meta], },
      { ..g, field_data: [{ ..field, data: b"xy", }, meta], },
      { ..g, field_data: [{ ..field, data: field.data + b"xy", }, meta], },
      { ..g, field_data: [field, { ..meta, data: b"{}", }], },
      { ..g, field_data: [field, { ..meta, data: b"\xff", }], },
      { ..g, types: [7, 9, 9], },
    ] {
    @test.assert_raise(() => invalid.extract_cells([]))
  }
}

///|
test "triangular quadrature follows the selected cells in a mixed triangle and quad mesh" {
  let g = mixed_grid()
  for spec in [(1, 1, 1), (2, 3, 4), (3, 4, 9), (4, 7, 16)] {
    let (order, tri, quad) = spec
    let metadata : @model.DataArray = {
      ..ip_grid().field_data[1],
      data: @utf8.encode(
        "{\"integration_point_arrays\":[{\"name\":\"stress\",\"number_of_components\":1,\"integration_order\":\{order}}]}",
      ),
    }
    let values = Bytes::makei(tri + quad + tri, i => i.to_byte())
    let source = {
      ..g,
      types: [5, 9, 5],
      offsets: [3, 7, 10],
      connectivity: [0, 1, 2, 1, 2, 3, 4, 2, 4, 5],
      field_data: [
        { ..g.field_data[0], name: "stress", dtype: "UInt8", data: values, },
        metadata,
      ],
    }
    let selected = source.extract_cells([2, 0, 2])
    let first = values[:tri].to_owned()
    let last = values[tri + quad:].to_owned()
    assert_eq(selected.field_data[0].data, last + first + last)
  }
}
