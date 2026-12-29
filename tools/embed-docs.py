"""Package the self-contained web guide inside the single macup executable."""

import base64
import hashlib
import plistlib
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

inputs = [Path(name) for name in ("mkdocs.yml", "tools/build-docs.sh", "tools/embed-docs.py", "tests/docs.py")]
for directory in ("docs", "overrides"):
    inputs.extend(path for path in sorted(Path(directory).rglob("*")) if path.is_file())

fingerprint = hashlib.sha256()
for path in inputs:
    fingerprint.update(str(path).encode() + b"\0")
    fingerprint.update(hashlib.sha256(path.read_bytes()).digest())

cache = Path(".build") / f"guide-{fingerprint.hexdigest()}.bin"
cached = cache.read_bytes() if cache.is_file() else b""
archive = cached[32:]
if not archive or hashlib.sha256(archive).digest() != cached[:32]:
    subprocess.run(["bash", "tools/build-docs.sh"], check=True, stdout=sys.stderr)
    site = Path(".build/docs")
    files = {path.relative_to(site).as_posix(): path.read_bytes() for path in site.rglob("*") if path.is_file()}
    for required in ("index.html", "usage.html", "interactions.js", "search.js"):
        if not files.get(required):
            sys.exit(f"Missing offline guide asset: {required}")
    shim = files.get("assets/external/unpkg.com/iframe-worker/shim.js", b"")
    if hashlib.sha256(shim).hexdigest() != "e8e412dbcfea9b7e31b5ffa288d7b6035915e714c542f4176a0cdbe262fc9609":
        sys.exit("The external iframe-worker shim is missing or changed. Review it before embedding.")
    # Apple's .zlib decoder expects raw DEFLATE without the zlib header and checksum.
    compressor = zlib.compressobj(level=9, wbits=-15)
    archive = compressor.compress(plistlib.dumps(files, fmt=plistlib.FMT_BINARY)) + compressor.flush()
    with tempfile.NamedTemporaryFile(dir=cache.parent, delete=False) as temporary:
        temporary.write(hashlib.sha256(archive).digest() + archive)
    Path(temporary.name).replace(cache)

encoded = base64.b64encode(archive).decode("ascii")
Path(sys.argv[1]).write_text(f'enum OfflineGuide {{ static let archive = "{encoded}" }}\n', encoding="utf-8")
