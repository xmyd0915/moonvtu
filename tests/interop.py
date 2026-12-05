"""Compare the built MoonVTU CLI to independent VTK and meshio readers/writers.

Install tests/requirements.txt, build dist/moonvtu.cjs, then run
python tests/interop.py [--cli downloaded.cjs] [--report report.json].
Only temporary fixtures are rewritten.
"""

import argparse
import base64
from collections import Counter
import csv
from dataclasses import dataclass
import hashlib
import io
import json
from pathlib import Path
import platform
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

import meshio
import numpy as np
import vtk
from vtkmodules.util.numpy_support import numpy_to_vtk, vtk_to_numpy
from vtk_formats import check_native_formats


ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "dist" / "moonvtu.cjs"
DATA = ROOT / "tests" / "data"


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def moon(*args, expect_error=False):
    result = subprocess.run(["node", str(CLI), *map(str, args)], text=True,
                            encoding="utf-8", capture_output=True)
    if expect_error:
        check(result.returncode != 0, f"moonvtu {args[0]} unexpectedly succeeded")
        return result.stderr.strip()
    if result.returncode:
        raise RuntimeError(f"moonvtu {args[0]} failed ({result.returncode}): {result.stderr.strip()}")
    return result.stdout


def tuples(array):
    a = np.asarray(array)
    return a.reshape(-1, 1) if a.ndim == 1 else a


@dataclass
class Grid:
    points: np.ndarray
    types: list
    cells: list
    point_data: dict
    cell_data: dict
    field_data: dict


def read_meshio(path):
    mesh = meshio.read(path)
    return Grid(mesh.points, [b.type for b in mesh.cells for _ in b.data],
                [c for b in mesh.cells for c in b.data],
                {k: tuples(v) for k, v in mesh.point_data.items()},
                {k: tuples(np.concatenate(blocks)) for k, blocks in mesh.cell_data.items()},
                {k: tuples(v) for k, v in mesh.field_data.items()})


def vtk_grid(path):
    reader = vtk.vtkXMLUnstructuredGridReader()
    reader.SetFileName(str(path))
    reader.Update()
    check(reader.GetErrorCode() == 0, f"VTK failed to read {path.name}")
    return reader.GetOutput()


def vtk_arrays(attributes):
    return {attributes.GetArrayName(i): tuples(vtk_to_numpy(attributes.GetArray(i)))
            for i in range(attributes.GetNumberOfArrays())}


def read_vtk(path):
    grid = vtk_grid(path)
    grid_cells = grid.GetCells()
    offsets = vtk_to_numpy(grid_cells.GetOffsetsArray())
    connectivity = vtk_to_numpy(grid_cells.GetConnectivityArray())
    return Grid(vtk_to_numpy(grid.GetPoints().GetData()),
                vtk_to_numpy(grid.GetCellTypesArray()).tolist(),
                [connectivity[i:j] for i, j in zip(offsets, offsets[1:])],
                vtk_arrays(grid.GetPointData()), vtk_arrays(grid.GetCellData()),
                vtk_arrays(grid.GetFieldData()))


READERS = {"VTK": read_vtk, "meshio": read_meshio}


def same(actual, expected, context):
    # Byte order is a serialization choice. Scalar class, width, shape and values matter.
    check(actual.dtype.newbyteorder("=") == expected.dtype.newbyteorder("="),
          f"{context}: {actual.dtype} != {expected.dtype}")
    np.testing.assert_array_equal(actual, expected, err_msg=context)


def check_fields(actual, expected, indices, context):
    check(actual.keys() == expected.keys(), f"{context}: {actual.keys()} != {expected.keys()}")
    for name, values in expected.items():
        same(actual[name], values[indices], f"{context}/{name}")


def expected_global_fields(grid, indices):
    fields = dict(grid.field_data)
    if indices is None or "IntegrationPointMetaData" not in fields:
        return fields
    # Both public OGS result files have one shape and second-order quadrature.
    # The layouts below are fixed properties of those reference datasets.
    definitions = json.loads(fields["IntegrationPointMetaData"].tobytes())["integration_point_arrays"]
    types = set(grid.types)
    if types in ({vtk.VTK_TRIANGLE}, {"triangle"}):
        points_per_cell = 3
    else:
        check(types in ({vtk.VTK_QUAD}, {"quad"}), "unknown OGS reference dataset")
        points_per_cell = 4
    rows = (points_per_cell * np.asarray(indices)[:, None] + np.arange(points_per_cell)).ravel()
    for entry in definitions:
        name = entry["name"]
        check(entry["integration_order"] == 2 and
              fields[name].shape == (len(grid.cells) * points_per_cell, entry["number_of_components"]),
              f"unexpected OGS quadrature layout for {name}")
        fields[name] = fields[name][rows]
    return fields


