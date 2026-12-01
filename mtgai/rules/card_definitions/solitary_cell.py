"""Cell reuses duration exile, bounded targets and selected discard payment."""

from mtgai.rules.ability_specs import SelectedDiscardCostSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, TARGET_FILTER, ZONE
from mtgai.rules.target_filters import with_maximum_mana_value

SPEC = CardSpec(
    definition=106389,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "solitary_cell_exile",
            (
                (OP["EXILE_TARGET_UNTIL_SOURCE_LEAVES"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208258,
            event=EVENT["ZONE_CHANGED"],
            program="solitary_cell_exile",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=with_maximum_mana_value(
                TARGET_FILTER["OPPONENT_NONLAND_PERMANENT"], 3
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208259,
            source_zone=ZONE["battlefield"],
            cost="{1}",
            program="draw_one_controller",
            tap=True,
            selected_discard=SelectedDiscardCostSpec(legendary=True),
        ),
    ),
)
