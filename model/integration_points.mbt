///|
#derive(FromJson)
priv struct IntegrationPointField {
  name : String
  number_of_components : Int32
  integration_order : Int32
}

///|
#derive(FromJson)
priv struct IntegrationPointMetadata {
  integration_point_arrays : Array[IntegrationPointField]
}

///|
/// OpenGeoSys uses tensor-product quadrature on regular cells and distinct
/// triangle rules. The cumulative tuple ends follow the source cell order.
fn integration_point_ends(
  types : Array[Int32],
  order : Int32,
) -> Array[Int32] raise {
  let triangle_points = match order {
    1 => 1
    2 => 3
    3 => 4
    4 => 7
    _ =>
      fail(
        "Unsupported OpenGeoSys integration order \{order}; supported orders are 1 through 4",
      )
  }
  let mut end = 0
  types.map(kind => {
    let count = match kind {
      3 => order
      5 => triangle_points
      9 => order * order
      12 => order * order * order
      _ =>
        fail(
          "Unsupported OpenGeoSys integration-point layout for VTK cell type \{kind}",
        )
    }
    guard end <= 2147483647 - count else {
      fail("Integration-point count exceeds the index range")
    }
    end += count
    end
  })
}

///|
fn DataArray::select_integration_points(
  self : DataArray,
  ends : Array[Int32],
  indices : Array[Int32],
) -> DataArray raise {
  let stride = self.tuple_stride()
  let out = @buffer.Buffer()
  for cell in indices {
    let start = if cell == 0 { 0 } else { ends[cell - 1] * stride }
    let end = ends[cell] * stride
    guard out.length() <= 2147483647 - (end - start) else {
      fail(
        "Selected integration-point field '\{self.name}' exceeds the addressable byte length",
      )
    }
    out.write_bytesview(self.data[start:end])
  }
  { ..self, data: out.to_bytes(), }
}

///|
fn Grid::integration_point_layouts(
  self : Grid,
  only? : String,
) -> Array[(Int32, Array[Int32])] raise {
  let fields = self.field_data
  guard fields.search_by(f => f.name == "IntegrationPointMetaData")
    is Some(index) else {
    return []
  }
  let source = fields[index]
  guard source.components == 1 && source.dtype is ("Int8" | "UInt8") else {
    fail(
      "OpenGeoSys IntegrationPointMetaData must be a one-component byte array",
    )
  }
  let metadata : IntegrationPointMetadata = @json.from_json(
    @json.parse(@utf8.decode(source.data), reject_duplicate_keys=true),
  ) catch {
    e => fail("Invalid OpenGeoSys IntegrationPointMetaData: \{e}")
  }
  let by_name : Map[String, Int32] = Map([])
  for i, field in fields {
    if i != index {
      by_name[field.name] = i
    }
  }
  let layouts : Map[Int32, Array[Int32]] = Map([])
  let result = []
  for declared in metadata.integration_point_arrays {
    if only is Some(name) && declared.name != name {
      continue
    }
    guard by_name.get(declared.name) is Some(i) else {
      fail(
        "Missing or repeated OpenGeoSys integration-point array '\{declared.name}'",
      )
    }
    by_name.remove(declared.name)
    let field = fields[i]
    guard declared.number_of_components == field.components else {
      fail(
        "Component count for '\{field.name}' differs from OpenGeoSys IntegrationPointMetaData",
      )
    }
    let order = declared.integration_order
    let ends = match layouts.get(order) {
      Some(ends) => ends
      None => {
        let ends = integration_point_ends(self.types, order)
        layouts[order] = ends
        ends
      }
    }
    let expected = if ends.is_empty() { 0 } else { ends[ends.length() - 1] }
    let actual = field.data.length() / field.tuple_stride()
    guard actual == expected else {
      fail(
        "OpenGeoSys field '\{field.name}' contains \{actual} integration points; the mesh and quadrature require \{expected}",
      )
    }
    result.push((i, ends))
  }
  result
}

///|
/// Read a named OpenGeoSys integration-point field and the exclusive end
/// tuple index of each cell. The first cell starts at zero. For subsequent
/// cells, the preceding end is the start. Tuple indices count whole samples
/// regardless of the field's component count.
pub fn Grid::integration_point_field(
  self : Grid,
  name : String,
) -> (DataArray, Array[Int32]) raise {
  self.validate()
  guard self.integration_point_layouts(only=name) is [(index, ends)] else {
    fail("No declared OpenGeoSys integration-point field named '\{name}'")
  }
  (self.field_data[index], ends)
}

///|
fn Grid::select_field_data(
  self : Grid,
  indices : Array[Int32],
) -> Array[DataArray] raise {
  let fields = self.field_data.copy()
  for layout in self.integration_point_layouts() {
    let (i, ends) = layout
    fields[i] = fields[i].select_integration_points(ends, indices)
  }
  fields
}
