import re

import pytest

from mtgai.rules import layout, schema

CODE_TABLES = (
    "MODE",
    "CONTINUATION",
    "STEP",
    "ERROR",
    "FINISH_REASON",
    "OPENING",
    "EVENT",
    "OP",
    "CONDITION",
    "PREDICATE",
    "SOURCE_BINDING",
    "STATIC_RULE",
    "EFFECT_KIND",
    "CHOICE_KIND",
    "OBJECT_CHOICE_FILTER",
    "COMMAND",
    "TRACE",
    "CARD_KIND",
    "ANNOUNCE_KIND",
    "MANA_RESTRICTION",
)
LAYOUTS = (
    "F",
    "STAT",
    "COMBAT",
    "TURN_OBJECT",
    "EFFECT",
    "CARD",
    "ACTIVATION",
    "SPELL_MODE",
    "SEARCH_DEFINITION",
    "E",
    "SUB",
    "FRAME",
    "ANNOUNCEMENT",
    "LOOK_STATE",
    "MANA_OBSERVATION",
    "H",
)


def test_layout_helpers():
    assert layout.fields("a", ["b", "c"]) == {"a": 0, "b": 1, "c": 2}
    assert layout.per_player("life") == ["life0", "life1"]
    assert layout.per_player("c", "x", "y") == ["c0_x", "c0_y", "c1_x", "c1_y"]
    assert layout.rows("r", 2, ("a", "b")) == ["r_0_a", "r_0_b", "r_1_a", "r_1_b"]
    assert layout.codes("NONE", "A", start=1) == {"NONE": 1, "A": 2}
    assert layout.flags("A", "B", "C") == {"A": 1, "B": 2, "C": 4}
    with pytest.raises(ValueError, match="Duplicate"):
        layout.fields("a", "a")


@pytest.mark.parametrize("name", CODE_TABLES)
def test_codes_are_consecutive(name):
    values = sorted(getattr(schema, name).values())
    assert values == list(range(values[0], values[0] + len(values)))
    assert values[0] in (0, 1)


@pytest.mark.parametrize("name", LAYOUTS)
def test_layouts_number_every_word_once(name):
    table = getattr(schema, name)
    assert sorted(table.values()) == list(range(len(table)))


def test_zero_rows_are_inert():
    assert schema.OP["END"] == 0
    assert schema.MODE["IDLE"] == 0
    for name in ("CONDITION", "PREDICATE", "STATIC_RULE", "FINISH_REASON"):
        assert getattr(schema, name)["NONE"] == 0
    assert schema.SOURCE_BINDING["PRINTED"] == 0
    assert schema.CARD["definition"] == 0
    assert schema.ACTIVATION["definition"] == 0


def test_runs_indexed_by_offset_stay_together():
    h = schema.H
    pairs = [name[:-1] for name in h if name.endswith("0") and name[:-1] + "1" in h]
    assert len(pairs) == 19
    for prefix in pairs:
        assert h[prefix + "1"] == h[prefix + "0"] + 1
    counters = [
        h[f"player_counter{player}_{kind.lower()}"]
        for player in range(schema.PLAYER_COUNT)
        for kind in schema.PLAYER_COUNTER
    ]
    assert counters == list(range(counters[0], counters[0] + len(counters)))
    for table, prefix in (
        (h, "announcement_"),
        (schema.CARD, ""),
        (schema.CARD, "flashback_"),
        (schema.ACTIVATION, ""),
        (schema.ANNOUNCEMENT, ""),
    ):
        start = table[prefix + "white"]
        assert [table[prefix + color] for color in layout.MANA_COLORS] == list(
            range(start, start + schema.MANA_TYPE_COUNT)
        )
    for table, name, count in (
        (schema.CARD, "creature_types", schema.CREATURE_TYPE_WORDS),
        (schema.CARD, "planeswalker_types", schema.PLANESWALKER_TYPE_WORDS),
        (schema.STAT, "creature_types", schema.CREATURE_TYPE_WORDS),
        (schema.STAT, "type_layer_creature_types", schema.CREATURE_TYPE_WORDS),
        (schema.STAT, "planeswalker_types", schema.PLANESWALKER_TYPE_WORDS),
        (schema.SEARCH_DEFINITION, "creature_types", schema.CREATURE_TYPE_WORDS),
    ):
        start = table[f"{name}_0"]
        assert [table[f"{name}_{i}"] for i in range(count)] == list(
            range(start, start + count)
        )
    counter_fields = [schema.F[name] for name in schema.COUNTERS]
    assert counter_fields == list(range(counter_fields[0], counter_fields[0] + 7))


