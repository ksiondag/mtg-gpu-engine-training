"""Run this repository's CUDA kernels on the CPU, as compiled C++.

``CpuModule(source)`` has the same ``launch`` interface as ``KernelModule``
but takes CPU tensors. The source is compiled with the system C++ compiler
(``$CXX``, else ``g++``) into a shared library, with ``cpu_runtime.h``
force-included: CUDA keywords become plain C++ and each GPU thread of a
block runs as a fiber, so warp ballots, ``__syncwarp`` and ``__syncthreads``
behave as on the GPU. For every ``extern "C"`` kernel a small wrapper unpacks
an argument array, the same pointers-and-ints the GPU launcher passes.

Libraries are cached like CUBINs, keyed by source and compiler identity.
One game runs on one CPU thread; the GPU is not used.
"""

import ctypes as C
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

from mtgai.cuda import cache

RUNTIME = Path(__file__).with_name("cpu_runtime.h")
KERNEL = re.compile(
    r'extern\s+"C"\s+__global__\s+(?:__launch_bounds__\s*\([^()]*\)\s+)?'
    r"void\s+([A-Za-z_]\w*)\s*\(([^)]*)\)"
)
DEFAULT = re.compile(r"\s*=.*$", re.S)
OPTIONS = ("-std=c++17", "-O2", "-fPIC", "-shared", "-w")


def kernels(source):
    """``{name: [parameter type, ...]}`` for each extern "C" kernel."""
    result = {}
    for match in KERNEL.finditer(source):
        types = []
        for parameter in match.group(2).split(","):
            parameter = DEFAULT.sub("", " ".join(parameter.split()))
            if not parameter:
                continue
            name = re.search(r"([A-Za-z_]\w*)$", parameter).group(1)
            types.append(parameter[: -len(name)].strip())
        result[match.group(1)] = types
    return result


def wrappers(source):
    """C++ entry points that call each kernel from a ``void **`` array."""
    lines = []
    for name, types in kernels(source).items():
        # a[i] points at the argument's value, as for cuLaunchKernel.
        values = [
            f"*reinterpret_cast<{kind} *>(a[{index}])"
            for index, kind in enumerate(types)
        ]
        lines.append(
            f'extern "C" void mtg_cpu_kernel_{name}(void **a) {{ {name}({", ".join(values)}); }}'
        )
    return "\n".join(lines) + "\n"


def compiler():
    found = shutil.which(os.environ.get("CXX", "g++"))
    if found is None:
        raise RuntimeError("A C++ compiler is required for CPU kernels ($CXX or g++)")
    version = subprocess.run(
        [found, "--version"], capture_output=True, text=True, check=True
    ).stdout.splitlines()[0]
    return found, version


def build(source, identity):
    started = time.perf_counter()
    with tempfile.TemporaryDirectory() as work:
        unit = Path(work) / "kernels.cpp"
        unit.write_text(source + "\n" + wrappers(source))
        output = Path(work) / "kernels.so"
        command = [
            identity["compiler_path"],
            *OPTIONS,
            "-include",
            str(RUNTIME),
            str(unit),
            "-o",
            str(output),
        ]
        completed = subprocess.run(command, capture_output=True, text=True)
        if completed.returncode:
            raise RuntimeError(
                "CPU kernel compile failed:\n" + completed.stderr[-8000:]
            )
        body = output.read_bytes()
    return body, dict(compile_seconds=time.perf_counter() - started)


class CpuModule:
    """Compiled CPU kernels with the GPU module's ``launch`` signature."""

    device_type = "cpu"

    def __init__(self, source, *, cache_dir=None, **_):
        path, version = compiler()
        identity = dict(
            target="cpu",
            compiler=version,
            compiler_path=path,
            options=list(OPTIONS),
            runtime_sha256=hashlib.sha256(RUNTIME.read_bytes()).hexdigest(),
        )
        started = time.perf_counter()
        directory = cache.ensure(cache_dir)
        body, hit, diagnostics = cache.cached_cubin(
            source, identity, lambda: build(source, identity), cache=directory
        )
        # The library must exist as a file to be loaded.
        library = directory / (cache.key(source, identity) + ".so")
        if not library.exists() or library.read_bytes() != body:
            temporary = library.with_suffix(".so.tmp")
            temporary.write_bytes(body)
            temporary.replace(library)
        self.library = C.CDLL(str(library))
        self.library.mtg_cpu_launch.argtypes = [
            C.c_void_p,
            C.POINTER(C.c_void_p),
            C.c_int,
            C.c_int,
        ]
        self.library.mtg_cpu_launch.restype = C.c_int
        self.library.mtg_cpu_error.restype = C.c_char_p
        self.signatures = kernels(source)
        self.functions = {}
        self.source_evidence = dict(
            source_sha256=hashlib.sha256(source.encode()).hexdigest(),
            binary_sha256=hashlib.sha256(body).hexdigest(),
            binary_bytes=len(body),
            identity=identity,
        )
        self.timings = dict(
            cubin_cache_hit=hit,
            cubin_bytes=len(body),
            cache_and_compile_seconds=time.perf_counter() - started,
            **diagnostics,
        )

    def function(self, name):
        if name not in self.functions:
            self.functions[name] = C.cast(
                getattr(self.library, "mtg_cpu_kernel_" + name), C.c_void_p
            )
        return self.functions[name]

    def launch(self, name, arguments, batch, threads=64):
        import torch

        function = self.function(name)
        types = self.signatures[name]
        if len(arguments) != len(types):
            raise ValueError(f"{name} takes {len(types)} arguments")
        values = []
        for value, kind in zip(arguments, types):
            if isinstance(value, torch.Tensor):
                if value.device.type != "cpu" or not value.is_contiguous():
                    raise ValueError(f"{name}: CPU kernels need contiguous CPU tensors")
                values.append(C.c_void_p(value.data_ptr()))
            elif "long long" in kind:
                values.append(C.c_longlong(value))
            else:
                values.append(C.c_int(value))
        pointers = (C.c_void_p * len(values))(
            *[C.cast(C.byref(value), C.c_void_p) for value in values]
        )
        blocks = (batch + threads - 1) // threads
        if self.library.mtg_cpu_launch(function, pointers, blocks, threads):
            message = self.library.mtg_cpu_error().decode()
            raise RuntimeError(f"CPU kernel {name} failed: {message}")
