///|
/// A single unstructured grid. Offsets are exclusive ends in connectivity.
/// Point and cell roles map VTK XML attributes (such as Scalars) to array names.
pub(all) struct Grid {
  points : DataArray
  connectivity : Array[Int32]
  offsets : Array[Int32]
  types : Array[Int32]
  point_data : Array[DataArray]
  cell_data : Array[DataArray]
  point_roles : Map[String, String]
  cell_roles : Map[String, String]
  field_data : Array[DataArray]
}

///|
/// VTK linear cell IDs 0–16, including the variable-arity polyvertex,
/// polyline, triangle strip, and polygon. Faces-based polyhedra and
/// higher-order cells require additional layout rules.
fn check_arity(kind : Int32, n : Int32, cell : Int32) -> Unit raise {
  let valid = match kind {
    0 => n == 0
    1 => n == 1
    2 => n >= 1
    3 => n == 2
    4 => n >= 2
    5 => n == 3
    6 | 7 => n >= 3
    8 | 9 | 10 => n == 4
    11 | 12 => n == 8
    13 => n == 6
    14 => n == 5
    15 => n == 10
    16 => n == 12
    _ =>
      fail(
        "Unsupported VTK cell type \{kind} at cell \{cell}; supported linear types are 0 through 16",
      )
  }
  guard valid else {
    fail("Cell \{cell} has \{n} point IDs, invalid for VTK cell type \{kind}")
  }
}

///|
fn validate_fields(
  fields : Array[DataArray],
  association : String,
  count : Int32?,
  roles : Map[String, String],
) -> Unit raise {
  let names : Map[String, Bool] = Map([])
  for field in fields {
    guard field.name != "" else { fail("Unnamed array in \{association}") }
    guard !names.contains(field.name) else {
      fail("Duplicate array '\{field.name}' in \{association}")
    }
    names[field.name] = true
    let tuples = field.data.length() / field.validated_stride()
    if count is Some(expected) && tuples != expected {
      fail(
        "Array '\{field.name}' in \{association} has \{tuples} tuples, expected \{expected}",
      )
    }
  }
  for role, name in roles {
    guard names.contains(name) else {
      fail(
        "Active \{association} role '\{role}' refers to missing array '\{name}'",
      )
    }
  }
}

///|
/// Check numeric layouts, named fields, active roles and VTK linear cells (IDs 0–16).
pub fn Grid::validate(self : Grid) -> Unit raise {
  guard self.points.components == 3 else {
    fail("Points must contain three components per tuple")
  }
  let points = self.points.data.length() / self.points.validated_stride()
  let cells = self.types.length()
  guard self.offsets.length() == cells else {
    fail("Cell types and offsets have different lengths")
  }
  let mut previous = 0
  for i in 0..<cells {
    let end = self.offsets[i]
    guard end >= previous && end <= self.connectivity.length() else {
      fail("Invalid connectivity offset \{end} at cell \{i}")
    }
    check_arity(self.types[i], end - previous, i)
    previous = end
  }
  guard previous == self.connectivity.length() else {
    fail("Connectivity has entries after the last cell")
  }
  for i, id in self.connectivity {
    guard id >= 0 && id < points else {
      fail(
        "Point ID \{id} at connectivity index \{i} is outside the point array",
      )
    }
  }
  validate_fields(self.point_data, "PointData", Some(points), self.point_roles)
  validate_fields(self.cell_data, "CellData", Some(cells), self.cell_roles)
  validate_fields(self.field_data, "FieldData", None, {})
}

///|
fn DataArray::take_tuples(
  self : DataArray,
  ids : Array[Int32],
) -> DataArray raise {
  let stride = self.tuple_stride()
  guard ids.length() <= 2147483647 / stride else {
    fail("Selected data for '\{self.name}' exceeds the addressable byte length")
  }
  let out = @buffer.Buffer(capacity=ids.length() * stride)
  for id in ids {
    let start = id * stride
    out.write_bytesview(self.data[start:start + stride])
  }
  { ..self, data: out.to_bytes(), }
}

///|
/// Select cells in the requested order. Point IDs follow first use in the result.
/// Global FieldData survives unchanged. OpenGeoSys integration-point fields
/// declared in IntegrationPointMetaData follow the cells. Orders 1–4 on
/// lines, triangles, quadrilaterals and hexahedra are supported, including mixtures.
pub fn Grid::extract_cells(self : Grid, indices : Array[Int32]) -> Grid raise {
  self.validate()
  self.select_validated(indices)
}

