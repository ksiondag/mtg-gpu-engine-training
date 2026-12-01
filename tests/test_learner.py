"""The learner: card inputs, boosters, deck building and a short training run.

GPU tests use small models and few games, and skip without CUDA. The engine
modules are compiled once and cached.
"""

from collections import Counter
import random

import pytest

from mtgai.cards import load_set
from mtgai.learner.boosters import boosters
from mtgai.learner.catalog import EMBLEM, catalog, legacy_text


def test_text_reaches_the_model_in_the_older_mana_notation():
    assert legacy_text("{3}, {T}: Add {C}{C}.") == "{o3}, {oT}: Add {oCoC}."
    assert legacy_text("Flashback {4}{W}") == "Flashback {o4oW}"
    assert legacy_text("{1}{U/R}{U/R}") == "{o1o(U/R)o(U/R)}"
    assert catalog().model_text(106266).startswith("o2o(W/U) ")


def test_printed_facts_follow_the_card_data():
    cards = catalog()
    jace = cards.card_facts(106270)  # The Theorist, {2}{U}{U}, loyalty 3.
    assert jace[0] == 2 and jace[2] == 2  # Generic 2, two blue.
    assert jace[11] == 1 and jace[16] == 1  # Planeswalker, legendary.
    assert jace[18] == 3  # Loyalty sits in the toughness slot.
    assert jace[19 + 1] == 1  # Blue.
    assert cards.cost_facts(106266)[:2] == [1, 2]  # {2}{W/U}: has a cost, generic 2.
    assert EMBLEM in cards.printings
    assert len(cards.printings) == len(load_set("FRA").cards) + 1


def test_boosters_are_reproducible_and_drawn_from_the_set():
    packs = boosters()
    pool, slots = packs.sealed_pool(7)
    assert (pool, slots) == packs.sealed_pool(7)
    assert len(slots) == 6
    eligible = {
        i for i, c in load_set("FRA").cards.items() if c.role in ("draft", "basic")
    }
    assert set(pool) <= eligible
    draft = packs.draft_packs(11)
    assert len(draft) == 3 and all(len(round_) == 8 for round_ in draft)
    assert all(len(pack) == 14 for round_ in draft for pack in round_)


def test_booster_rates_are_roughly_the_published_ones():
    packs = boosters()
    rng = random.Random(0)
    rarities = Counter()
    for _ in range(4000):
        slots = packs.slots(rng)
        rarities.update(load_set("FRA").cards[c].rarity for c in slots["rare_mythic"])
    assert 0.14 < rarities["mythic"] / 4000 < 0.19


@pytest.fixture(scope="module")
def cuda():
    torch = pytest.importorskip("torch")
    if not torch.cuda.is_available():
        pytest.skip("needs CUDA")
    return torch


def small_setup_model(cuda):
    from mtgai.learner.models import ModelConfig, SetupPolicy

    return SetupPolicy(catalog(), config=ModelConfig(32, 2, 1)).to("cuda")


def test_deck_building_respects_the_pool(cuda):
    from mtgai.learner.setup import SetupFactory

    model = small_setup_model(cuda)
    factory = SetupFactory(catalog())
    pools = [boosters().sealed_pool(seed)[0] for seed in (1, 2)]
    generator = cuda.Generator(device="cuda").manual_seed(3)
    decks, choices = factory.build(pools, model, 0, capacity=64, generator=generator)
    basics = set(catalog().basic_ids.values())
    for pool, deck, steps in zip(pools, decks, choices):
        assert 40 <= len(deck["main"]) <= 64
        nonbasic = Counter(
            c for c in deck["main"] + deck["sideboard"] if c not in basics
        )
        assert nonbasic == Counter(c for c in pool if c not in basics)
        assert steps  # The size and land budgets are always learned choices.


def test_a_draft_gives_every_seat_forty_two_picks(cuda):
    from mtgai.learner.setup import SetupFactory

    model = small_setup_model(cuda)
    generator = cuda.Generator(device="cuda").manual_seed(4)
    picks, choices = SetupFactory(catalog()).draft([5], model, 0, generator)
    packs = boosters().draft_packs(5)
    opened = Counter(c for round_ in packs for pack in round_ for c in pack)
    assert all(len(seat) == 42 for seat in picks)
    assert Counter(c for seat in picks for c in seat) == opened
    assert len(choices) == 8


def small_config():
    from mtgai.learner.trainer import TrainingConfig

    return TrainingConfig(
        batch=4,
        window_rounds=8,
        history_capacity=64,
        setup_pairs=2,
        minibatch_size=8,
        setup_width=32,
        setup_layers=1,
        setup_heads=2,
        gameplay_width=32,
        gameplay_layers=1,
        gameplay_heads=2,
    )


def test_training_updates_and_resumes_exactly(cuda, tmp_path):
    from mtgai.learner.trainer import Trainer

    first = Trainer(tmp_path / "a", small_config()).run(3, checkpoint_every=1)
    middle = tmp_path / "a" / "checkpoint-1.pt"
    resumed = Trainer(tmp_path / "b", small_config()).run(2, resume=middle)
    a = cuda.load(first, weights_only=False)
    b = cuda.load(resumed, weights_only=False)
    assert a["counters"]["gameplay_updates"] > 0
    assert a["counters"] == b["counters"]
    for kind in ("gameplay", "setup"):
        assert all(cuda.equal(a[kind][k], b[kind][k]) for k in a[kind])