def compare(before, after, indices, reader, context):
    """Trace every output corner and field tuple back to its original point or cell."""
    if indices is None:
        original_cells = range(len(before.cells))
        point_ids = np.arange(len(before.points))
    else:
        original_cells = indices
        lookup = {tuple(xyz): i for i, xyz in enumerate(before.points)}
        check(len(lookup) == len(before.points), f"{context}: ambiguous source coordinates")
        point_ids = np.array([lookup[tuple(xyz)] for xyz in after.points], dtype=np.intp)
        first_use = list(dict.fromkeys(int(p) for i in original_cells for p in before.cells[i]))
        # meshio presents its own local wedge order. First-use numbering follows VTK corners.
        np.testing.assert_array_equal(
            point_ids if reader == "VTK" else np.sort(point_ids),
            first_use if reader == "VTK" else sorted(first_use), err_msg=context)

    same(after.points, before.points[point_ids], f"{context}/coordinates")
    check(after.types == [before.types[i] for i in original_cells], f"{context}/cell types")
    check(len(after.cells) == len(original_cells), f"{context}/cell count")
    for i, old in enumerate(original_cells):
        corners = after.cells[i]
        check(np.all(corners >= 0) and np.all(corners < len(point_ids)), f"{context}/corner ID")
        if not np.array_equal(point_ids[corners], before.cells[old]):
            raise AssertionError(f"{context}: ordered corners differ for source cell {old}")
    check_fields(after.point_data, before.point_data, point_ids, f"{context}/PointData")
    check_fields(after.cell_data, before.cell_data, list(original_cells), f"{context}/CellData")
    check_fields(after.field_data, expected_global_fields(before, indices), slice(None),
                 f"{context}/FieldData")


def histogram(values):
    return {str(k): int(v) for k, v in sorted(Counter(values).items())}


def facts(grid):
    def schema(fields):
        return {k: {"type": v.dtype.name, "tuples": len(v), "components": v.shape[1]}
                for k, v in fields.items()}
    result = {"points": len(grid.points), "cells": len(grid.cells),
              "cell_types": histogram(grid.types), "point_fields": schema(grid.point_data),
              "cell_fields": schema(grid.cell_data), "global_fields": schema(grid.field_data)}
    for key in ("MaterialIDs", "material", "attribute"):
        if key in grid.cell_data:
            result.setdefault("material_histograms", {})[key] = histogram(grid.cell_data[key][:, 0])
    return result


def coalesced_mfem(source, folder):
    tree = ET.parse(source)
    piece = tree.find(".//Piece")
    first, second = piece.findall("CellData")
    first.extend(second.findall("DataArray"))
    piece.remove(second)
    output = folder / "independent-mfem-reference.vtu"
    tree.write(output, encoding="utf-8", xml_declaration=True)
    return output


def check_csv(path, location, name, expected, points=None):
    rows = list(csv.reader(io.StringIO(moon("field", path, location, name))))
    names = [name] if expected.shape[1] == 1 else [f"{name}[{i}]" for i in range(expected.shape[1])]
    position = ["x", "y", "z"] if points is not None else []
    check(rows[0] == [f"{location}_id", *position, *names], f"field header: {name}")
    np.testing.assert_array_equal([int(r[0]) for r in rows[1:]], np.arange(len(expected)))
    if points is not None:
        same(np.asarray([r[1:4] for r in rows[1:]], dtype=points.dtype), points, "CSV coordinates")
    same(np.asarray([r[1 + len(position):] for r in rows[1:]], dtype=expected.dtype),
         expected, f"CSV {name}")


def check_integration_csv(path, name, expected, per_cell, columns=None):
    rows = list(csv.reader(io.StringIO(moon("field", path, "integration", name))))
    if columns is None:
        columns = [name] if expected.shape[1] == 1 else [f"{name}[{i}]" for i in range(expected.shape[1])]
    check(rows[0] == ["cell_id", "ip_id", *columns], f"CSV integration header: {name}")
    positions = [(int(row[0]), int(row[1])) for row in rows[1:]]
    check(positions == [(cell, ip) for cell, count in enumerate(per_cell) for ip in range(count)],
          f"CSV integration-point identities: {name}")
    values = np.asarray([row[2:] for row in rows[1:]], dtype=expected.dtype).reshape(expected.shape)
    same(values, expected, f"CSV integration values: {name}")


