"""Build a standalone Node.js executable with the installed MoonBit toolchain."""
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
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
    target = ROOT / "dist" / "moonvtu.cjs"
    target.parent.mkdir(exist_ok=True)
    target.write_bytes(b"#!/usr/bin/env node\n" + Path(artifact["path"]).read_bytes())
    target.chmod(0o755)
    print(target)


if __name__ == "__main__":
    main()
