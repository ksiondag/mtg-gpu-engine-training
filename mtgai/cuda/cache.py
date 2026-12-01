"""Content-addressed CUBIN cache shared by processes on one machine.

Each entry is one file: a JSON header line, then the CUBIN bytes. The header
repeats the key, source digest, toolchain identity and binary digest, so a
truncated, corrupted or mismatched file reads as a miss and is rebuilt.
Entries are published atomically. A per-key lock makes concurrent requests
for the same source build it once.
"""

from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import tempfile

from mtgai import paths

FORMAT = 2
CACHE_VARIABLE = "MTGAI_CUDA_CACHE_DIR"
MAX_HEADER_BYTES = 64 * 1024


def directory():
    """``$MTGAI_CUDA_CACHE_DIR``, or ``cuda-kernels`` under the data root."""
    configured = os.environ.get(CACHE_VARIABLE)
    if configured:
        return Path(configured).expanduser().resolve()
    return paths.data_path("cuda-kernels")


def ensure(path=None):
    path = Path(path) if path else directory()
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return path


def digest(data):
    return hashlib.sha256(data).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def key(source, identity):
    return digest(canonical([FORMAT, digest(source.encode()), identity]))


@contextmanager
def locked(path):
    with Path(path).open("a") as stream:
        fcntl.flock(stream, fcntl.LOCK_EX)
        yield


@contextmanager
def build_lock(path=None):
    """Allow one cold compile at a time; NVRTC can use many GiB of RAM."""
    with locked(ensure(path) / "build.lock"):
        yield


def is_elf(body):
    return isinstance(body, bytes) and body.startswith(b"\x7fELF")


def read(path, expected):
    """Return ``(body, header)`` when the file matches ``expected``, else None."""
    try:
        with Path(path).open("rb") as stream:
            line = stream.readline(MAX_HEADER_BYTES)
            body = stream.read()
        header = json.loads(line)
    except (OSError, ValueError):
        return None
    if not isinstance(header, dict):
        return None
    if any(header.get(name) != value for name, value in expected.items()):
        return None
    if header.get("length") != len(body) or header.get("sha256") != digest(body):
        return None
    if not is_elf(body):
        return None
    return body, header


def publish(path, header, body):
    """Write header and body to a temporary file, then rename it into place."""
    path = Path(path)
    header = dict(header, length=len(body), sha256=digest(body))
    descriptor, temporary = tempfile.mkstemp(
        dir=path.parent, prefix=path.name + ".", suffix=".tmp"
    )
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(canonical(header) + b"\n")
            stream.write(body)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def cached_cubin(source, identity, build, *, cache=None):
    """Return ``(cubin, hit, diagnostics)``, calling ``build()`` on a miss.

    ``build`` returns ``(cubin, diagnostics)``. On a hit, the diagnostics are
    those recorded when the entry was built.
    """
    cache = ensure(cache)
    name = key(source, identity)
    path = cache / (name + ".cubin")
    expected = dict(
        format=FORMAT,
        key=name,
        source_sha256=digest(source.encode()),
        identity=identity,
    )
    with locked(cache / (name + ".lock")):
        found = read(path, expected)
        if found is not None:
            body, header = found
            return body, True, header.get("build_diagnostics", {})
        with build_lock(cache):
            body, diagnostics = build()
        if not is_elf(body):
            raise RuntimeError("CUDA builder returned something other than a CUBIN")
        publish(path, dict(expected, build_diagnostics=diagnostics), body)
        return body, False, diagnostics
