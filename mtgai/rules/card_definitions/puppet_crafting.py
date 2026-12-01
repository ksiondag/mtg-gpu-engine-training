"""Puppet composes enchant legality, attached animation and self-grave return."""

from mtgai.rules.ability_specs import AttachedAnimationSpec, StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, STATIC_RULE, ZONE
from mtgai.rules.subtypes import creature_type_id

SPEC = CardSpec(
    definition=106346,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    enchant_artifact_or_nonaura=208208,
    statics=(
        StaticAbilitySpec(
            ability=208209,
            rule=STATIC_RULE["ATTACHED_ANIMATION"],
            attached_animation=AttachedAnimationSpec(
                creature_type_id("Construct"), 5, 5
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            ability=101435,
            source_zone=ZONE["graveyard"],
            cost="{4}{G}",
            program="puppet_return_to_hand",
        ),
    ),
    programs=(
        EffectProgram(
            "puppet_return_to_hand",
            ((OP["MOVE_SOURCE"], ZONE["graveyard"], ZONE["hand"]), (OP["END"], 0, 0)),
        ),
    ),
)