def compression_blocks(output):
    # The first UInt32 word in a compressed inline header is the zlib block count.
    root = ET.parse(output).getroot()
    check(root.get("header_type") == "UInt32" and root.get("byte_order") == "LittleEndian" and
          root.get("compressor") == "vtkZLibDataCompressor", "compressed output header")
    return max(int.from_bytes(base64.b64decode(a.text.strip()[:8])[:4], "little")
               for a in root.iter("DataArray"))


def check_inspect(path, ref):
    result = json.loads(moon("inspect", path))
    check((result["points"], result["cells"]) == (len(ref.points), len(ref.cells)),
          f"inspect counts: {path.name}")
    for key, arrays in (("point_fields", ref.point_data), ("cell_fields", ref.cell_data),
                        ("global_fields", ref.field_data)):
        schema = {a["name"]: (a["type"].lower(), a["components"]) for a in result[key]}
        check(schema == {k: (v.dtype.name, v.shape[1]) for k, v in arrays.items()},
              f"inspect {key}: {path.name}")


def exercise(source, folder, report, *, oracle=None, selection=None, ascii_output=False,
             explicit_field=False, label=None):
    label = label or source.stem
    refs = {name: read(oracle or source) for name, read in READERS.items()}
    check_inspect(source, refs["VTK"])
    converted = folder / f"{label}-converted.vtu"
    moon("convert", source, converted, *(["--ascii"] if ascii_output else []))
    record = {"source": source.name, "source_sha256": hashlib.sha256(source.read_bytes()).hexdigest(),
              "source_mesh": facts(refs["meshio"]), "encoding": "ascii" if ascii_output else "zlib"}
    if not ascii_output:
        record["largest_output_array_blocks"] = compression_blocks(converted)
    for name, read in READERS.items():
        compare(refs[name], read(converted), None, name, f"{label}/{name}/convert")
    if selection:
        field, number = selection
        extracted = folder / f"{label}-extracted.vtu"
        moon("extract", source, extracted, "--material", number,
             *(["--field", field] if explicit_field else []), *(["--ascii"] if ascii_output else []))
        for name, read in READERS.items():
            ref = refs[name]
            indices = np.flatnonzero(ref.cell_data[field][:, 0] == number)
            result = read(extracted)
            compare(ref, result, indices, name, f"{label}/{name}/extract {field}={number}")
        record["extraction"] = {"field": field, "value": number, "mesh": facts(result)}
        check_csv(extracted, "cell", field, result.cell_data[field])
        if result.point_data:
            point_field = "sigma" if "sigma" in result.point_data else next(iter(result.point_data))
            check_csv(extracted, "point", point_field, result.point_data[point_field], result.points)
    if label == "quad_material_attribute":
        ref = refs["VTK"]
        check(ref.cells[4].tolist() == [5, 6, 10, 9], "MFEM known cell corner order")
        check(int(ref.cell_data["attribute"][4, 0]) == 14, "MFEM known attribute")
        check(int(ref.cell_data["material"][4, 0]) == 5, "MFEM known material")
        record["reference_note"] = ("Original file has two CellData sections. VTK exposes only "
                                    "material and meshio rejects the input. Reference readers use "
                                    "a temporary copy with the two sections coalesced. MoonVTU "
                                    "always reads the unmodified upstream file.")
        record["material_5_source_point_ids"] = [5, 6, 10, 9]
    report["cases"][label] = record
    print(f"PASS  {label} ({record['source_mesh']['points']} points, "
          f"{record['source_mesh']['cells']} cells)", flush=True)
    return record


def write_vtk(grid, path):
    writer = vtk.vtkXMLUnstructuredGridWriter()
    writer.SetFileName(str(path))
    writer.SetInputData(grid)
    writer.SetDataModeToAppended()
    writer.EncodeAppendedDataOff()
    writer.SetCompressorTypeToZLib()
    writer.SetBlockSize(1024)
    writer.SetHeaderTypeToUInt64()
    check(writer.Write() == 1, f"VTK writer failed: {path}")


