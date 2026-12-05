"""Run an independent MoonBit consumer against the locally packaged module."""
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


def main():
    subprocess.run(["moon", "package"], cwd=ROOT, check=True)
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    version = re.search(r'^version\s*=\s*"([^"]+)"\s*$', manifest, re.MULTILINE).group(1)
    archive = ROOT / "_build/publish" / f"xmyd0915-moonvtu-{version}.zip"
    with tempfile.TemporaryDirectory(prefix="moonvtu-consumer-") as work:
        workspace = Path(work)
        library = workspace / "library"
        with ZipFile(archive) as package:
            for name in ["LICENSE", "licenses/moonbit-core/LICENSE", "licenses/moonbit-core/NOTICE",
                         "licenses/moonbit-core/ATTRIBUTION.txt"]:
                if package.read(name) != (ROOT / name).read_bytes():
                    raise AssertionError(f"Published archive changed {name}")
            package.extractall(library)
        app = workspace / "consumer"
        app.mkdir()
        (app / "moon.mod").write_text(
            'name = "example/consumer"\nversion = "0.1.0"\n'
            f'import {{ "xmyd0915/moonvtu@{version}" }}\n', encoding="utf-8")
        (app / "moon.pkg").write_text(
            'import { "xmyd0915/moonvtu" @vtu }\npkgtype(kind: "executable")\n',
            encoding="utf-8")
        # Use exactly the public example shipped in the archive.
        (app / "main.mbt").write_bytes((library / "examples/library/main.mbt").read_bytes())
        subprocess.run(["moon", "work", "init", "consumer", "library"],
                       cwd=workspace, check=True)
        for target in ["js", "wasm-gc"]:
            result = subprocess.run(["moon", "run", ".", "--target", target],
                                    cwd=app, check=True, text=True, stdout=subprocess.PIPE)
            if result.stdout.strip().splitlines() != ["material 7", "corner temperatures 22 23 24 25"]:
                raise AssertionError((target, result.stdout))
    print("Packaged library imported and used by a new JS and Wasm GC consumer.")


if __name__ == "__main__":
    main()
