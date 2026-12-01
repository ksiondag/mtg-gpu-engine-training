"""Compile one CUDA source to a CUBIN in a child process.

The parent sends the source on stdin and receives a length-prefixed JSON
header followed by the CUBIN on stdout. Running NVRTC in a child bounds its
memory with an address-space limit and keeps a crash out of the caller; the
child dies with its parent.
"""

import argparse
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
import resource
import signal
import struct
import subprocess
import sys
import time

from mtgai import paths
from mtgai.cuda import toolchain

MAX_ADDRESS_SPACE = 18 * 1024**3
MAX_OUTPUT = 512 * 1024 * 1024
DEFAULT_TIMEOUT = 1200
TELEMETRY = (
    "worker_seconds",
    "nvrtc_seconds",
    "link_seconds",
    "validate_seconds",
    "ptx_bytes",
    "worker_peak_vm_kib",
    "worker_peak_rss_kib",
)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def run(source, identity, *, timeout=DEFAULT_TIMEOUT):
    """Return ``(cubin, telemetry)`` built by a child process."""
    command = [
        sys.executable,
        "-u",
        "-m",
        __name__,
        "--source-sha256",
        digest(source.encode()),
        "--identity-json",
        json.dumps(identity, sort_keys=True),
        "--parent-pid",
        str(os.getpid()),
    ]
    environment = os.environ.copy()
    environment["PYTHONPATH"] = os.pathsep.join(
        part
        for part in (str(paths.REPOSITORY), environment.get("PYTHONPATH", ""))
        if part
    )
    with subprocess.Popen(
        command,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        start_new_session=True,
        close_fds=True,
        env=environment,
    ) as process:
        try:
            output, errors = process.communicate(source.encode(), timeout=timeout)
        except BaseException:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait()
            raise
    if process.returncode:
        detail = errors.decode(errors="replace")[-4000:]
        raise RuntimeError(f"CUDA worker failed ({process.returncode}): {detail}")
    return parse(output, source, identity)


def parse(output, source, identity):
    """Check the child's reply against the request it was given."""
    if len(output) < 4:
        raise RuntimeError("CUDA worker returned no result")
    length = struct.unpack("!I", output[:4])[0]
    if not 0 < length < 4096 or len(output) < 4 + length:
        raise RuntimeError("CUDA worker returned a malformed header")
    try:
        header = json.loads(output[4 : 4 + length])
    except ValueError as error:
        raise RuntimeError("CUDA worker returned invalid JSON") from error
    body = output[4 + length :]
    if (
        not isinstance(header, dict)
        or len(body) > MAX_OUTPUT
        or header.get("source_sha256") != digest(source.encode())
        or header.get("identity") != identity
        or header.get("length") != len(body)
        or header.get("sha256") != digest(body)
        or not body.startswith(b"\x7fELF")
    ):
        raise RuntimeError("CUDA worker identity or binary mismatch")
    if any(type(header.get(name)) not in (int, float) for name in TELEMETRY):
        raise RuntimeError("CUDA worker returned invalid telemetry")
    return body, {name: header[name] for name in TELEMETRY}


def limit_resources(parent_pid):
    libc = C.CDLL(None)
    # PR_SET_PDEATHSIG: die if the parent dies, even by SIGKILL.
    toolchain.check(libc.prctl(1, signal.SIGKILL, 0, 0, 0), "parent-death signal")
    if os.getppid() != parent_pid:
        raise RuntimeError("CUDA worker lost its parent")
    soft, hard = resource.getrlimit(resource.RLIMIT_AS)
    target = MAX_ADDRESS_SPACE
    if soft != resource.RLIM_INFINITY:
        target = min(soft, target)
    resource.setrlimit(resource.RLIMIT_AS, (target, hard))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def build(source, expected_identity):
    import torch

    if not torch.cuda.is_available():
        raise RuntimeError("CUDA worker requires CUDA")
    torch.cuda.init()
    # The driver calls below need the primary context to exist.
    context = torch.empty(1, device="cuda")
    nvrtc, driver = toolchain.libraries(torch)
    identity = toolchain.identity(torch, nvrtc, driver)
    if identity != expected_identity:
        raise RuntimeError("CUDA toolchain changed between parent and worker")
    names = toolchain.entrypoints(source)
    if not names:
        raise RuntimeError('CUDA source has no extern "C" kernels')
    telemetry = {}
    ptx = toolchain.compile_ptx(source, identity["options"], nvrtc, telemetry)
    telemetry["ptx_bytes"] = len(ptx)
    started = time.perf_counter()
    cubin = toolchain.link_cubin(ptx, driver)
    telemetry["link_seconds"] = time.perf_counter() - started
    started = time.perf_counter()
    toolchain.validate_module(cubin, names, driver)
    telemetry["validate_seconds"] = time.perf_counter() - started
    del context
    return cubin, telemetry


def memory_peaks_kib():
    values = {}
    for line in Path("/proc/self/status").read_text().splitlines():
        if line.startswith(("VmPeak:", "VmHWM:")):
            name, amount, *_ = line.split()
            values[name.rstrip(":")] = int(amount)
    return values.get("VmPeak", 0), values.get("VmHWM", 0)


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--source-sha256", required=True)
    parser.add_argument("--identity-json", required=True)
    parser.add_argument("--parent-pid", required=True, type=int)
    args = parser.parse_args(argv)
    limit_resources(args.parent_pid)
    source = sys.stdin.buffer.read()
    if digest(source) != args.source_sha256:
        raise RuntimeError("CUDA source digest mismatch")
    identity = json.loads(args.identity_json)
    started = time.perf_counter()
    cubin, telemetry = build(source.decode(), identity)
    peak_vm, peak_rss = memory_peaks_kib()
    telemetry.update(
        worker_peak_vm_kib=peak_vm,
        worker_peak_rss_kib=peak_rss,
        worker_seconds=time.perf_counter() - started,
    )
    header = dict(
        source_sha256=args.source_sha256,
        identity=identity,
        length=len(cubin),
        sha256=digest(cubin),
        **telemetry,
    )
    encoded = json.dumps(header, sort_keys=True).encode()
    sys.stdout.buffer.write(struct.pack("!I", len(encoded)) + encoded + cubin)
    sys.stdout.buffer.flush()


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        peak_vm, peak_rss = memory_peaks_kib()
        print(
            f"CUDA worker: {error}; VmPeak={peak_vm}KiB VmHWM={peak_rss}KiB",
            file=sys.stderr,
        )
        raise SystemExit(1) from error
