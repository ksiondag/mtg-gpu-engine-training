"""Twin's external activation creates a copiable haste exception and delayed exile."""

from mtgai.rules.ability_specs import AttachedActivationSpec, StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import CARD_KIND, OP, STATIC_RULE

SPEC = CardSpec(
    definition=106574,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    enchant_creature=1027,
    statics=(
        StaticAbilitySpec(
            96817,
            STATIC_RULE["ATTACHED_CREATURE_GRANTED_ACTIVATION"],
            attached_activation=AttachedActivationSpec(
                128582,
                "twin_copy",
                "Create a token that's a copy of this creature, except it has haste. "
                "Exile that token at the beginning of the next end step.",
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "twin_copy",
            (
                (OP["COPY_SOURCE_TOKEN_DELAYED"], ProgramRef("twin_exile"), 128642),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "twin_exile", ((OP["EXILE_DELAYED_TOKEN"], 0, 0), (OP["END"], 0, 0))
        ),
    ),
)
