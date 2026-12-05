"""Native VTK format and metadata checks used by interop.py."""

from itertools import product

import numpy as np
import vtk
from vtkmodules.util.numpy_support import numpy_to_vtk, vtk_to_numpy


POINTS = np.array([(0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 1)], dtype=np.float64)
CORNERS = [[0, 1, 2, 3], [1, 3, 2, 4]]
NODE_IDS = np.array([4, 0, 1, 2, 3], dtype=np.int64) + 9007199254740993
MATERIALS = np.array([2**64 - 2, 2**64 - 1], dtype=np.uint64)
STRESS = np.arange(20, dtype=np.float32).reshape(5, 4) * 0.25 - 1
COMPONENTS = [None, "normal, x'", None, 'shear, "xy"']


def fixture():
    grid = vtk.vtkUnstructuredGrid()
    points = vtk.vtkPoints()
    points.SetData(numpy_to_vtk(POINTS, deep=True))
    grid.SetPoints(points)
    for cell in CORNERS:
        ids = vtk.vtkIdList()
        for corner in cell:
            ids.InsertNextId(corner)
        grid.InsertNextCell(vtk.VTK_TETRA, ids)
    global_ids = vtk.vtkIdTypeArray()
    global_ids.SetName("node_id")
    for node in NODE_IDS:
        global_ids.InsertNextValue(int(node))
    grid.GetPointData().SetGlobalIds(global_ids)
    stress = numpy_to_vtk(STRESS, deep=True)
    stress.SetName("stress")
    stress.SetComponentName(1, COMPONENTS[1])
    # 9.4.2 writes component labels verbatim inside double-quoted XML attributes.
    # Supply the entity spelling to its writer; the native reader must see real quotes.
    stress.SetComponentName(3, COMPONENTS[3].replace('"', "&quot;"))
    grid.GetPointData().AddArray(stress)
    material = numpy_to_vtk(MATERIALS, deep=True)
    material.SetName("material")
    grid.GetCellData().SetScalars(material)
    return grid


def write(grid, path, endian, header, compression, layout):
    writer = vtk.vtkXMLUnstructuredGridWriter()
    writer.SetFileName(str(path))
    writer.SetInputData(grid)
    getattr(writer, "SetByteOrderTo" + endian)()
    getattr(writer, "SetHeaderTypeTo" + header)()
    getattr(writer, "SetCompressorTypeTo" + compression)()
    if layout == "inline":
        writer.SetDataModeToBinary()
    else:
        writer.SetDataModeToAppended()
        writer.SetEncodeAppendedData(layout == "base64")
    assert writer.Write() == 1, path
    xml_header = path.read_bytes().split(b"<AppendedData", 1)[0]
    assert f'byte_order="{endian}"'.encode() in xml_header, path
    assert f'header_type="{header}"'.encode() in xml_header, path
    assert (b"vtkZLibDataCompressor" in xml_header) == (compression == "ZLib"), path
    marker = 'format="binary"' if layout == "inline" else f'<AppendedData encoding="{layout}"'
    assert marker.encode() in path.read_bytes(), path


def verify(grid, subset):
    old_points = CORNERS[1] if subset else list(range(len(POINTS)))
    old_cells = [1] if subset else [0, 1]
    np.testing.assert_array_equal(vtk_to_numpy(grid.GetPoints().GetData()), POINTS[old_points],
                                  strict=True)
    assert grid.GetNumberOfCells() == len(old_cells)
    for i, old in enumerate(old_cells):
        assert grid.GetCellType(i) == vtk.VTK_TETRA
        ids = grid.GetCell(i).GetPointIds()
        assert [old_points[ids.GetId(j)] for j in range(ids.GetNumberOfIds())] == CORNERS[old]
    ids = vtk.vtkIdTypeArray.SafeDownCast(grid.GetPointData().GetGlobalIds())
    assert ids is not None and ids.GetName() == "node_id", "lost native vtkIdTypeArray or GlobalIds"
    np.testing.assert_array_equal(vtk_to_numpy(ids), NODE_IDS[old_points], strict=True)
    stress = grid.GetPointData().GetArray("stress")
    assert [stress.GetComponentName(i) for i in range(stress.GetNumberOfComponents())] == COMPONENTS
    np.testing.assert_array_equal(vtk_to_numpy(stress), STRESS[old_points], strict=True)
    material = grid.GetCellData().GetScalars()
    assert material.GetName() == "material"
    np.testing.assert_array_equal(vtk_to_numpy(material), MATERIALS[old_cells], strict=True)