def test_role_and_set_rows_have_fixed_strides():
    frame, announcement = schema.FRAME, schema.ANNOUNCEMENT
    for role, prefix in enumerate(("third_", "fourth_", "fifth_")):
        base = frame["third_target_filter"] + 4 * role
        assert frame[prefix + "target_filter"] == base
        assert frame[prefix + "target"] == base + 1
        assert frame[prefix + "target_incarnation"] == base + 2
        assert frame[prefix + "related_stack_instance"] == base + 3
        assert (
            announcement[prefix + "target"] == announcement["third_target"] + 2 * role
        )
        assert announcement[prefix + "target_incarnation"] == (
            announcement[prefix + "target"] + 1
        )
        assert schema.SPELL_MODE[prefix + "target_filter"] == (
            schema.SPELL_MODE["third_target_filter"] + role
        )
    for index in range(schema.TARGET_SET_SIZE):
        assert (
            frame[f"target_set_{index}_slot"] == frame["target_set_0_slot"] + 2 * index
        )
    copy = schema.H["card_copy_0_slot"]
    for index in range(schema.CARD_COPY_SIZE):
        assert schema.H[f"card_copy_{index}_incarnation"] == copy + 2 * index + 1
    look = schema.LOOK_STATE
    for column in ("incarnation", "definition", "creature", "public_disclosure"):
        assert (
            look[column] - look["top"] == look["second_" + column] - look["second_top"]
        )


def test_ranges_scanned_by_cuda_hold_the_intended_fields():
    # Cleared together when a card-copy session ends.
    block = sorted(
        index
        for name, index in schema.H.items()
        if name in ("card_copy_frame", "card_copy_budget")
        or name.startswith("card_copy_")
    )
    assert block == list(range(schema.H["card_copy_frame"], block[-1] + 1))
    # Cleared when a trigger is queued: only the target-set words.
    tail = [n for n, i in schema.FRAME.items() if i >= schema.FRAME["target_set_types"]]
    assert all(name.startswith("target_set") for name in tail)
    # Cleared at attack declaration and at the end of combat.
    combat = [n for n, i in schema.COMBAT.items() if i >= schema.COMBAT["attacking"]]
    assert "known" not in combat and "controlled_since_start" not in combat
    # Must be empty in a continuing announcement; kind and source come first.
    announcement = schema.ANNOUNCEMENT
    assert (
        max(announcement[n] for n in ("kind", "slot", "incarnation", "ability"))
        < (announcement["plan_start"])
    )
    assert announcement["ability"] < announcement["target"]


def test_effect_kind_layers_come_first():
    kinds = schema.EFFECT_KIND
    layered = ("ADDITIVE", "BASE_POWER_TOUGHNESS", "CANT_BE_BLOCKED", "ABILITY_LOSS")
    assert [kinds[name] for name in layered] == [0, 1, 2, 3]


def test_bit_spaces_fit():
    assert schema.SOURCE_PROPERTIES <= 64
    assert (
        len(schema.FIELDS) + schema.STAT["ability_loss_timestamp"]
        == (schema.SOURCE_PROPERTY["PREPARED"])
    )
    # Kinds matched together in one subscription (see EVENT_MASK_LIMIT).
    assert schema.EVENT["SCRIED"] < schema.EVENT_MASK_LIMIT
    assert schema.EVENT["SURVEILLED"] < schema.EVENT_MASK_LIMIT
    assert max(schema.PREDICATE.values()) <= schema.PREDICATE_QUALIFIER["BASE_MASK"]
    special = set(schema.LIBRARY_SEARCH.values())
    assert len(special) == len(schema.LIBRARY_SEARCH)
    assert max(special) < 0 and min(special) > -schema.CREATURE_TYPE_ID["FIRST"]


def test_values_the_model_observes_are_fixed():
    assert schema.ZONES[:7] == (
        "void",
        "library",
        "hand",
        "battlefield",
        "graveyard",
        "exile",
        "stack",
    )
    assert list(schema.PLAYER_COUNTER) == [
        "POISON",
        "ENERGY",
        "EXPERIENCE",
        "RADIATION",
        "TICKET",
    ]
    assert schema.KEYWORD["HASTE"] == 8 and schema.KEYWORD["TRAMPLE"] == 128
    assert schema.OUTSIDE_FORMAT == dict(
        UNKNOWN=0, SANCTIONED_SIDEBOARD=1, CASUAL_OUTSIDE=2
    )


def test_cuda_definitions_are_unique_integers():
    text = schema.cuda_definitions()
    defines = re.findall(r"^#define (\w+) (\S+)$", text, re.M)
    names = [name for name, _ in defines]
    assert len(names) == len(set(names))
    assert all(re.fullmatch(r"-?\d+", value) for _, value in defines)
    assert "static_assert(POLICY_CAST_TARGETS" in text
