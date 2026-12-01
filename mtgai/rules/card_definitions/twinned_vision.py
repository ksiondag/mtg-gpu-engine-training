"""Full hybrid spell, origin-dependent draws and selected-discard flashback."""

from mtgai.rules.ability_specs import SelectedDiscardCostSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, FlashbackSpec
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, OP, ZONE

SPEC = CardSpec(
    definition=106399,
    kind=CARD_KIND["INSTANT"],
    program="twinned_vision",
    flashback=FlashbackSpec(208272, "{1}{U/R}{U/R}", SelectedDiscardCostSpec()),
    programs=(
        EffectProgram(
            "twinned_vision",
            (
                (OP["READ_CAST_ORIGIN"], ZONE["hand"], 0),
                (OP["BRANCH"], "one", "two"),
                Label("two"),
                (OP["DRAW_CONTROLLER"], 0, 0),
                Label("one"),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