def nonfinite_case(folder, moon, read):
    patterns = {
        "residual32": np.array([0, 0x80000000, 0x7fc12345, 0x7f800000, 0xff800000], dtype=np.uint32),
        "residual64": np.array([0, 0x8000000000000000, 0x7ff800000000cafe, 0x7ff0000000000000,
                                 0xfff0000000000000], dtype=np.uint64),
    }
    grid = fixture()
    for name, bits in patterns.items():
        values = bits.view(np.float32 if bits.itemsize == 4 else np.float64)
        array = numpy_to_vtk(values, deep=True)
        array.SetName(name)
        grid.GetPointData().AddArray(array)
    source = folder / "nonfinite.vtu"
    write(grid, source, "LittleEndian", "UInt64", "ZLib", "inline")
    for command in ("convert", "extract"):
        selection = ["--material", str(int(MATERIALS[-1]))] if command == "extract" else []
        target = folder / f"{command}-nonfinite.vtu"
        moon(command, source, target, *selection)
        result = read(target)
        for name, bits in patterns.items():
            got = vtk_to_numpy(result.GetPointData().GetArray(name)).view(bits.dtype)
            expected = bits[CORNERS[1]] if selection else bits
            np.testing.assert_array_equal(got, expected, strict=True, err_msg=f"{command}/{name}")
        refused = folder / f"{command}-nonfinite-ascii.vtu"
        message = moon(command, source, refused, *selection, "--ascii", expect_error=True).lower()
        assert all(s in message for s in ("residual32", "ascii", "binary")), message
        assert not refused.exists(), "refused ASCII operation wrote a file"
    return {"field_types": ["Float32", "Float64"], "preserved": ["NaN payload", "+Inf", "-Inf",
            "+0", "-0"], "ascii_refusal": ["convert", "extract"]}


def check_native_formats(folder, moon, read):
    grid = fixture()
    combinations = list(product(("LittleEndian", "BigEndian"), ("UInt32", "UInt64"),
                                ("None", "ZLib"), ("inline", "raw", "base64")))
    for options in combinations:
        name = "-".join(options)
        source = folder / f"{name}.vtu"
        write(grid, source, *options)
        verify(read(source), subset=False)
        target = folder / f"{name}-extracted.vtu"
        moon("extract", source, target, "--material", str(int(MATERIALS[-1])))
        verify(read(target), subset=True)
    ascii_output = folder / "finite-native-ascii.vtu"
    moon("convert", source, ascii_output, "--ascii")
    verify(read(ascii_output), subset=False)
    empty_path = folder / "empty-material.vtu"
    moon("extract", source, empty_path, "--material", "0")
    empty = read(empty_path)
    assert (empty.GetNumberOfPoints(), empty.GetNumberOfCells()) == (0, 0)
    assert empty.GetPointData().GetArray("stress").GetNumberOfComponents() == 4
    assert empty.GetCellData().GetScalars().GetName() == "material"
    nonfinite = nonfinite_case(folder, moon, read)
    print(f"PASS  {len(combinations)} native VTK format combinations and binary IEEE 754 values",
          flush=True)
    return {"matrix_count": len(combinations), "formats": ["-".join(x) for x in combinations],
            "selected_uint64": str(int(MATERIALS[-1])),
            "selected_global_ids": [str(int(NODE_IDS[i])) for i in CORNERS[1]],
            "component_names": COMPONENTS, "nonfinite": nonfinite,
            "empty_selection": {"points": 0, "cells": 0, "preserved_stress_components": 4},
            "writer_note": "VTK 9.4.2 serializes component labels without XML escaping. The native "
                           "writer receives &quot; for embedded double quotes; native readers verify "
                           "literal double quotes, the comma, and sparse component indices."}
