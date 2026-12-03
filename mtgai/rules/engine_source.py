"""Assemble the rules engine's CUDA source and build it.

``engine.cu`` includes the other files in ``cuda/`` by name. ``source()``
inlines them, prepending the state-layout ``#define``s, and replaces
``#include "effect_programs.cuh"`` with CUDA generated from the card
definitions' effect programs (see ``compiled``). ``#line`` directives keep
compiler messages pointing at the original files.
"""

from functools import cache
import os
from pathlib import Path

from mtgai.rules import policy_schema, schema

CUDA = Path(__file__).with_name("cuda")
GENERATED = "effect_programs.cuh"

# Definitions some included files expect just before their own text.
PRELUDES = {
    "policy_damage_info.cuh": policy_schema.damage_definitions,
    "policy_outside_query.cuh": policy_schema.scalar_definitions,
    "policy_type_query.cuh": policy_schema.type_query_definitions,
    "entry_behold_query.cuh": policy_schema.entry_definitions,
}
# Files included ahead of another without their own #include line.
INSERTED_BEFORE = {"announcement.cuh": "payable_invoice.cuh"}


def included_text(name, programs):
    if name == GENERATED:
        from mtgai.rules.compiled import generate

        return generate(programs)
    text = PRELUDES[name]() if name in PRELUDES else ""
    if name in INSERTED_BEFORE:
        inserted = INSERTED_BEFORE[name]
        text += f'#line 1 "rules/{inserted}"\n' + (CUDA / inserted).read_text()
        text += f'#line 1 "rules/{name}"\n'
    return text + (CUDA / name).read_text()


def source(*, programs=None):
    """The complete engine source. ``programs`` replaces the card programs."""
    lines = []
    engine = (CUDA / "engine.cu").read_text()
    for number, line in enumerate(engine.splitlines(), 1):
        if line.startswith('#include "'):
            name = line.split('"')[1]
            lines.append(f'#line 1 "rules/{name}"')
            lines.append(included_text(name, programs))
            lines.append(f'#line {number + 1} "rules/engine.cu"')
        else:
            lines.append(line)
    return (
        schema.cuda_definitions()
        + '#line 1 "rules/engine.cu"\n'
        + "\n".join(lines)
        + "\n"
    )


BUILD_VARIABLE = "MTGAI_RULES_BUILD"


def build_module(source_text=None, *, mode=None):
    """Compile the engine (or ``source_text``).

    The default ``combined`` build optimizes the engine as one unit; training
    uses it. ``MTGAI_RULES_BUILD=split`` selects the incremental development
    build in :mod:`mtgai.rules.split_build`. A build that compiles anything
    prints its compile time and compiler peak memory.
    """
    import sys

    from mtgai.cuda.module import KernelModule

    mode = mode or os.environ.get(BUILD_VARIABLE, "combined")
    text = source() if source_text is None else source_text
    if mode == "split":
        from mtgai.rules.split_build import image_loader

        return KernelModule(text, image_loader=image_loader)
    if mode != "combined":
        raise ValueError(f"Unknown rules build: {mode}")
    built = KernelModule(text)
    timings = built.timings
    if not timings["cubin_cache_hit"]:
        print(
            f"rules combined build: {timings['worker_seconds']:.1f} s "
            f"(compiler peak RSS {timings['worker_peak_rss_kib'] / 1024**2:.2f} GiB)",
            file=sys.stderr,
        )
    return built


@cache
def module(device=0):
    """The engine for a GPU index, or for the CPU when ``device`` is None."""
    if device is None:
        from mtgai.cuda.module import load

        return load(source(), None)
    import torch

    with torch.cuda.device(device):
        return build_module()
