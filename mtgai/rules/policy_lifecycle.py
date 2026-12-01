"""Private tensor-copy kernels; no MTG decisions or rule implementations."""

from functools import lru_cache
import os
from pathlib import Path
import time


@lru_cache(maxsize=4)
def module(device):
    import torch

    from mtgai.cuda.module import KernelModule

    began = time.perf_counter()
    with torch.cuda.device(device):
        built = KernelModule(
            (Path(__file__).parent / "cuda/policy_lifecycle.cu").read_text()
        )
    if os.environ.get("MTGAI_RULES_PROCESS_STATE"):
        from mtgai.rules.process_profile import record_work

        record_work(
            "lifecycle_build",
            began,
            source_sha256=built.source_evidence["source_sha256"],
            timings=built.timings,
        )
    return built


def device_vector(value, *, device, dtype, size, name):
    import torch

    if (
        not isinstance(value, torch.Tensor)
        or value.device != device
        or value.dtype != dtype
        or value.shape != (size,)
        or not value.is_contiguous()
    ):
        raise ValueError("Invalid lifecycle " + name)
    return value


def pointers(rows, device):
    import torch

    return torch.tensor(rows, dtype=torch.int64, device=device)


def row_bytes(value):
    return value[0].numel() * value.element_size()
