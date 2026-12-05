"""Exercise the installed command line, including file creation and diagnostics."""
import csv
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "dist" / "moonvtu.cjs"
DATA = ROOT / "tests" / "data"


def call(*args, ok=True):
    result = subprocess.run(["node", str(CLI), *map(str, args)], capture_output=True,
                            text=True, encoding="utf-8")
    if (result.returncode == 0) != ok:
        raise AssertionError((args, result.returncode, result.stdout, result.stderr))
    return result


def main():
    assert "MoonVTU" in call("--help").stdout
    version = call("--version").stdout.strip()
    assert f'version = "{version}"' in (ROOT / "moon.mod").read_text(encoding="utf-8").splitlines()
    source = DATA / "quad_material_attribute.vtu"
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        renamed = folder / "材料 输入.vtu"
        renamed.write_bytes(source.read_bytes())
        target = folder / "材料 5.vtu"
        call("extract", renamed, target, "--material", "5")
        summary = json.loads(call("inspect", target).stdout)
        assert (summary["points"], summary["cells"]) == (4, 1)
        assert [f["name"] for f in summary["cell_fields"]] == ["attribute", "material"]
        assert list(csv.reader(io.StringIO(call("field", target, "cell", "attribute").stdout))) == [
            ["cell_id", "attribute"], ["0", "14"]]
        before = target.read_bytes()
        assert b"vtkZLibDataCompressor" in before
        call("extract", renamed, target, "--material", "1", ok=False)
        assert target.read_bytes() == before
        call("convert", target, target, "--force", ok=False)
        assert target.read_bytes() == before
        call("convert", renamed, target, "--ascii", "--force")
        assert b'format="ascii"' in target.read_bytes()
        assert b"vtkZLibDataCompressor" not in target.read_bytes()
        absent = folder / "absent.vtu"
        error = call("extract", renamed, absent, "--material", "5", "--field", "missing", ok=False)
        assert "missing" in error.stderr and ".mbt:" not in error.stderr and not error.stdout
        assert not absent.exists()
        call("extract", renamed, absent, "--material", "5", "--garbage", ok=False)
        assert not absent.exists()
        call("extract", DATA / "ogs-cylinder.vtu", absent, "--material", "0")
        auto = json.loads(call("inspect", absent).stdout)
        assert (auto["points"], auto["cells"]) == (840, 609)
        layered = DATA / "ogs-layered.vtu"
        refused = call("field", layered, "integration", "OGS_VERSION", ok=False)
        assert not refused.stdout and "OGS_VERSION" in refused.stderr
        empty = folder / "empty-layer.vtu"
        call("extract", layered, empty, "--material", "99999")
        header = ["cell_id", "ip_id", "sigma_ip[0]", "sigma_ip[1]", "sigma_ip[2]", "sigma_ip[3]"]
        assert list(csv.reader(io.StringIO(call("field", empty, "integration", "sigma_ip").stdout))) == [header]
        alias = folder / "材料 输入.VTU"
        if alias.exists():
            assert json.loads(call("inspect", alias).stdout)["cells"] == 9
            call("convert", alias, renamed, "--force", ok=False)
            assert renamed.read_bytes() == source.read_bytes()
        else:
            call("convert", renamed, alias)
            assert json.loads(call("inspect", alias).stdout)["cells"] == 9
    print("CLI commands, Unicode paths, material precedence, and output-file handling passed")


if __name__ == "__main__":
    main()
