"""Full targeted small-creature return with entry counter and Flashback."""

from mtgai.rules.card_specs import CardSpec, EffectProgram, FlashbackSpec
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER
from mtgai.rules.target_filters import with_maximum_mana_value

SPEC = CardSpec(
    definition=106233,
    kind=CARD_KIND["SORCERY"],
    program="generous_revival_return",
    target_filter=with_maximum_mana_value(
        TARGET_FILTER["OWN_GRAVEYARD_CREATURE_CARD"], 3
    ),
    flashback=FlashbackSpec(172486, "{4}{W}"),
    programs=(
        EffectProgram(
            "generous_revival_return",
            (
                (OP["RETURN_GRAVEYARD_WITH_COUNTERS"], 0, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
