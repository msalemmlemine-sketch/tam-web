#!/usr/bin/env python3
"""Create independently compressed, integrity-checked pieces of public startup assets."""
import gzip
import hashlib
import json
from pathlib import Path
import subprocess

root = Path("build/web")
rev = subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], text=True).strip()
parts = root / "tam-parts" / rev
parts.mkdir(parents=True, exist_ok=True)
manifest = {"revision": rev, "files": []}
# Full CanvasKit is supported by both the default and compatible engines.
files = [
    ("main.dart.js", "application/javascript", f"main.dart.js?tam_transport={rev}", "ملف التطبيق"),
    ("canvaskit/canvaskit.js", "application/javascript", f"tam-runtime/{rev}/canvaskit/canvaskit.js", "ملف محرّك العرض"),
    ("canvaskit/canvaskit.wasm", "application/wasm", f"tam-runtime/{rev}/canvaskit/canvaskit.wasm", "محرّك العرض"),
]
sha = lambda b: hashlib.sha256(b).hexdigest()
for index, (source, mime, target, label) in enumerate(files):
    data = (root / source).read_bytes()
    assert data, source
    file = {"target": target, "label": label, "mime": mime, "size": len(data), "sha": sha(data), "chunks": []}
    for n, start in enumerate(range(0, len(data), 256 * 1024)):
        raw = data[start:start + 256 * 1024]
        packed = gzip.compress(raw, compresslevel=9, mtime=0)
        name = f"{index}-{n:03d}-{sha(packed)[:12]}.bin"
        path = parts / name
        path.write_bytes(packed)
        assert gzip.decompress(path.read_bytes()) == raw
        file["chunks"].append({"path": f"tam-parts/{rev}/{name}", "sha": sha(packed), "size": len(raw)})
    manifest["files"].append(file)

script = Path("tools/tam_slow_transport.js").read_text()
assert "/*__MANIFEST__*/" in script
(root / "tam-slow.js").write_text(script.replace("/*__MANIFEST__*/", json.dumps(manifest, ensure_ascii=False, separators=(",", ":"))))
worker = Path("tools/tam_transport_worker.js").read_text()
(root / "tam-static-sw.js").write_text(worker.replace("/*__REV__*/", json.dumps(rev)).replace("/*__TARGETS__*/", json.dumps([f["target"] for f in manifest["files"]])))
print(f"Published {sum(len(f['chunks']) for f in manifest['files'])} verified static chunks for {rev}")
