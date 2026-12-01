"""NVRTC and CUDA driver calls through ctypes, using PyTorch's NVRTC library."""

from concurrent.futures import ThreadPoolExecutor
import ctypes as C
from pathlib import Path
import re
import time

# Exported kernels are found by this pattern, so they need ``extern "C"``.
ENTRYPOINT = re.compile(
    r'extern\s+"C"\s+__global__\s+(?:__launch_bounds__\s*\([^()]*\)\s+)?'
    r"void\s+([A-Za-z_]\w*)\s*\("
)


def entrypoints(source):
    return sorted(set(ENTRYPOINT.findall(source)))


def check(status, operation):
    if status:
        raise RuntimeError(f"{operation} failed with CUDA status {status}")


def libraries(torch):
    """Load NVRTC from the PyTorch installation and the system CUDA driver."""
    root = Path(torch.__file__).parents[1]
    candidates = list(root.glob("nvidia/cuda_nvrtc/lib/libnvrtc.so*"))
    if not candidates:
        raise RuntimeError("PyTorch NVRTC library unavailable")
    return C.CDLL(str(candidates[0])), C.CDLL("libcuda.so.1")


def identity(torch, nvrtc, driver):
    """Everything besides the source that determines the compiled binary."""
    nvrtc.nvrtcVersion.argtypes = [C.POINTER(C.c_int), C.POINTER(C.c_int)]
    driver.cuDriverGetVersion.argtypes = [C.POINTER(C.c_int)]
    nvrtc_major = C.c_int()
    nvrtc_minor = C.c_int()
    driver_version = C.c_int()
    check(
        nvrtc.nvrtcVersion(C.byref(nvrtc_major), C.byref(nvrtc_minor)), "NVRTC version"
    )
    check(driver.cuDriverGetVersion(C.byref(driver_version)), "driver version")
    major, minor = torch.cuda.get_device_capability()
    return dict(
        arch=f"sm_{major}{minor}",
        options=[f"--gpu-architecture=compute_{major}{minor}", "--std=c++14"],
        nvrtc=[nvrtc_major.value, nvrtc_minor.value],
        driver=driver_version.value,
        torch=str(torch.__version__),
        link="cuLinkCreate_v2/PTX/default-v1",
    )


def compile_ptx(source, options, nvrtc, telemetry):
    """Compile source to PTX bytes, recording NVRTC time in ``telemetry``."""
    nvrtc.nvrtcCreateProgram.argtypes = [
        C.POINTER(C.c_void_p),
        C.c_char_p,
        C.c_char_p,
        C.c_int,
        C.c_void_p,
        C.c_void_p,
    ]
    nvrtc.nvrtcCompileProgram.argtypes = [C.c_void_p, C.c_int, C.POINTER(C.c_char_p)]
    for name in ("nvrtcGetProgramLogSize", "nvrtcGetPTXSize"):
        getattr(nvrtc, name).argtypes = [C.c_void_p, C.POINTER(C.c_size_t)]
    nvrtc.nvrtcGetProgramLog.argtypes = [C.c_void_p, C.c_void_p]
    nvrtc.nvrtcGetPTX.argtypes = [C.c_void_p, C.c_void_p]
    nvrtc.nvrtcDestroyProgram.argtypes = [C.POINTER(C.c_void_p)]
    encoded = (C.c_char_p * len(options))(*(option.encode() for option in options))

    def compile_once():
        program = C.c_void_p()
        check(
            nvrtc.nvrtcCreateProgram(
                C.byref(program), source.encode(), b"white.cu", 0, None, None
            ),
            "NVRTC create",
        )
        try:
            started = time.perf_counter()
            status = nvrtc.nvrtcCompileProgram(program, len(options), encoded)
            telemetry["nvrtc_seconds"] = time.perf_counter() - started
            if status:
                size = C.c_size_t()
                nvrtc.nvrtcGetProgramLogSize(program, C.byref(size))
                log = C.create_string_buffer(size.value)
                nvrtc.nvrtcGetProgramLog(program, log)
                message = log.value.decode(errors="replace")
                raise RuntimeError("CUDA compile failed: " + message)
            size = C.c_size_t()
            check(nvrtc.nvrtcGetPTXSize(program, C.byref(size)), "PTX size")
            ptx = C.create_string_buffer(size.value)
            check(nvrtc.nvrtcGetPTX(program, ptx), "PTX")
            return ptx.raw
        finally:
            nvrtc.nvrtcDestroyProgram(C.byref(program))

    # NVRTC changes the thread locale; keep that change in a short-lived thread.
    with ThreadPoolExecutor(max_workers=1) as executor:
        return executor.submit(compile_once).result()


def link_cubin(ptx, driver):
    """Assemble PTX into a CUBIN for the current device."""
    driver.cuLinkCreate_v2.argtypes = [
        C.c_uint,
        C.c_void_p,
        C.c_void_p,
        C.POINTER(C.c_void_p),
    ]
    driver.cuLinkAddData_v2.argtypes = [
        C.c_void_p,
        C.c_uint,
        C.c_void_p,
        C.c_size_t,
        C.c_char_p,
        C.c_uint,
        C.c_void_p,
        C.c_void_p,
    ]
    driver.cuLinkComplete.argtypes = [
        C.c_void_p,
        C.POINTER(C.c_void_p),
        C.POINTER(C.c_size_t),
    ]
    driver.cuLinkDestroy.argtypes = [C.c_void_p]
    state = C.c_void_p()
    check(driver.cuLinkCreate_v2(0, None, None, C.byref(state)), "CUDA link create")
    try:
        # create_string_buffer guarantees the trailing NUL the linker expects.
        buffer = C.create_string_buffer(ptx)
        check(
            driver.cuLinkAddData_v2(
                state, 1, buffer, len(ptx), b"white.ptx", 0, None, None
            ),
            "CUDA link PTX",
        )
        pointer = C.c_void_p()
        size = C.c_size_t()
        check(
            driver.cuLinkComplete(state, C.byref(pointer), C.byref(size)),
            "CUDA link complete",
        )
        if not pointer or size.value == 0:
            raise RuntimeError("CUDA linker returned an empty CUBIN")
        return C.string_at(pointer, size.value)
    finally:
        driver.cuLinkDestroy(state)


def validate_module(cubin, names, driver):
    """Load a CUBIN and look up each kernel, then unload it."""
    driver.cuModuleLoadData.argtypes = [C.POINTER(C.c_void_p), C.c_void_p]
    driver.cuModuleGetFunction.argtypes = [
        C.POINTER(C.c_void_p),
        C.c_void_p,
        C.c_char_p,
    ]
    driver.cuModuleUnload.argtypes = [C.c_void_p]
    buffer = C.create_string_buffer(cubin)
    module = C.c_void_p()
    check(driver.cuModuleLoadData(C.byref(module), buffer), "CUBIN module load")
    try:
        for name in names:
            function = C.c_void_p()
            check(
                driver.cuModuleGetFunction(C.byref(function), module, name.encode()),
                f"CUBIN lookup {name}",
            )
    finally:
        driver.cuModuleUnload(module)