///|
fn Grid::select_validated(self : Grid, indices : Array[Int32]) -> Grid raise {
  let point_ids = []
  let point_map : Map[Int32, Int32] = Map([])
  let connectivity = []
  let offsets = []
  let types = []
  for id in indices {
    guard id >= 0 && id < self.types.length() else {
      fail("Requested cell index \{id} is outside the grid")
    }
    let start = if id == 0 { 0 } else { self.offsets[id - 1] }
    let end = self.offsets[id]
    guard connectivity.length() <= 2147483647 - (end - start) else {
      fail("Selected connectivity exceeds the index range")
    }
    for j in start..<end {
      let old = self.connectivity[j]
      let new_id = point_map.get_or_init(old, () => {
        let next = point_ids.length()
        point_ids.push(old)
        next
      })
      connectivity.push(new_id)
    }
    offsets.push(connectivity.length())
    types.push(self.types[id])
  }
  {
    points: self.points.take_tuples(point_ids),
    connectivity,
    offsets,
    types,
    point_data: self.point_data.map(a => a.take_tuples(point_ids)),
    cell_data: self.cell_data.map(a => a.take_tuples(indices)),
    field_data: self.select_field_data(indices),
    point_roles: self.point_roles.copy(),
    cell_roles: self.cell_roles.copy(),
  }
}

///|
/// Parse the sign and magnitude separately so that the complete UInt64 range
/// and the Int64 minimum are both available for exact material comparisons.
fn material_id(text : String) -> (Bool, UInt64) raise {
  let (negative, digits) = match text[:] {
    ['-', .. rest] => (true, rest)
    ['+', .. rest] => (false, rest)
    rest => (false, rest)
  }
  let magnitude = @string.parse_uint64(digits, radix=10) catch {
    _ =>
      fail(
        "Invalid material ID '\{text}'; expected a decimal integer with a 64-bit magnitude",
      )
  }
  (negative && magnitude != 0UL, magnitude)
}

///|
fn float_matches(v : Double, negative : Bool, magnitude : UInt64) -> Bool {
  if !v.is_finite() || v.trunc() != v || (v < 0) != negative {
    return false
  }
  let absolute = v.abs()
  // 2^64 is representable in binary64. Compare before any conversion to UInt64.
  absolute < 18446744073709551616.0 && absolute.to_uint64() == magnitude
}

///|
fn Scalar::matches_id(
  self : Scalar,
  negative : Bool,
  magnitude : UInt64,
) -> Bool {
  match self {
    Signed(v) if v < 0 =>
      negative && 0UL - v.reinterpret_as_uint64() == magnitude
    Signed(v) => !negative && v.reinterpret_as_uint64() == magnitude
    Unsigned(v) => !negative && v == magnitude
    Single(v) => float_matches(v.to_double(), negative, magnitude)
    Real(v) => float_matches(v, negative, magnitude)
  }
}

///|
/// Select the exact decimal integer ID from scalar CellData. By default,
/// Look for "material", "attribute", then OpenGeoSys "MaterialIDs". Floating labels match only if
/// their represented value is integral and equal to the requested ID.
pub fn Grid::extract_material(
  self : Grid,
  id : String,
  field? : String,
) -> Grid raise {
  self.validate()
  let (negative, magnitude) = material_id(id)
  let field_index = match field {
    Some(name) => self.cell_data.search_by(a => a.name == name)
    None =>
      for name in ["material", "attribute", "MaterialIDs"] {
        if self.cell_data.search_by(a => a.name == name) is Some(i) {
          break Some(i)
        }
      } nobreak {
        None
      }
  }
  guard field_index is Some(index) else {
    match field {
      Some(name) => fail("No CellData array named '\{name}'")
      None =>
        fail(
          "No material, attribute or MaterialIDs cell array; use --field to choose a material array",
        )
    }
  }
  let labels = self.cell_data[index]
  guard labels.components == 1 else {
    fail("Material field '\{labels.name}' must be scalar")
  }
  let width = scalar_width(labels.dtype)
  let indices = []
  for i in 0..<self.types.length() {
    if labels.scalar_at(i * width).matches_id(negative, magnitude) {
      indices.push(i)
    }
  }
  self.select_validated(indices)
}
