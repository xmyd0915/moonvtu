///|
fn example() -> Unit raise {
  let grid : @vtu.Grid = {
    points: @vtu.DataArray::from_ascii(
      "Points", "Float64", 3, "0 0 0 1 0 0 0 1 0 1 1 0 2 0 0",
    ),
    connectivity: [0, 1, 2, 1, 4, 3, 2],
    offsets: [3, 7],
    types: [5, 9],
    point_data: [
      @vtu.DataArray::from_ascii("temperature", "Float64", 1, "20 22 25 24 23"),
    ],
    cell_data: [@vtu.DataArray::from_ascii("material", "Int32", 1, "3 7")],
    point_roles: { "Scalars": "temperature" },
    cell_roles: { "Scalars": "material" },
    field_data: [],
  }
  let material_seven = grid.extract_material("7")
  let saved = @vtu.encode(material_seven)
  let reopened = @vtu.decode(saved)
  println("material " + reopened.cell_data[0].to_ascii())
  println("corner temperatures " + reopened.point_data[0].to_ascii())
}

///|
fn main {
  example() catch {
    err => abort(err.to_string())
  }
}
