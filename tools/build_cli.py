"""Build the standalone Node.js CLI and its complete offline license file."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "licenses/moonbit-core"
CORE_VERSION = "1.0.0-rc1+3c0520448"
LEGACY_SHA256 = "7e9bca7ce164920a8dab8d80415ea1a429175eb33c80a63ad64fe5d14386d270"
SHEBANG = b"#!/usr/bin/env node\n"


def compile_cli():
    result = subprocess.run(
        ["moon", "build", "cmd/moonvtu", "--target", "js", "--release", "--output-json"],
        cwd=ROOT, stdout=subprocess.PIPE, text=True, encoding="utf-8",
    )
    messages = [json.loads(line) for line in result.stdout.splitlines() if line.strip()]
    if result.returncode:
        for message in messages:
            print(message.get("message", message), file=sys.stderr)
        raise SystemExit(result.returncode)
    artifact, = [m for m in messages if m.get("$message_type") == "artifact"
                 and m.get("target_backend") == "js"]
    # Inspect the core actually linked by this build, including custom MoonBit installs.
    package_map = ROOT / "_build/js/release/build/all_pkgs.json"
    packages = json.loads(package_map.read_text(encoding="utf-8"))["packages"]
    core_artifact = next(Path(p["artifact"]) for p in packages if p["root"] == "moonbitlang/core")
    core_root = next(p for p in core_artifact.parents if (p / "moon.mod").is_file())
    manifest = (core_root / "moon.mod").read_text(encoding="utf-8").splitlines()
    if f'version = "{CORE_VERSION}"' not in manifest:
        raise SystemExit(f"Review notices for the installed core before packaging (expected {CORE_VERSION})")
    for name in ["LICENSE", "NOTICE"]:
        if (core_root / name).read_bytes() != (CORE / name).read_bytes():
            raise SystemExit(f"Installed moonbitlang/core/{name} differs from the reviewed copy")
    ryu = (core_root / "float/ryu.mbt").read_bytes()
    if hashlib.sha256(ryu).hexdigest() != "bf26b53de72ca78b85eb91c1c8544b04b3ae6e1fa051fe735ec28b71e1813645":
        raise SystemExit("Review source-level attributions in the installed core/float/ryu.mbt")
    return Path(artifact["path"]).read_bytes()


def legacy_body(path):
    original = path.read_bytes()
    if hashlib.sha256(original).hexdigest() != LEGACY_SHA256:
        raise SystemExit("Expected the original published v0.2.0 CLI")
    return original[len(SHEBANG):]


def write_distribution(body, directory):
    sections = [
        (b"MoonVTU | MIT License", ROOT / "LICENSE"),
        (b"MoonBit standard library | Attributions", CORE / "ATTRIBUTION.txt"),
        (b"MoonBit standard library | LICENSE", CORE / "LICENSE"),
        (b"MoonBit standard library | NOTICE", CORE / "NOTICE"),
    ]
    notices = b"\n".join(label + b"\n\n" + path.read_bytes() for label, path in sections)
    if b"*/" in notices or not notices.endswith(b"\n"):
        raise SystemExit("License text cannot be embedded verbatim in the CLI comment")
    # Print the same plaintext block a recipient can read in any editor.
    command = b'''if (process.argv.length === 3 && process.argv[2] === "--licenses") {
  const source = require("node:fs").readFileSync(__filename, "utf8");
  const start = source.indexOf("/*!\\n") + 4;
  process.stdout.write(source.slice(start, source.indexOf("*/", start)));
  return;
}
'''
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / "moonvtu.cjs"
    target.write_bytes(SHEBANG + b"/*!\n" + notices + b"*/\n" + command + body)
    target.chmod(0o755)
    (directory / "LICENSES.txt").write_bytes(notices)
    print(target)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, default=ROOT / "dist")
    parser.add_argument("--repackage-v020", type=Path, metavar="ORIGINAL_CLI",
                        help="restore notices to the original v0.2.0 release without recompiling")
    args = parser.parse_args()
    write_distribution(legacy_body(args.repackage_v020) if args.repackage_v020 else compile_cli(),
                       args.output_dir)
