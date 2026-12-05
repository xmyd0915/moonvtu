///|
fn mixed_grid() -> @model.Grid raise {
  {
    points: @model.DataArray::from_ascii(
      "Points", "Float64", 3, "0 0 0 1 0 0 2 0 0 3 0 0 4 0 0 5 0 0",
    ),
    connectivity: [0, 2, 1, 4, 0, 2, 1, 3, 4],
    offsets: [3, 5, 9],
    types: [5, 3, 10],
    point_data: [
      @model.DataArray::from_ascii(
        "uv", "Int16", 2, "0 10 1 11 2 12 3 13 4 14 5 15",
      ),
    ],
    cell_data: [
      @model.DataArray::from_ascii("attribute", "Int16", 1, "1 2 3"),
      @model.DataArray::from_ascii(
        "material", "UInt64", 1, "9007199254740992 9007199254740993 18446744073709551615",
      ),
      @model.DataArray::from_ascii("flux", "UInt8", 2, "0 20 1 21 2 22"),
    ],
    field_data: [@model.DataArray::from_ascii("time", "Float32", 1, "1.25")],
    point_roles: { "TCoords": "uv" },
    cell_roles: { "Scalars": "material" },
  }
}

///|
test "grid rejects manually constructed invalid coordinate and field metadata" {
  let grid = mixed_grid()
  let coordinates = { ..grid, points: { ..grid.points, id_type: true, }, }
  @test.assert_raise(() => coordinates.validate())
  let field = { ..grid.field_data[0], component_names: { 1: "absent" }, }
  let globals = { ..grid, field_data: [field], }
  @test.assert_raise(() => globals.validate())
}

///|
test "mixed cell extraction preserves requested order and the local corner ordering" {
  let g = mixed_grid().extract_cells([2, 0])
  g.validate()
  assert_eq(g.types, [10, 5])
  assert_eq(g.offsets, [4, 7])
  assert_eq(g.connectivity, [0, 1, 2, 3, 4, 0, 1])
  assert_eq(g.points.to_ascii(), "2 0 0 1 0 0 3 0 0 4 0 0 0 0 0")
  assert_eq(g.point_data[0].to_ascii(), "2 12 1 11 3 13 4 14 0 10")
  assert_eq(g.cell_data[1].to_ascii(), "18446744073709551615 9007199254740992")
  assert_eq(g.cell_data[2].to_ascii(), "2 22 0 20")
  assert_eq(g.field_data[0].to_ascii(), "1.25")
  assert_eq(g.point_roles.get("TCoords"), Some("uv"))
  assert_eq(g.cell_roles.get("Scalars"), Some("material"))
}

///|
test "material selection keeps precise IDs, honors field priority and exposes empty results" {
  let g = mixed_grid()
  assert_eq(g.extract_material("9007199254740993").types, [3])
  assert_eq(g.extract_material("18446744073709551615").types, [10])
  assert_eq(g.extract_material("+0002", field="attribute").types, [3])
  let empty = g.extract_material("1")
  empty.validate()
  assert_eq(empty.points.data.length(), 0)
  assert_eq(empty.cell_data[0].data.length(), 0)
  assert_eq(empty.point_data[0].data.length(), 0)
  assert_eq(empty.field_data[0].data, g.field_data[0].data)
  let fallback = { ..g, cell_data: [g.cell_data[0]], cell_roles: {}, }
  assert_eq(fallback.extract_material("3").types, [10])
  @test.assert_raise(() => g.extract_material("1", field="missing"))
  @test.assert_raise(() => g.extract_material("1", field="flux"))
  @test.assert_raise(() => g.extract_material("1.5"))
}

///|
test "floating material field compares exactly to integral decimal selectors" {
  let g = mixed_grid()
  let field = @model.DataArray::from_ascii(
    "material", "Float64", 1, "9007199254740992 -2 1.5",
  )
  let g = { ..g, cell_data: [field], }
  assert_eq(g.extract_material("9007199254740992").types, [5])
  assert_eq(g.extract_material("9007199254740993").types, [])
  assert_eq(g.extract_material("-2").types, [3])
}

///|
test "validation checks all point IDs, arities, tuple counts and offsets" {
  let g = mixed_grid()
  for
    invalid in [
      { ..g, types: [3, 3, 10], },
      { ..g, types: [42, 3, 10], },
      { ..g, offsets: [3, 5], },
      { ..g, offsets: [3, 2, 9], },
      { ..g, offsets: [3, 5, 10], },
      { ..g, connectivity: [0, 2, 1, 4, 0, 2, 1, 3, -1], },
      { ..g, connectivity: [0, 2, 1, 4, 0, 2, 1, 3, 6], },
      { ..g, connectivity: [0, 2, 1, 4, 0, 2, 1, 3, 4, 5], },
      { ..g, points: { ..g.points, components: 2, }, },
      { ..g, point_data: [g.point_data[0], g.point_data[0]], },
      { ..g, cell_data: [g.point_data[0]], cell_roles: {}, },
      { ..g, field_data: [g.field_data[0], g.field_data[0]], },
      { ..g, cell_roles: { "Scalars": "missing" }, },
    ] {
    @test.assert_raise(() => invalid.validate())
  }
  @test.assert_raise(() => g.extract_cells([-1]))
  @test.assert_raise(() => g.extract_cells([3]))
}
