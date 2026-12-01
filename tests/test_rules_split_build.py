"""The split development build: unit layout, then the same games as combined.

The GPU test builds both modes (each cached under the data root; the split
build takes under a minute cold) and plays seeded games with each, comparing
every object and header word after every turn.
"""

import pytest

from mtgai.rules import split_build
from mtgai.rules.engine_source import source


def test_units_cover_the_source_once():
    units = split_build.translation_units(source())
    assert len(units) == 44 and "shared.cuh" in units
    for name in ("main.cu", "execution.cu", "combat.cu", "target.cu"):
        assert units[name].startswith('#include "shared.cuh"')
    # Each service body appears in exactly one object.
    marker = '#line 1 "rules/target.cuh"'
    assert sum(marker in body for body in units.values()) == 1


def test_an_object_header_keeps_only_the_constants_it_uses():
    shared = "#define A 1\n#define B (A + 1)\n#define C 3\nint x;\n"
    header = split_build.object_header("int y = B;", shared)
    assert "#define A 1" in header and "#define B" in header
    assert "#define C" not in header and "int x;" in header


@pytest.fixture(scope="module")
def modules():
    torch = pytest.importorskip("torch")
    if not torch.cuda.is_available():
        pytest.skip("needs CUDA")
    from mtgai.rules.engine_source import build_module

    return build_module(mode="combined"), build_module(mode="split")


@pytest.mark.parametrize("seed", [7, 40])
def test_split_and_combined_play_the_same_game(modules, seed):
    from engine_games import DECK, play, start

    from mtgai.rules.batch import RulesBatch
    from mtgai.rules.positions import fresh_game

    states = []
    for module in modules:
        batch = RulesBatch(
            [fresh_game([DECK, DECK], chooser=0, shuffle_seed=seed)], module=module
        )
        start(batch, seed)
        turns = []
        for turn in range(1, 7):
            play(batch, turns=turn)
            turns.append((batch.objects[0].tolist(), batch.headers[0].tolist()))
        states.append(turns)
    assert states[0] == states[1]
    assert (
        modules[0].source_evidence["binary_sha256"]
        != (modules[1].source_evidence["binary_sha256"])
    )
