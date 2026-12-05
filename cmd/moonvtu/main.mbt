///|
let usage : String =
  #|MoonVTU — read and filter VTK XML unstructured grids
  #|  moonvtu inspect INPUT
  #|  moonvtu field INPUT point|cell|integration NAME
  #|  moonvtu extract INPUT OUTPUT --material ID [--field NAME] [--ascii] [--force]
  #|  moonvtu convert INPUT OUTPUT [--ascii] [--force]
  #|  moonvtu --version
  #|  moonvtu --licenses  (standalone Node.js file)
  #|
  #|inspect prints JSON and field prints CSV. Integration fields include cell_id and ip_id.
  #|Grid outputs use zlib compression by default.
  #|extract looks for material, attribute, then MaterialIDs. Use --field for another name.

///|
fn field_info(field : @model.DataArray) -> Json {
  { "name": field.name, "type": field.dtype, "components": field.components }
}

///|
fn point_count(grid : @model.Grid) -> Int32 raise {
  grid.points.data.length() / @model.scalar_width(grid.points.dtype) / 3
}

///|
fn inspect_grid(grid : @model.Grid) -> Json raise {
  let count = point_count(grid)
  {
    "points": count,
    "cells": grid.types.length(),
    "point_fields": grid.point_data.map(field_info),
    "cell_fields": grid.cell_data.map(field_info),
    "global_fields": grid.field_data.map(field_info),
  }
}

///|
fn csv_label(name : String) -> String {
  if name.contains(",") ||
    name.contains("\"") ||
    name.contains("\n") ||
    name.contains("\r") {
    "\"" + name.replace_all(old="\"", new="\"\"") + "\""
  } else {
    name
  }
}

///|
fn print_field_header(field : @model.DataArray, header : Array[String]) -> Unit {
  let name = field.name
  for c in 0..<field.components {
    let column = match field.component_names.get(c) {
      Some(label) => "\{name}[\{label}]"
      None if field.components == 1 => name
      _ => "\{name}[\{c}]"
    }
    header.push(csv_label(column))
  }
  println(header.join(","))
}

///|
fn print_field_tuple(
  field : @model.DataArray,
  index : Int32,
  row : Array[String],
) -> Unit raise {
  for component in 0..<field.components {
    row.push(field.value_text(index * field.components + component))
  }
  println(row.join(","))
}

///|
fn print_field(
  grid : @model.Grid,
  association : String,
  name : String,
) -> Unit raise {
  if association == "integration" {
    let (field, ends) = grid.integration_point_field(name)
    print_field_header(field, ["cell_id", "ip_id"])
    let mut start = 0
    for cell, end in ends {
      for tuple in start..<end {
        print_field_tuple(field, tuple, [
          cell.to_string(),
          (tuple - start).to_string(),
        ])
      }
      start = end
    }
    return
  }
  let (fields, count, header) = match association {
    "point" => (grid.point_data, point_count(grid), ["point_id", "x", "y", "z"])
    "cell" => (grid.cell_data, grid.types.length(), ["cell_id"])
    _ => fail("choose point, cell or integration for the field association")
  }
  guard fields.search_by(f => f.name == name) is Some(index) else {
    fail("no " + association + " field named " + name)
  }
  let field = fields[index]
  print_field_header(field, header)
  for i in 0..<count {
    let row = [i.to_string()]
    if association == "point" {
      for c in 0..<3 {
        row.push(grid.points.value_text(i * 3 + c))
      }
    }
    print_field_tuple(field, i, row)
  }
}

///|
fn run(args : Array[String]) -> Unit raise {
  match args {
    [] | ["--help"] | ["-h"] => {
      println(usage)
      return
    }
    ["--version"] => {
      println("0.2.1")
      return
    }
    ["inspect", path] => {
      println(inspect_grid(@vtu.decode(load(path))).stringify())
      return
    }
    ["field", path, association, name] => {
      print_field(@vtu.decode(load(path)), association, name)
      return
    }
    _ => ()
  }
  guard args.length() >= 3 && (args[0] == "convert" || args[0] == "extract") else {
    fail("invalid command or arguments; see --help")
  }
  let extract = args[0] == "extract"
  let mut material : String? = None
  let mut field : String? = None
  let mut ascii = false
  let mut replace = false
  let mut i = 3
  while i < args.length() {
    match args[i] {
      "--ascii" => ascii = true
      "--force" => replace = true
      "--material" if extract && material is None && i + 1 < args.length() => {
        i = i + 1
        material = Some(args[i])
      }
      "--field" if extract && field is None && i + 1 < args.length() => {
        i = i + 1
        field = Some(args[i])
      }
      option => fail("unexpected or incomplete option " + option)
    }
    i = i + 1
  }
  if extract && material is None {
    fail("extract requires --material ID")
  }
  let grid = @vtu.decode(load(args[1]))
  let selected = match (material, field) {
    (Some(id), Some(name)) => grid.extract_material(id, field=name)
    (Some(id), None) => grid.extract_material(id)
    _ => grid
  }
  let error = publish_file(
    args[1],
    args[2],
    @vtu.encode(selected, ascii~),
    replace,
  )
  guard error.is_empty() else { fail(error) }
}

///|
fn main {
  run(@env.args()[2:].to_owned()) catch {
    Failure(message) =>
      match message.split_once(" FAILED: ") {
        Some((location, detail)) if location.contains(".mbt:") =>
          command_error(detail.to_owned())
        _ => command_error(message)
      }
    e => command_error(e.to_string())
  }
}