def check_mixed_csv(folder):
    grid = vtk.vtkUnstructuredGrid()
    points = vtk.vtkPoints()
    for p in [(0, 0, 0), (1, 0, 0), (0, 1, 0), (1, 1, 0), (2, 0, 0)]:
        points.InsertNextPoint(*p)
    grid.SetPoints(points)
    for kind, corners in [(vtk.VTK_TRIANGLE, [0, 1, 2]), (vtk.VTK_QUAD, [1, 4, 3, 2])]:
        ids = vtk.vtkIdList()
        for corner in corners:
            ids.InsertNextId(corner)
        grid.InsertNextCell(kind, ids)
    meta = {"integration_point_arrays": [{"name": "trace_ip", "number_of_components": 1, "integration_order": 2}]}
    data = np.array([2**53 + 1, 2**53 + 2, 2**53 + 3, 1, 0, 17, 2**64 - 1], dtype=np.uint64)
    trace = numpy_to_vtk(data, deep=True)
    trace.SetName("trace_ip")
    trace.SetComponentName(0, "sample, id")
    grid.GetFieldData().AddArray(trace)
    metadata = numpy_to_vtk(np.frombuffer(json.dumps(meta).encode(), dtype=np.int8), deep=True)
    metadata.SetName("IntegrationPointMetaData")
    grid.GetFieldData().AddArray(metadata)
    source = folder / "mixed-ip.vtu"
    write_vtk(grid, source)
    check_integration_csv(source, "trace_ip", data[:, None], [3, 4], ["trace_ip[sample, id]"])
    return {"cell_types": ["triangle", "quad"], "rows_per_cell": [3, 4], "largest_id": str(int(data[-1]))}


def require_detected_swap(original, changed, field_path):
    for name, read in READERS.items():
        try:
            compare(read(original), read(changed), None, name, "intentional swap")
        except AssertionError as err:
            check(field_path in str(err), f"swap failed for another reason: {err}")
        else:
            raise AssertionError(f"{name} failed to detect swapped {field_path}")


def check_triangle_ip_swap(folder):
    source = folder / "ogs-mechanics-2d-extracted.vtu"
    grid = vtk_grid(source)
    stress = grid.GetFieldData().GetArray("sigma_ip")
    samples = vtk_to_numpy(stress).reshape(grid.GetNumberOfCells(), 3, 4)
    cell = next(i for i, block in enumerate(samples) if not np.array_equal(block[0], block[1]))
    samples[cell, [0, 1]] = samples[cell, [1, 0]]
    stress.Modified()
    changed = folder / "swapped-triangle-ip.vtu"
    write_vtk(grid, changed)
    require_detected_swap(source, changed, "FieldData/sigma_ip")
    return {"cell_id": cell, "ip_ids": [0, 1], "field": "sigma_ip", "detected_by": list(READERS)}


def writer_and_swap_cases(folder, report):
    """Use identifiable payloads on real mixed cells, then move labels across two cells."""
    source = DATA / "ogs-cylinder.vtu"
    grid = vtk_grid(source)
    cell_ids = np.arange(grid.GetNumberOfCells(), dtype=np.uint64) + np.uint64(2**53)
    points = np.arange(grid.GetNumberOfPoints(), dtype=np.int32)
    for owner, name, values in [
        (grid.GetCellData(), "source_cell_id", cell_ids),
        (grid.GetPointData(), "node_signature", np.column_stack((points, -points))),
    ]:
        field = numpy_to_vtk(values, deep=True)
        field.SetName(name)
        owner.AddArray(field)

    original = folder / "vtk-generated.vtu"
    write_vtk(grid, original)
    exercise(original, folder, report, selection=("MaterialIDs", 0), explicit_field=True)
    ids = vtk_to_numpy(grid.GetCellData().GetArray("MaterialIDs"))
    types = vtk_to_numpy(grid.GetCellTypesArray())
    # Choose one hex and one wedge with different labels.
    wedge = int(np.flatnonzero(types == vtk.VTK_WEDGE)[0])
    hexa = int(np.flatnonzero((types == vtk.VTK_HEXAHEDRON) & (ids != ids[wedge]))[0])
    previous = ids.copy()
    ids[[hexa, wedge]] = ids[[wedge, hexa]]
    check(histogram(previous) == histogram(ids) and np.count_nonzero(previous != ids) == 2,
          "same-histogram swap")
    swapped = folder / "vtk-swapped.vtu"
    write_vtk(grid, swapped)
    # Prove both independent geometry+field comparisons reject a same-histogram regression.
    require_detected_swap(original, swapped, "CellData/MaterialIDs")
    exercise(swapped, folder, report, selection=("MaterialIDs", 0), explicit_field=True)
    report["swapped_cells"] = {"hex": hexa, "wedge": wedge, "before": previous[[hexa, wedge]].tolist(),
                               "after": ids[[hexa, wedge]].tolist(),
                               "histograms_identical": True, "detected_by": list(READERS)}

    rewritten = folder / "meshio-generated.vtu"
    # meshio's VTU writer omits global FieldData. Preserve all point/cell data
    # and compare against the actual file its writer produces.
    meshio.write(rewritten, meshio.read(original), binary=True, compression="zlib")
    exercise(rewritten, folder, report, selection=("MaterialIDs", 1), explicit_field=True,
             ascii_output=True)


