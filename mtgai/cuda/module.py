"""A loaded CUDA module whose kernels launch on PyTorch's current stream."""

import ctypes as C
import hashlib
import time

from mtgai.cuda import cache, toolchain, worker

LAUNCH_ARGUMENTS = [
    C.c_void_p,
    C.c_uint,
    C.c_uint,
    C.c_uint,
    C.c_uint,
    C.c_uint,
    C.c_uint,
    C.c_uint,
    C.c_void_p,
    C.POINTER(C.c_void_p),
    C.c_void_p,
]


class KernelModule:
    """Compile (or load from cache) ``source`` and resolve its kernels.

    ``image_loader(source, identity)`` replaces the ordinary whole-source
    build; it returns ``(cubin, hit, identity, diagnostics)``. The split
    development build uses it.

    ``source_evidence`` identifies the source and binary; ``timings`` reports
    cache hits and compile, link and load times.
    """

    def __init__(self, source, *, stack_bytes=None, image_loader=None, cache_dir=None):
        if stack_bytes is not None and (
            type(stack_bytes) is not int or not 1024 <= stack_bytes <= 1024 * 1024
        ):
            raise ValueError("CUDA stack request must be 1024..1048576 bytes")
        import torch

        if not torch.cuda.is_available():
            raise RuntimeError("CUDA is required")
        torch.cuda.init()
        # Create the primary context before using the driver API directly.
        self.context_buffer = torch.empty(1, device="cuda")
        nvrtc, self.driver = toolchain.libraries(torch)
        identity = toolchain.identity(torch, nvrtc, self.driver)
        self.driver.cuModuleLoadData.argtypes = [C.POINTER(C.c_void_p), C.c_void_p]
        self.driver.cuModuleGetFunction.argtypes = [
            C.POINTER(C.c_void_p),
            C.c_void_p,
            C.c_char_p,
        ]
        self.driver.cuLaunchKernel.argtypes = LAUNCH_ARGUMENTS
        self.module = C.c_void_p()
        self.functions = {}

        started = time.perf_counter()
        if image_loader is None:
            data, hit, diagnostics = cache.cached_cubin(
                source, identity, lambda: worker.run(source, identity), cache=cache_dir
            )
        else:
            data, hit, identity, diagnostics = image_loader(source, identity)
        self.source_evidence = dict(
            source_sha256=hashlib.sha256(source.encode()).hexdigest(),
            binary_sha256=hashlib.sha256(data).hexdigest(),
            binary_bytes=len(data),
            identity=identity,
        )
        self.timings = dict(
            nvrtc_seconds=0.0,
            cubin_cache_hit=hit,
            cubin_bytes=len(data),
            cache_and_compile_seconds=time.perf_counter() - started,
        )
        self.timings.update(diagnostics)

        started = time.perf_counter()
        binary = C.create_string_buffer(data)
        self.check(
            self.driver.cuModuleLoadData(C.byref(self.module), binary),
            "CUBIN module load",
        )
        # Resolve every kernel now, before the caller allocates game state.
        for name in toolchain.entrypoints(source):
            self.function(name)
        self.timings["driver_load_seconds"] = time.perf_counter() - started
        if not self.functions:
            raise RuntimeError('CUDA source has no extern "C" kernels')
        if stack_bytes is not None:
            self.raise_stack_limit(stack_bytes)

    check = staticmethod(toolchain.check)

    def function(self, name):
        if name not in self.functions:
            function = C.c_void_p()
            self.check(
                self.driver.cuModuleGetFunction(
                    C.byref(function), self.module, name.encode()
                ),
                f"kernel lookup {name}",
            )
            self.functions[name] = function
        return self.functions[name]

    def raise_stack_limit(self, stack_bytes):
        """Deep device call chains need a larger per-thread stack.

        The limit is shared by the whole CUDA context, so never lower it.
        """
        self.driver.cuCtxGetLimit.argtypes = [C.POINTER(C.c_size_t), C.c_int]
        self.driver.cuCtxSetLimit.argtypes = [C.c_int, C.c_size_t]
        current = C.c_size_t()
        stack_size_limit = 0
        self.check(
            self.driver.cuCtxGetLimit(C.byref(current), stack_size_limit),
            "CUDA stack limit query",
        )
        if current.value < stack_bytes:
            self.check(
                self.driver.cuCtxSetLimit(stack_size_limit, stack_bytes),
                "CUDA stack limit request",
            )

    def launch(self, name, arguments, batch, threads=64):
        """Launch ``batch`` threads in blocks of ``threads``.

        Tensors are passed as device pointers and anything else as ``int``.
        """
        import torch

        function = self.function(name)
        values = [
            C.c_void_p(value.data_ptr())
            if isinstance(value, torch.Tensor)
            else C.c_int(value)
            for value in arguments
        ]
        pointers = (C.c_void_p * len(values))(
            *[C.cast(C.byref(value), C.c_void_p) for value in values]
        )
        stream = C.c_void_p(torch.cuda.current_stream().cuda_stream)
        blocks = (batch + threads - 1) // threads
        self.check(
            self.driver.cuLaunchKernel(
                function, blocks, 1, 1, threads, 1, 1, 0, stream, pointers, None
            ),
            "kernel launch",
        )


def load(source, device, **options):
    """Kernels for ``device``: a GPU index, or None for the CPU."""
    if device is None:
        from mtgai.cuda.cpu import CpuModule

        return CpuModule(source, **options)
    import torch

    with torch.cuda.device(device):
        return KernelModule(source, **options)
