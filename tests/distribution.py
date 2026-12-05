"""Check exactly what a recipient of the standalone CLI and its notice file receives."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "licenses/moonbit-core"
# Digests of the original files in the official core-1.0.0-rc1+3c0520448 archive.
UPSTREAM = {
    "LICENSE": "86460c45017ffacb9aa9e18850fa9fdb036339dc8851125465f4a3f3442fc894",
    "NOTICE": "a20a618afc132a32e340f567fc2fb4296cfbefda7284422b6085afcd394e478d",
}


def verify(cli, notices):
    with tempfile.TemporaryDirectory(prefix="moonvtu-licenses-") as folder:
        isolated = Path(folder) / "standalone.cjs"
        shutil.copyfile(cli, isolated)
        result = subprocess.run(["node", isolated, "--licenses"], cwd=folder, capture_output=True)
        if result.returncode or result.stderr:
            raise ValueError("the standalone CLI could not print its licenses in an empty directory")
        received = result.stdout
        attached = notices.read_bytes()
        if received != attached:
            raise ValueError("offline license output differs from the distributed LICENSES.txt")
        if not received or received not in isolated.read_bytes():
            raise ValueError("the complete notices must also be readable directly in the CLI file")
        for name, digest in UPSTREAM.items():
            original = (CORE / name).read_bytes()
            if hashlib.sha256(original).hexdigest() != digest or original not in received:
                raise ValueError(f"incomplete or changed upstream core/{name}")
        for required in [
            (ROOT / "LICENSE").read_bytes(),
            b"Copyright 2026 International Digital Economy Academy",
            b"Portions Copyright 2018 Ulf Adams, licensed under Apache-2.0.",
        ]:
            if required not in received:
                raise ValueError("missing project license or source-level attribution")
        invalid = subprocess.run(["node", isolated, "--licenses", "extra"], cwd=folder,
                                 capture_output=True)
        if invalid.returncode == 0 or invalid.stdout:
            raise ValueError("an invalid invocation printed licenses or succeeded")
    print(f"{cli.name}: embedded texts and {len(received)} offline notice bytes verified")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "dist/moonvtu.cjs")
    parser.add_argument("--notices", type=Path, default=ROOT / "dist/LICENSES.txt")
    args = parser.parse_args()
    verify(args.cli, args.notices)