def main():
    global CLI
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=CLI, help="standalone CLI to verify")
    parser.add_argument("--report", type=Path, help="write successful checks, schemas and hashes as JSON")
    args = parser.parse_args()
    CLI = args.cli.resolve()
    if not CLI.is_file():
        parser.exit(1, f"Missing standalone CLI: {CLI}\n")
    report = {"versions": {"moonvtu": moon("--version").strip(), "VTK": vtk.vtkVersion.GetVTKVersion(),
                           "meshio": meshio.__version__, "numpy": np.__version__,
                           "python": platform.python_version(),
                           "node": subprocess.check_output(["node", "--version"], text=True).strip()},
              "cli_sha256": hashlib.sha256(CLI.read_bytes()).hexdigest(), "cases": {}}
    with TemporaryDirectory(prefix="moonvtu-interop-") as temp:
        folder = Path(temp)
        ogs_cell_counts = {"ogs-cylinder": 2142, "ogs-layered": 83, "ogs-mechanics-2d": 148}
        for label in ("quad_append_b64_compress", "quad_append_raw_compress", "quad_binary_compress",
                      "meshio-raw-zlib"):
            exercise(DATA / f"{label}.vtu", folder, report)
        for label, field, val in (("quad_material_attribute", "material", 5),
                                  ("quad_attribute", "attribute", 5),
                                  ("ogs-cylinder", "MaterialIDs", 1), ("ogs-layered", "MaterialIDs", 4),
                                  ("ogs-mechanics-2d", "MaterialIDs", 0)):
            source = DATA / f"{label}.vtu"
            oracle = coalesced_mfem(source, folder) if label == "quad_material_attribute" else None
            record = exercise(source, folder, report, oracle=oracle, selection=(field, val),
                              explicit_field=field == "MaterialIDs")
            if label in ogs_cell_counts:
                expected = ogs_cell_counts[label]
                check(record["extraction"]["mesh"]["cells"] == expected, f"{label} known selection")
                check(record["largest_output_array_blocks"] > 1, f"{label} multi-block output")
            if label == "ogs-mechanics-2d":
                mesh = record["extraction"]["mesh"]
                check(mesh["points"] == 98 and mesh["cell_types"] == {"triangle": 148},
                      "reference material 0 geometry")
                for name in ("sigma_ip", "epsilon_ip", "epsilon_m_ip"):
                    check(mesh["global_fields"][name] == {"type": "float64", "tuples": 444, "components": 4},
                          f"reference material 0 integration field: {name}")
            if label in ("ogs-mechanics-2d", "ogs-layered"):
                # Check CSV directly against the solver output, independently of the rewritten file.
                per_cell = 3 if label == "ogs-mechanics-2d" else 4
                reference = read_vtk(source)
                cells = np.flatnonzero(reference.cell_data[field][:, 0] == val)
                source_rows = (per_cell * cells[:, None] + np.arange(per_cell)).ravel()
                names = ["sigma_ip", "epsilon_ip", "epsilon_m_ip"] if per_cell == 3 else ["sigma_ip", "epsilon_ip"]
                for name in names:
                    check_integration_csv(folder / f"{label}-extracted.vtu", name,
                                          reference.field_data[name][source_rows], [per_cell] * len(cells))
                record["integration_csv"] = {"cells": len(cells), "rows_per_field": len(source_rows),
                                             "fields": names}
        report["mixed_integration_csv"] = check_mixed_csv(folder)
        report["swapped_integration_points"] = check_triangle_ip_swap(folder)
        writer_and_swap_cases(folder, report)
        report["native_vtk"] = check_native_formats(folder, moon, vtk_grid)
    if args.report:
        args.report.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Passed {len(report['cases'])} interoperability cases with VTK and meshio.")


if __name__ == "__main__":
    main()
