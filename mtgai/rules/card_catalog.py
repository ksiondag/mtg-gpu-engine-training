"""Build the GPU card and activated-ability tables from the card definitions.

``load_catalog()`` returns ``(definitions, activations)``: one CARD row per
card (and per cosmetic printing) and one ACTIVATION row per activated or mana
ability. Before a card's rows are built, each part of its definition is
checked against the card's rules text in ``cards/<set>.json``, so a
definition cannot claim an ability the card does not print.
"""

from mtgai.cards import load_set
from mtgai.rules import schema as abi
from mtgai.rules.ability_specs import (
    ControlledSubtypeSpec,
    DomainPowerSpec,
    GrantedLoyaltySpec,
    RecipientCounterSpec,
    TargetCounterCostReductionSpec,
)
from mtgai.rules.card_abilities import (
    CARD_MODULES,
    CARDS,
    PROGRAM_DEFINITIONS,
    PROGRAM_STARTS,
    STATICS,
)
from mtgai.rules.card_specs import validate_printed_trigger_occurrences
from mtgai.rules.card_text import (
    color_mask,
    generic_self_reference,
    name_key,
    subtype_mask,
    type_mask,
)
from mtgai.rules.equipped_clauses import parse_equipped_clause, validate_granted_trigger
from mtgai.rules.mana_cost import parse as parse_mana_cost
from mtgai.rules.spell_modes import validate_spell_modes
from mtgai.rules.subtypes import printed_creature_types, printed_planeswalker_types
from mtgai.rules.token_colors import token_profile_colors

SET = "FRA"
YURIKO_BLADE = 106455
PROPHESIED_END = 106242


def card_record(card):
    """A card as the checks below read it: printed fields by name.

    Rules carry their text, ability ID, loyalty cost and modes. The fields
    named "grp", "card_type" and "mana_text" keep the names the checks use.
    """
    return {
        "grp": card.arena_id,
        "name": card.name,
        "card_type": card.types,
        "subtypes": card.subtypes,
        "mana_text": card.mana_cost,
        "power": card.power or "",
        "toughness": card.toughness or "",
        "loyalty": card.loyalty,
        "colors": card.colors,
        "color_mask": color_mask(card),
        "token": card.role == "token",
        "prepared_face": card.prepared_face or 0,
        "created_by": [dict(grp=c, ability_id=a) for c, a in card.created_by],
        "rules": [
            {
                "ability_id": rule.ability_id,
                "text": rule.text,
                **(
                    {"loyalty_cost": rule.loyalty_cost}
                    if rule.loyalty_cost is not None
                    else {}
                ),
                **(
                    {
                        "modal_child_ids": list(rule.modal_children),
                        "modal_min_selected": rule.modal_choose[0],
                        "modal_max_selected": rule.modal_choose[1],
                    }
                    if rule.modal_children
                    else {}
                ),
            }
            for rule in card.rules
        ],
    }


def validate_static_ability(ability, text, definition, *, source_name=None):
    """Match typed rule parameters to the printed card, not provider claims."""
    if ability.rule == abi.STATIC_RULE["HAND_FREE_BASE_CREATURE_COUNT"]:
        valid = (
            ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == "You may cast spells with mana value less than or equal to the number of creatures you control from your hand without paying their mana costs."
        )
    elif ability.rule == abi.STATIC_RULE["ATTACHED_ANIMATION"]:
        from mtgai.rules.ability_specs import AttachedAnimationSpec

        valid = (
            isinstance(ability.attached_animation, AttachedAnimationSpec)
            and text == ability.attached_animation.printed_text()
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
        )
    elif ability.rule == abi.STATIC_RULE["ATTACHED_CREATURE_GRANTED_ACTIVATION"]:
        from mtgai.rules.ability_specs import AttachedActivationSpec

        grant = ability.attached_activation
        valid = (
            isinstance(grant, AttachedActivationSpec)
            and grant.program in PROGRAM_DEFINITIONS
            and grant.ability > 0
            and text == 'Enchanted creature has "{T}: ' + grant.effect_text + '"'
            and ability.keywords == ability.generic_cost == 0
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_TOKEN_CREATION_REPLACEMENT"]:
        from mtgai.rules.ability_specs import TokenCreationReplacementSpec

        replacement = ability.token_creation_replacement
        valid = (
            isinstance(replacement, TokenCreationReplacementSpec)
            and type(replacement.types) is int
            and replacement.types == abi.CARD_TYPE["ARTIFACT"]
            and type(replacement.definition) is int
            and replacement.definition == 106557
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == "If one or more artifact tokens would be created under your control, that many 5/5 red Dragon creature tokens with flying are created instead."
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_CREATURE_TOKEN_STATS"]:
        from mtgai.rules.ability_specs import CreatureTokenStatsSpec

        stats = ability.creature_token_stats
        valid = (
            isinstance(stats, CreatureTokenStatsSpec)
            and type(stats.power) is int
            and type(stats.toughness) is int
            and type(stats.keywords) is int
            and (stats.power, stats.toughness, stats.keywords)
            == (1, 0, abi.KEYWORD["VIGILANCE"])
            and ability.keywords == ability.generic_cost == 0
            and text == "Creature tokens you control get +1/+0 and have vigilance."
        )
    elif ability.rule == abi.STATIC_RULE["LINKED_EXILE_CAST"]:
        valid = (
            ability.linked_exile_minimum == 7
            and text
            == "Threshold — As long as there are seven or more cards in your graveyard, you may cast the exiled card, and mana of any type can be spent to cast that spell."
        )
    elif ability.rule == abi.STATIC_RULE["SELF_NEGATIVE_POWER_POSITIVE_COMBAT_DAMAGE"]:
        valid = (
            source_name is not None
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            in {
                f"If {name}'s power is negative, he assigns combat damage as though his power were positive."
                for name in (source_name, source_name.split(",")[0])
            }
        )
    elif ability.rule == abi.STATIC_RULE["SELF_SKIP_CONTROLLER_UNTAP"]:
        valid = source_name is not None and text in {
            f"{name} doesn't untap during your untap step."
            for name in (source_name, source_name.split(",")[0])
        }
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_SKIP_DRAW_STEP"]:
        valid = text == "Skip your draw step."
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_MAX_HAND_SIZE"]:
        valid = (
            type(ability.maximum_hand_size) is int
            and ability.maximum_hand_size == 5
            and text == "Your maximum hand size is five."
        )
    elif ability.rule == abi.STATIC_RULE["OPPONENT_CREATURE_DIES_EXILE"]:
        valid = (
            text == "If a creature an opponent controls would die, exile it instead."
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_GRAVEYARD_EXILE"]:
        valid = (
            text
            == "If a card or token would be put into your graveyard from anywhere, exile it instead."
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_LAND_KEYWORDS"]:
        valid = (
            text == "Lands you control have hexproof."
            and ability.keywords == abi.KEYWORD["HEXPROOF"]
            and ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_INSTANT_SORCERY_SPLIT_SECOND"]:
        valid = (
            text == "Instant and sorcery spells you control have split second."
            and ability.relation == abi.RELATION["CONTROLLER"]
            and ability.creature == -1
            and ability.keywords == ability.generic_cost == 0
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_CREATURE_PT_MAX_CANT_BE_BLOCKED"]:
        maximum = ability.unblockable_pt_maximum
        valid = (
            type(maximum) is int
            and maximum == 1
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["CONTROLLER"]
            and ability.creature == 1
            and text
            == f"Creatures you control with power or toughness {maximum} or less can't be blocked."
        )
    elif ability.rule == abi.STATIC_RULE["ENCHANTED_CREATURE_RESTRICTIONS"]:
        valid = (
            text
            == "Enchanted creature loses all abilities and doesn't untap during its controller's untap step."
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLED_PLANESWALKERS_KEEP_ZERO_LOYALTY"]:
        valid = (
            text
            == "Planeswalkers you control aren't put into their owners' graveyards for having 0 loyalty."
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"]:
        grant = ability.granted_loyalty
        valid = (
            isinstance(grant, GrantedLoyaltySpec)
            and grant.program in PROGRAM_DEFINITIONS
            and ability.keywords == ability.generic_cost == ability.counter_bonus == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == f'Planeswalkers you control have "[{grant.cost:+d}]: {grant.effect_text}"'
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_CREATURE_EXTRA_PLUS_COUNTER"]:
        valid = (
            type(ability.counter_bonus) is int
            and ability.counter_bonus == 1
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["CONTROLLER"]
            and ability.creature == 1
            and text
            == "If one or more +1/+1 counters would be put on a creature you control, that many plus one +1/+1 counters are put on it instead."
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_NONCOMBAT_OPPONENT_DAMAGE_BONUS"]:
        valid = (
            type(ability.damage_bonus) is int
            and ability.damage_bonus == 1
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == "If a source you control would deal noncombat damage to an opponent or a permanent an opponent controls, it deals that much damage plus 1 instead."
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_TYPED_KEYWORDS"]:
        word = next(
            (
                name.lower()
                for name, mask in abi.KEYWORD.items()
                if mask == ability.keywords
            ),
            None,
        )
        valid = (
            type(ability.recipient_types) is int
            and ability.recipient_types
            == abi.CARD_TYPE["ARTIFACT"] | abi.CARD_TYPE["CREATURE"]
            and word is not None
            and ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and ability.recipient_counter is None
            and ability.recipient_subtype == 0
            and not ability.recipient_excludes_source
            and text == f"Artifact creatures you control have {word}."
        )
    elif ability.rule == abi.STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"]:
        criterion = ability.recipient_counter
        word = next(
            (
                name.lower()
                for name, mask in abi.KEYWORD.items()
                if mask == ability.keywords
            ),
            None,
        )
        if ability.recipient_subtype:
            subtype = next(
                (
                    name.title()
                    for name, mask in abi.SUBTYPE.items()
                    if mask == ability.recipient_subtype
                ),
                None,
            )
            expected = f"{subtype}s you control have {word}."
            qualified = subtype is not None and criterion is None
        elif criterion is None:
            expected = f"{'Other creatures' if ability.recipient_excludes_source else 'Creatures'} you control have {word}."
            qualified = True
        else:
            qualified = (
                isinstance(criterion, RecipientCounterSpec)
                and criterion.field == abi.F["counters"]
                and criterion.minimum == 1
            )
            expected = f"Each {'other ' if ability.recipient_excludes_source else ''}creature you control with a +1/+1 counter on it has {word}."
        valid = (
            word is not None
            and qualified
            and ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text == expected
        )
    elif ability.rule == abi.STATIC_RULE["SELF_NO_LIFETIME_COMBAT_DAMAGE_KEYWORDS"]:
        word = next(
            (
                name.lower()
                for name, mask in abi.KEYWORD.items()
                if mask == ability.keywords
            ),
            None,
        )
        valid = (
            word is not None
            and type(ability.keywords) is int
            and ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == f"This creature has {word} as long as they haven't dealt combat damage yet."
        )
    elif ability.rule == abi.STATIC_RULE["SELF_OPPONENT_NONCOMBAT_DAMAGE_KEYWORDS"]:
        valid = (
            type(ability.keywords) is int
            and ability.keywords == abi.KEYWORD["FLYING"] | abi.KEYWORD["HASTE"]
            and ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == "As long as an opponent was dealt noncombat damage this turn, this creature has flying and haste."
        )
    elif ability.rule == abi.STATIC_RULE["SELF_CONTROLLER_TURN_KEYWORDS"]:
        word = next(
            (
                name.lower().replace("_", " ")
                for name, mask in abi.KEYWORD.items()
                if mask == ability.keywords
            ),
            None,
        )
        valid = (
            word is not None
            and type(ability.keywords) is int
            and ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text == f"During your turn, this creature has {word}."
        )
    elif ability.rule == abi.STATIC_RULE["SELF_CONTROLLED_SUBTYPE_KEYWORDS"]:
        criterion = ability.controlled_subtype
        word = next(
            (
                name.lower()
                for name, mask in abi.KEYWORD.items()
                if mask == ability.keywords
            ),
            None,
        )
        subtype = next(
            (
                name.title()
                for name, mask in abi.SUBTYPE.items()
                if criterion is not None and mask == criterion.subtype
            ),
            None,
        )
        valid = (
            isinstance(criterion, ControlledSubtypeSpec)
            and criterion.types == abi.CARD_TYPE["PLANESWALKER"]
            and word is not None
            and subtype is not None
            and ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == f"This creature has {word} as long as you control a {subtype} planeswalker."
        )
    elif ability.rule == abi.STATIC_RULE["GENERIC_SPELL_COST"]:
        subject = {
            abi.RELATION["CONTROLLER"]: "you cast",
            abi.RELATION["OPPONENT"]: "your opponents cast",
        }.get(ability.relation)
        delta = ability.generic_cost
        if ability.spell_types:
            valid = (
                ability.spell_types == abi.CARD_TYPE["PLANESWALKER"]
                and ability.relation == abi.RELATION["CONTROLLER"]
                and ability.creature == -1
                and ability.keywords == 0
                and not ability.colorless_creature_type
                and delta == -1
                and text == "Planeswalker spells you cast cost {1} less to cast."
            )
        elif ability.colorless_creature_type:
            from mtgai.rules.subtypes import creature_type_id

            valid = (
                ability.colorless_creature_type == creature_type_id("Eldrazi")
                and ability.relation == abi.RELATION["CONTROLLER"]
                and ability.creature == -1
                and ability.keywords == 0
                and delta == -2
                and text == "Colorless Eldrazi spells you cast cost {2} less to cast."
            )
        else:
            valid = (
                subject is not None
                and ability.creature == 0
                and ability.keywords == 0
                and type(delta) is int
                and delta != 0
                and -(2**31) < delta < 2**31
                and text
                == f"Noncreature spells {subject} cost {{{abs(delta)}}} "
                + ("more" if delta > 0 else "less")
                + " to cast."
            )
    elif ability.rule == abi.STATIC_RULE["CONTROLLED_PLANESWALKER_ATTACK_LIMIT"]:
        valid = (
            type(ability.planeswalker_attack_limit) is int
            and ability.planeswalker_attack_limit == 1
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == 'Planeswalkers you control have "No more than one creature can attack this planeswalker each combat."'
        )
    elif ability.rule == abi.STATIC_RULE["SELF_ATTACK_WITH_DEFENDER_AFTER_LOOK"]:
        valid = (
            ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == "As long as you've scried or surveilled this turn, this creature can attack as though it didn't have defender."
        )
    elif ability.rule in (
        abi.STATIC_RULE["CONTROLLER_ATTACK_WITH_DEFENDER"],
        abi.STATIC_RULE["CONTROLLER_TOUGHNESS_COMBAT_DAMAGE_IF_GREATER"],
    ):
        expected = {
            abi.STATIC_RULE[
                "CONTROLLER_ATTACK_WITH_DEFENDER"
            ]: "Creatures you control can attack as though they didn't have defender.",
            abi.STATIC_RULE[
                "CONTROLLER_TOUGHNESS_COMBAT_DAMAGE_IF_GREATER"
            ]: "Each creature you control with toughness greater than its power assigns combat damage equal to its toughness rather than its power.",
        }[ability.rule]
        valid = (
            ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text == expected
        )
    elif ability.rule == abi.STATIC_RULE["TYPES_ENTER_DONT_TRIGGER"]:
        valid = (
            type(ability.entry_types) is int
            and ability.entry_types
            == abi.CARD_TYPE["ARTIFACT"] | abi.CARD_TYPE["CREATURE"]
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text
            == "Artifacts and creatures entering the battlefield don't cause abilities to trigger."
        )
    elif ability.rule == abi.STATIC_RULE["TYPES_ENTER_TAPPED"]:
        valid = (
            type(ability.entry_types) is int
            and ability.entry_types == abi.CARD_TYPE["ARTIFACT"] | abi.CARD_TYPE["LAND"]
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text == "Artifacts and lands enter tapped."
        )
    elif ability.rule == abi.STATIC_RULE["ATTACHED_CREATURE_STATS"]:
        attached = ability.attached_stats
        valid = (
            attached is not None
            and type(attached.power) is int
            and type(attached.toughness) is int
            and attached.power == 1
            and attached.toughness == 0
            and attached.keywords == abi.KEYWORD["DEATHTOUCH"]
            and ability.keywords == ability.generic_cost == 0
            and ability.relation == abi.RELATION["ANY"]
            and ability.creature == -1
            and text == "Enchanted creature gets +1/+0 and has deathtouch."
        )
    elif ability.rule == abi.STATIC_RULE["EQUIPPED_CREATURE_STATS"]:
        equipped = ability.equipped_stats
        clause = parse_equipped_clause(text)
        valid = (
            equipped is not None
            and type(equipped.power) is int
            and type(equipped.toughness) is int
            and -(2**31) < equipped.power < 2**31
            and -(2**31) < equipped.toughness < 2**31
            and ability.zone_count_power is None
            and ability.keywords == ability.generic_cost == 0
            and (clause.power, clause.toughness, clause.keywords)
            == (equipped.power, equipped.toughness, equipped.keywords)
        )
    elif ability.rule == abi.STATIC_RULE["SELF_CONTROLLER_ZONE_THRESHOLD"]:
        threshold = ability.zone_threshold
        valid = (
            threshold is not None
            and type(threshold.minimum) is int
            and threshold.minimum == 7
            and all(
                type(v) is int and -(2**31) < v < 2**31
                for v in (threshold.power, threshold.toughness)
            )
            and type(threshold.keywords) is int
            and threshold.keywords in (0, abi.KEYWORD["FLYING"])
            and threshold.zone == abi.ZONE["graveyard"]
            and ability.relation == abi.RELATION["CONTROLLER"]
            and ability.creature == -1
            and ability.keywords == ability.generic_cost == 0
            and text
            == (
                f"Threshold — This creature gets {threshold.power:+}/{threshold.toughness:+}"
                + (" and has flying" if threshold.keywords else "")
                + " as long as there are seven or more cards in your graveyard."
            )
        )
    elif ability.rule == abi.STATIC_RULE["SELF_CONTROLLER_ZONE_COUNT_POWER"]:
        count = ability.zone_count_power
        # This printing has a fixed integer additive modifier, not a CDA/base
        # setter. Extend this text grammar only alongside a real new printing.
        words = {7: "seven"}
        valid = (
            count is not None
            and type(count.per) is int
            and count.per in (1, *words)
            and type(count.types) is int
            and count.types
            in (0, abi.CARD_TYPE["CREATURE"] | abi.CARD_TYPE["PLANESWALKER"])
            and (count.per != 1 or count.types != 0)
            and type(count.power) is int
            and -(2**31) < count.power < 2**31
            and count.zone == abi.ZONE["graveyard"]
            and ability.relation == abi.RELATION["CONTROLLER"]
            and ability.creature == -1
            and ability.keywords == ability.generic_cost == 0
            and text
            == (
                f"This creature gets {count.power:+}/+0 for each creature and planeswalker card in your graveyard."
                if count.types and count.per == 1
                else f"This creature gets {count.power:+}/+0 for every {words[count.per]} cards in your graveyard."
            )
        )
    else:
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["SELF_CONTROLLER_ZONE_THRESHOLD"]
        and ability.zone_threshold is not None
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["SELF_CONTROLLER_ZONE_COUNT_POWER"]
        and ability.zone_count_power is not None
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["ATTACHED_CREATURE_STATS"]
        and ability.attached_stats is not None
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["EQUIPPED_CREATURE_STATS"]
        and ability.equipped_stats is not None
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"]
        and ability.recipient_counter is not None
    ):
        valid = False
    if type(ability.recipient_subtype) is not int or (
        ability.recipient_subtype
        and ability.rule != abi.STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"]
    ):
        valid = False
    if type(ability.recipient_types) is not int or (
        ability.recipient_types
        and ability.rule != abi.STATIC_RULE["CONTROLLER_TYPED_KEYWORDS"]
    ):
        valid = False
    if (
        ability.rule
        not in (
            abi.STATIC_RULE["TYPES_ENTER_TAPPED"],
            abi.STATIC_RULE["TYPES_ENTER_DONT_TRIGGER"],
        )
        and ability.entry_types != 0
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["CONTROLLED_PLANESWALKER_ATTACK_LIMIT"]
        and ability.planeswalker_attack_limit != 0
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["CONTROLLER_CREATURE_EXTRA_PLUS_COUNTER"]
        and ability.counter_bonus != 0
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["SELF_CONTROLLED_SUBTYPE_KEYWORDS"]
        and ability.controlled_subtype is not None
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["CONTROLLER_CREATURE_PT_MAX_CANT_BE_BLOCKED"]
        and ability.unblockable_pt_maximum is not None
    ):
        valid = False
    if type(ability.recipient_excludes_source) is not bool or (
        ability.recipient_excludes_source
        and (
            ability.rule != abi.STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"]
            or ability.recipient_subtype != 0
        )
    ):
        valid = False
    if (
        ability.damage_bonus != 0
        and ability.rule
        != abi.STATIC_RULE["CONTROLLER_NONCOMBAT_OPPONENT_DAMAGE_BONUS"]
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["CONTROLLER_CREATURE_TOKEN_STATS"]
        and ability.creature_token_stats is not None
    ):
        valid = False
    if (
        ability.rule != abi.STATIC_RULE["CONTROLLER_TOKEN_CREATION_REPLACEMENT"]
        and ability.token_creation_replacement is not None
    ):
        valid = False
    if not valid:
        raise ValueError(f"Static parameters differ from the rules text: {definition}")


def entry_counter_total(spec, card):
    """Compile fixed counters or the typed announced-X entry policy.

    The existing table cell uses -1 for X; no persistent game word is added.
    CR 107.3/614.12: a nonspell entry has X=0, while a resolving spell retains X.
    """
    total = 0
    printed = {rule["ability_id"]: rule["text"] for rule in card["rules"]}
    for entry in spec.entry_counters:
        valid = (
            spec.kind == abi.CARD_KIND["CREATURE"]
            and entry.field == abi.F["counters"]
            and type(entry.amount) is int
            and type(entry.chosen_x) is bool
        )
        if entry.chosen_x:
            valid = (
                valid
                and len(spec.entry_counters) == 1
                and entry.amount == 0
                and printed.get(entry.ability)
                == "This creature enters with X +1/+1 counters on it."
            )
            total = -1
        else:
            valid = (
                valid
                and entry.amount == 1
                and printed.get(entry.ability)
                == "This creature enters with a +1/+1 counter on it."
            )
            total += entry.amount
        if not valid:
            raise ValueError(f"Unrepresented entry-counter profile: {spec.definition}")
    return total


def preparation_fields(spec, card):
    """The prepared face and whether this creature enters prepared."""
    preparation = spec.preparation
    if preparation is None:
        return 0, 0
    face = card["prepared_face"]
    printed = {r["ability_id"]: r["text"] for r in card["rules"]}
    if (
        spec.kind != abi.CARD_KIND["CREATURE"]
        or type(preparation.face) is not int
        or preparation.face <= 0
        or face != preparation.face
        or type(preparation.enters_ability) is not int
        or preparation.enters_ability < 0
        or (
            preparation.enters_ability
            and printed.get(preparation.enters_ability)
            != "This creature enters prepared."
        )
    ):
        raise ValueError(f"Unrepresented preparation profile: {spec.definition}")
    if not preparation.enters_ability:
        eligible = [
            trigger
            for trigger in spec.triggers
            if (
                (
                    (
                        printed.get(trigger.ability)
                        == "At the beginning of your upkeep, if this creature isn't prepared, it becomes prepared."
                        and trigger.turn_step == abi.STEP["UPKEEP"]
                        and trigger.relation == abi.RELATION["CONTROLLER"]
                        and trigger.condition == abi.CONDITION["SOURCE_NOT_PREPARED"]
                        and trigger.condition_min == 0
                    )
                    or (
                        printed.get(trigger.ability)
                        == "At the beginning of each end step, if three or more creatures died this turn, this creature becomes prepared."
                        and trigger.turn_step == abi.STEP["END"]
                        and trigger.relation == abi.RELATION["ANY"]
                        and trigger.condition == abi.CONDITION["DEATHS_AT_LEAST"]
                        and trigger.condition_min == 3
                    )
                )
                and trigger.event == abi.EVENT["PHASE_BEGAN"]
                and trigger.source_zone == abi.ZONE["battlefield"]
                and trigger.predicate == abi.PREDICATE["NONE"]
                and trigger.target_filter == 0
                and trigger.per_turn_limit == 0
                and PROGRAM_DEFINITIONS.get(trigger.program)
                == ((abi.OP["PREPARE_SOURCE"], 0, 0), (abi.OP["END"], 0, 0))
            )
        ]
        if len(eligible) != 1:
            raise ValueError(
                f"Unrepresented non-entry preparation producer: {spec.definition}"
            )
    return preparation.face, int(bool(preparation.enters_ability))


def entry_policy_tag(spec, card):
    policy = spec.entry_policy
    if policy is None:
        return abi.ENTRY_POLICY["ORDINARY"]
    printed = {rule["ability_id"]: rule["text"] for rule in card["rules"]}
    texts = {
        abi.ENTRY_POLICY[
            "TAPPED_UNLESS_BEHOLD"
        ]: "As this land enters, you may behold a Jace. If you don't, this land enters tapped.",
        abi.ENTRY_POLICY[
            "TAPPED_UNLESS_CONTROLLER_PLANESWALKER"
        ]: "This land enters tapped unless you control a planeswalker.",
        abi.ENTRY_POLICY["TAPPED"]: (
            "This land enters tapped.",
            "This land enters tapped. As it enters, choose a color.",
        ),
        abi.ENTRY_POLICY[
            "TAPPED_UNLESS_CONTROLLER_TWO_OTHER_LANDS"
        ]: "This land enters tapped unless you control two or more other lands.",
    }
    if (
        spec.kind != abi.CARD_KIND["LAND"]
        or type(policy.rule) is not int
        or policy.rule not in texts
        or type(policy.ability) is not int
        or printed.get(policy.ability)
        not in (
            texts[policy.rule]
            if isinstance(texts[policy.rule], tuple)
            else (texts[policy.rule],)
        )
    ):
        raise ValueError(f"Unrepresented entry policy: {spec.definition}")
    if bool(policy.behold_subtype) != (
        policy.rule == abi.ENTRY_POLICY["TAPPED_UNLESS_BEHOLD"]
    ) or (policy.behold_subtype and policy.behold_subtype != abi.SUBTYPE["JACE"]):
        raise ValueError("Invalid entry behold subtype")
    return policy.rule


def entry_color_choice_tag(spec, card):
    from mtgai.rules.card_specs import EntryColorChoiceSpec

    choice = spec.entry_color_choice
    if choice is None:
        return 0
    printed = {rule["ability_id"]: rule["text"] for rule in card["rules"]}
    if (
        not isinstance(choice, EntryColorChoiceSpec)
        or printed.get(choice.ability)
        != "This land enters tapped. As it enters, choose a color."
    ):
        raise ValueError("Entry color choice requires its printed as-enters rule")
    return 1


def entry_copy_tag(spec, card):
    if spec.entry_copy is None:
        return 0
    printed = {r["ability_id"]: r["text"] for r in card["rules"]}
    exception = spec.entry_copy.unless_vanishing
    expected = (
        "You may have this creature enter as a copy of any creature on the "
        "battlefield, except it has vanishing 3 if that creature doesn't have vanishing."
    )
    if (
        printed.get(spec.entry_copy.ability) != expected
        or exception is None
        or exception.counters != 3
        or exception.ability != 3303
    ):
        raise ValueError("Unknown entry-copy profile")
    return spec.entry_copy.ability


def load_catalog():
    definitions, activations = [], []
    cards = load_set(SET)
    for color, name in enumerate(("Plains", "Island", "Swamp", "Mountain", "Forest")):
        (basic,) = [c for c in cards.with_role("basic") if c.name == name]
        card = card_record(basic)
        definitions.append(row(card, abi.CARD_KIND["LAND"]))
        # Basic land types grant these mana abilities (CR 305.6). Native IDs are
        # protocol identities; mana classification comes from this rules service.
        activations.append(
            activation_row(
                card["grp"],
                1001 + color,
                abi.ZONE["battlefield"],
                mana=True,
                color=color,
                implemented=True,
            )
        )
    # Two cards defined in card_abilities rather than in card_definitions.
    card = card_record(cards.cards[YURIKO_BLADE])
    definitions.append(row(card, abi.CARD_KIND["CREATURE"]))

    instant = card_record(cards.cards[PROPHESIED_END])
    definitions.append(
        row(
            instant,
            abi.CARD_KIND["INSTANT"],
            program=PROGRAM_STARTS["prophesied_end"],
            target_filter=abi.TARGET_FILTER["CREATURE"],
        )
    )
    registered = {spec[abi.CARD["definition"]] for spec in definitions}
    for spec in CARD_MODULES:
        card = card_record(cards.cards[spec.definition])
        prepared_face, enters_prepared = preparation_fields(spec, card)
        validate_copiable_additions(spec, card)
        validate_source_token_copy(spec, card)
        validate_temporary_and_delayed_copies(spec, card)
        validate_land_threshold_destroy_token(spec, card)
        validate_mill_reflexive_tapped_return(spec, card)
        validate_conditional_exile_return(spec, card)
        uncounterable = [
            r for r in card["rules"] if r["text"] == "This spell can't be countered."
        ]
        if (
            type(spec.inherent_uncounterable) is not int
            or spec.inherent_uncounterable < 0
            or bool(spec.inherent_uncounterable) != bool(uncounterable)
            or (
                uncounterable
                and (
                    len(uncounterable) != 1
                    or uncounterable[0]["ability_id"] != spec.inherent_uncounterable
                )
            )
        ):
            raise ValueError("Inherent counter prevention differs from printed card")
        validate_spell_modes(spec, card)
        permission = spec.graveyard_cast_permission
        threshold_text = "Threshold — You can't cast this spell unless there are seven or more cards in your graveyard."
        threshold_rules = [r for r in card["rules"] if r["text"] == threshold_text]
        if permission is not None:
            from mtgai.rules.card_specs import GraveyardCastPermissionSpec

            if (
                not isinstance(permission, GraveyardCastPermissionSpec)
                or type(permission.minimum) is not int
                or permission.minimum != 7
                or len(threshold_rules) != 1
                or threshold_rules[0]["ability_id"] != permission.ability
            ):
                raise ValueError("Graveyard cast permission differs from printed card")
        elif threshold_rules:
            raise ValueError("Printed graveyard cast permission needs a declaration")
        reduction = spec.noncreature_cast_reduction
        if reduction is not None:
            from mtgai.rules.card_specs import NoncreatureCastReductionSpec

            if (
                not isinstance(reduction, NoncreatureCastReductionSpec)
                or type(reduction.amount) is not int
                or reduction.amount <= 0
                or not any(
                    r["ability_id"] == reduction.ability
                    and r["text"]
                    == f"This spell costs {{{reduction.amount}}} less to cast if you've cast a noncreature spell this turn."
                    for r in card["rules"]
                )
            ):
                raise ValueError(
                    "Intrinsic cast-history reduction differs from printing"
                )
        conditional_reduction = spec.conditional_generic_reduction
        if conditional_reduction is not None:
            from mtgai.rules.card_specs import ConditionalGenericReductionSpec

            if not isinstance(
                conditional_reduction, ConditionalGenericReductionSpec
            ) or not any(
                rule["ability_id"] == conditional_reduction.ability
                and rule["text"] == conditional_reduction.printed_text()
                for rule in card["rules"]
            ):
                raise ValueError(
                    "Conditional intrinsic reduction differs from printing"
                )
        enchant = [r for r in card["rules"] if r["text"] == "Enchant creature"]
        other_enchant = [
            r
            for r in card["rules"]
            if r["text"] == "Enchant artifact or non-Aura enchantment"
        ]
        if bool(spec.enchant_artifact_or_nonaura) != bool(other_enchant) or (
            spec.enchant_artifact_or_nonaura
            and (
                spec.enchant_creature
                or spec.enchant_artifact_or_nonaura != other_enchant[0]["ability_id"]
                or "Aura" not in card["subtypes"].split()
            )
        ):
            raise ValueError("Aura declaration differs from printed enchant rule")
        if bool(spec.enchant_creature) != bool(enchant) or (
            spec.enchant_creature
            and (
                spec.enchant_creature != enchant[0]["ability_id"]
                or "Aura" not in card["subtypes"].split()
            )
        ):
            raise ValueError("Aura declaration differs from printed enchant rule")
        if card["grp"] != spec.definition or spec.definition in registered:
            raise ValueError(
                f"Card module identity mismatch or duplicate: {spec.definition}"
            )
        replicate = {}
        if spec.replicate is not None:
            from mtgai.rules.card_specs import ReplicateSpec

            cost = spec.replicate
            if (
                not isinstance(cost, ReplicateSpec)
                or type(cost.generic) is not int
                or not 0 < cost.generic < 2**31
                or not any(
                    rule["ability_id"] == cost.ability
                    and rule["text"] == f"Replicate {{{cost.generic}}}"
                    for rule in card["rules"]
                )
            ):
                raise ValueError("Replicate declaration differs from printed card")
            replicate = dict(
                replicate_generic=cost.generic, replicate_ability=cost.ability
            )
        elif any(rule["text"].startswith("Replicate ") for rule in card["rules"]):
            raise ValueError("Printed replicate needs a declaration")
        sacrifice_or_pay = {}
        if spec.sacrifice_or_pay is not None:
            from mtgai.rules.card_specs import SacrificeOrPaySpec

            cost = spec.sacrifice_or_pay
            if (
                not isinstance(cost, SacrificeOrPaySpec)
                or cost.types
                != abi.CARD_TYPE["CREATURE"] | abi.CARD_TYPE["PLANESWALKER"]
                or type(cost.generic) is not int
                or not 0 < cost.generic < 2**31
            ):
                raise ValueError("Invalid sacrifice-or-pay additional cost")
            expected = (
                "As an additional cost to cast this spell, sacrifice a creature or "
                f"planeswalker or pay {{{cost.generic}}}."
            )
            if not any(
                r["ability_id"] == cost.ability and r["text"] == expected
                for r in card["rules"]
            ):
                raise ValueError("Sacrifice-or-pay cost differs from printed card")
            sacrifice_or_pay = dict(
                sacrifice_or_pay_types=cost.types,
                sacrifice_or_pay_generic=cost.generic,
                sacrifice_or_pay_ability=cost.ability,
            )
        behold = (
            dict(behold_subtype=spec.entry_policy.behold_subtype)
            if spec.entry_policy and spec.entry_policy.behold_subtype
            else {}
        )
        if spec.behold_or_pay is not None:
            from mtgai.rules.card_specs import BeholdOrPaySpec

            cost = spec.behold_or_pay
            if (
                not isinstance(cost, BeholdOrPaySpec)
                or cost.subtype != abi.SUBTYPE["JACE"]
                or cost.generic != 1
            ):
                raise ValueError("Unsupported named Behold/additional mana cost")
            expected = (
                "As an additional cost to cast this spell, behold a Jace or pay {1}."
            )
            if not any(
                r["ability_id"] == cost.ability and r["text"] == expected
                for r in card["rules"]
            ):
                raise ValueError("Additional cost differs from printed card")
            behold = dict(behold_subtype=cost.subtype, behold_generic=cost.generic)
        flashback = {}
        if spec.flashback is not None:
            from mtgai.rules.card_specs import FlashbackSpec

            if not isinstance(spec.flashback, FlashbackSpec):
                raise TypeError("Invalid flashback declaration")
            from mtgai.rules.ability_specs import SelectedDiscardCostSpec

            discard = spec.flashback.selected_discard
            if discard is not None and not isinstance(discard, SelectedDiscardCostSpec):
                raise TypeError("Invalid flashback selected discard cost")
            text = "Flashback " + spec.flashback.cost
            if discard is not None:
                text = (
                    "Flashback—"
                    + spec.flashback.cost
                    + ", "
                    + discard.printed_cost()
                    + "."
                )
            expected = dict(ability_id=spec.flashback.ability, text=text)
            printed_flashback = [
                r
                for r in card["rules"]
                if r["text"].startswith(("Flashback ", "Flashback—"))
            ]
            if (
                spec.kind not in (abi.CARD_KIND["INSTANT"], abi.CARD_KIND["SORCERY"])
                or len(printed_flashback) != 1
                or any(printed_flashback[0][k] != v for k, v in expected.items())
            ):
                raise ValueError("Flashback declaration differs from printed card")
            flashback = {
                "flashback": 1,
                "flashback_selected_discard": discard.descriptor() if discard else 0,
                **{
                    "flashback_" + k: v
                    for k, v in parse_mana_cost(spec.flashback.cost).fields().items()
                },
            }
        elif any(
            r["text"].startswith(("Flashback ", "Flashback—")) for r in card["rules"]
        ):
            raise ValueError("Printed flashback needs a declaration")
        definitions.append(
            row(
                card,
                spec.kind,
                program=PROGRAM_STARTS[spec.program],
                target_filter=abi.TARGET_FILTER["CREATURE"]
                if spec.enchant_creature
                else abi.TARGET_FILTER["ARTIFACT_OR_NONAURA_ENCHANTMENT"]
                if spec.enchant_artifact_or_nonaura
                else spec.target_filter,
                enchant_filter=abi.TARGET_FILTER["CREATURE"]
                if spec.enchant_creature
                else abi.TARGET_FILTER["ARTIFACT_OR_NONAURA_ENCHANTMENT"]
                if spec.enchant_artifact_or_nonaura
                else 0,
                keywords=spec.keywords,
                inherent_uncounterable=bool(spec.inherent_uncounterable),
                flash=spec.flash,
                noncreature_cast_reduction=reduction.amount if reduction else 0,
                conditional_generic_reduction=conditional_reduction.amount
                if conditional_reduction
                else 0,
                generic_reduction_condition=conditional_reduction.condition
                if conditional_reduction
                else abi.SPELL_COST_CONDITION["NONE"],
                flashback=flashback,
                behold=behold,
                sacrifice_or_pay=sacrifice_or_pay,
                replicate=replicate,
                characteristic_pt=spec.characteristic_pt,
                graveyard_cast_minimum=permission.minimum if permission else 0,
                colors=token_profile_colors(spec, card, cards),
                enters_plus_counters=entry_counter_total(spec, card),
                prepared_face=prepared_face,
                enters_prepared=enters_prepared,
                entry_policy=entry_policy_tag(spec, card),
                entry_color_choice=entry_color_choice_tag(spec, card),
                entry_copy=entry_copy_tag(spec, card),
                copy_vanishing_ability=(
                    spec.entry_copy.unless_vanishing.ability
                    if spec.entry_copy and spec.entry_copy.unless_vanishing
                    else 0
                ),
                copy_vanishing_counters=(
                    spec.entry_copy.unless_vanishing.counters
                    if spec.entry_copy and spec.entry_copy.unless_vanishing
                    else 0
                ),
                cast_profile=(
                    abi.CAST_PROFILE["PREPARED_ONLY"]
                    if spec.prepared_only
                    else abi.CAST_PROFILE["ORDINARY"]
                ),
            )
        )
        validate_printed_trigger_occurrences(spec, card)
        printed = {rule["ability_id"]: rule for rule in card["rules"]}
        if spec.flash != any(rule["text"] == "Flash" for rule in card["rules"]):
            raise ValueError(
                f"Flash declaration must match printed card: {spec.definition}"
            )
        keyword_rules = {
            rule["ability_id"]: abi.KEYWORD[rule["text"].upper().replace(" ", "_")]
            for rule in card["rules"]
            if rule["text"].upper().replace(" ", "_") in abi.KEYWORD
        }
        if spec.kind in (
            abi.CARD_KIND["LAND"],
            abi.CARD_KIND["CREATURE"],
            abi.CARD_KIND["ENCHANTMENT"],
            abi.CARD_KIND["ARTIFACT"],
            abi.CARD_KIND["PLANESWALKER"],
        ):
            mask = 0
            for value in keyword_rules.values():
                mask |= value
            if spec.keywords != mask:
                raise ValueError(
                    f"Permanent module must declare every printed keyword: {spec.definition}"
                )
            covered = (
                set(keyword_rules)
                | ({reduction.ability} if reduction else set())
                | ({conditional_reduction.ability} if conditional_reduction else set())
                | ({permission.ability} if permission else set())
                | (
                    {spec.inherent_uncounterable}
                    if spec.inherent_uncounterable
                    else set()
                )
                | {
                    rule["ability_id"]
                    for rule in card["rules"]
                    if spec.flash and rule["text"] == "Flash"
                }
                | {ability.ability for ability in spec.activations}
                | {
                    ability.granting_ability or ability.ability
                    for ability in spec.mana_abilities
                }
                | {ability.ability for ability in spec.loyalty_abilities}
                | {
                    trigger.granting_ability or trigger.ability
                    for trigger in spec.triggers
                }
                | {ability.ability for ability in spec.statics}
                | (
                    {spec.characteristic_pt.ability}
                    if spec.characteristic_pt
                    else set()
                )
                | {ability.ability for ability in spec.equip_abilities}
                | {ability.ability for ability in spec.basic_landcycling}
                | {ability.ability for ability in spec.entry_counters}
                | (
                    {spec.preparation.enters_ability}
                    if spec.preparation and spec.preparation.enters_ability
                    else set()
                )
                | ({spec.entry_copy.ability} if spec.entry_copy else set())
                | {v.ability for v in spec.vanishing}
                | ({spec.entry_policy.ability} if spec.entry_policy else set())
                | ({spec.enchant_creature} if spec.enchant_creature else set())
                | (
                    {spec.enchant_artifact_or_nonaura}
                    if spec.enchant_artifact_or_nonaura
                    else set()
                )
                | (
                    {spec.entry_color_choice.ability}
                    if spec.entry_color_choice
                    else set()
                )
            )
            if covered != set(printed):
                raise ValueError(f"Unrepresented permanent ability: {spec.definition}")
        if spec.characteristic_pt is not None:
            characteristic = spec.characteristic_pt
            if (
                spec.kind != abi.CARD_KIND["CREATURE"]
                or card["power"] != "*"
                or card["toughness"]
                != ("2" if isinstance(characteristic, DomainPowerSpec) else "1+*")
                or printed[characteristic.ability]["text"]
                != characteristic.printed_text(card["name"])
            ):
                raise ValueError("Unrepresented characteristic-defining P/T printing")
        for ability in spec.statics:
            # Some checks expect generic wording ("This creature has ..."), some
            # the printed name; accept either form of the text.
            text = printed[ability.ability]["text"]
            try:
                validate_static_ability(
                    ability, text, spec.definition, source_name=card["name"]
                )
            except ValueError:
                validate_static_ability(
                    ability,
                    generic_self_reference(text, card["name"]),
                    spec.definition,
                    source_name=card["name"],
                )
            if ability.equipped_stats is not None:
                clause = parse_equipped_clause(printed[ability.ability]["text"])
                grants = [
                    t for t in spec.triggers if t.granting_ability == ability.ability
                ]
                if len(grants) != int(clause.trigger is not None):
                    raise ValueError(
                        "Unrepresented or unexpected equipped trigger clause"
                    )
                for trigger in grants:
                    validate_granted_trigger(trigger, clause)
        for provider in spec.statics:
            if provider.attached_activation is not None:
                grant = provider.attached_activation
                if (
                    provider.rule
                    != abi.STATIC_RULE["ATTACHED_CREATURE_GRANTED_ACTIVATION"]
                ):
                    raise ValueError(
                        "Attached activation requires its live attachment rule"
                    )
                activations.append(
                    activation_row(
                        spec.definition,
                        grant.ability,
                        abi.ZONE["battlefield"],
                        implemented=True,
                        program=PROGRAM_STARTS[grant.program],
                        tap_cost=True,
                        granting_ability=provider.ability,
                    )
                )
            if provider.granted_loyalty is not None:
                grant = provider.granted_loyalty
                if (
                    provider.rule
                    != abi.STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"]
                ):
                    raise ValueError(
                        "Granted loyalty requires its explicit live-recipient rule"
                    )
                activations.append(
                    activation_row(
                        spec.definition,
                        grant.ability,
                        abi.ZONE["battlefield"],
                        implemented=True,
                        program=PROGRAM_STARTS[grant.program],
                        loyalty=True,
                        loyalty_cost=grant.cost,
                        granting_ability=provider.ability,
                        target_filter=grant.target_roles.primary
                        if grant.target_roles
                        else grant.target_filter,
                        secondary_target_filter=grant.target_roles.secondary
                        if grant.target_roles
                        else 0,
                    )
                )
        for cycling in spec.basic_landcycling:
            from mtgai.rules.card_specs import BasicLandcyclingSpec

            if (
                not isinstance(cycling, BasicLandcyclingSpec)
                or type(cycling.ability) is not int
                or cycling.ability <= 0
                or cycling.cost != "{2}"
                or printed[cycling.ability]["text"]
                != "Basic landcycling " + cycling.cost
            ):
                raise ValueError("Basic landcycling requires its printed typed cost")
            activations.append(
                activation_row(
                    spec.definition,
                    cycling.ability,
                    abi.ZONE["hand"],
                    implemented=True,
                    program=PROGRAM_STARTS["basic_landcycling"],
                    cost=cycling.cost,
                    source_move_to=abi.ZONE["graveyard"],
                )
            )
        exhaust_abilities = sorted(
            ability.ability for ability in spec.activations if ability.exhaust
        )
        if len(exhaust_abilities) > 30 or len(set(exhaust_abilities)) != len(
            exhaust_abilities
        ):
            raise ValueError(
                "Exhaust identities exceed their per-printing bit capacity"
            )
        for ability in spec.activations:
            rule = printed[ability.ability]
            if type(ability.tap) is not bool or (
                ability.tap and ability.source_zone != abi.ZONE["battlefield"]
            ):
                raise ValueError("Tap-symbol costs require a battlefield source")
            if ability.self_sacrifice is not None and (
                ability.source_zone != abi.ZONE["battlefield"]
                or ability.source_move_to != abi.ZONE["graveyard"]
            ):
                raise ValueError(
                    "Self-sacrifice requires a battlefield source movement"
                )
            pieces = [ability.cost] if ability.cost else []
            if ability.tap:
                pieces.append("{T}")
            printed_cost = ", ".join(pieces)
            if ability.source_move_to >= 0:
                profile = (ability.source_zone, ability.source_move_to)
                if profile == (abi.ZONE["graveyard"], abi.ZONE["exile"]):
                    printed_cost += ", Exile this card from your graveyard"
                elif profile == (abi.ZONE["battlefield"], abi.ZONE["graveyard"]):
                    from mtgai.rules.ability_specs import SelfSacrificeCostSpec

                    if not isinstance(ability.self_sacrifice, SelfSacrificeCostSpec):
                        raise TypeError(
                            "Source sacrifice requires typed printed self-reference"
                        )
                    pieces = [ability.cost] if ability.cost else []
                    if ability.tap:
                        pieces.append("{T}")
                    pieces.append(ability.self_sacrifice.printed_cost())
                    printed_cost = ", ".join(pieces)
                elif profile == (abi.ZONE["battlefield"], abi.ZONE["exile"]):
                    from mtgai.rules.ability_specs import SelfExileCostSpec

                    if not isinstance(ability.self_exile, SelfExileCostSpec):
                        raise TypeError("Source exile requires a typed self-reference")
                    if ability.self_exile.name != card["name"]:
                        raise ValueError("Source exile must name its printed card")
                    printed_cost += ", " + ability.self_exile.printed_cost()
                elif profile == (abi.ZONE["hand"], abi.ZONE["exile"]):
                    printed_cost += ", Exile this card from your hand"
                elif profile == (abi.ZONE["hand"], abi.ZONE["graveyard"]):
                    printed_cost += ", Discard this card"
                else:
                    raise ValueError(
                        f"Unsupported source-movement cost profile: {spec.definition}"
                    )
            if ability.selected_sacrifice is not None:
                from mtgai.rules.ability_specs import SelectedSacrificeCostSpec

                if not isinstance(
                    ability.selected_sacrifice, SelectedSacrificeCostSpec
                ):
                    raise TypeError("Selected sacrifice requires its typed declaration")
                pieces = [ability.cost] if ability.cost else []
                if ability.tap:
                    pieces.append("{T}")
                if ability.source_move_to >= 0:
                    pieces.append(printed_cost.split(", ", 1)[1])
                pieces.append(ability.selected_sacrifice.printed_cost())
                printed_cost = ", ".join(pieces)
            if ability.selected_other_graveyard_creature_exile is not None:
                from mtgai.rules.ability_specs import (
                    SelectedOtherGraveyardCreatureExileCostSpec,
                )

                if not isinstance(
                    ability.selected_other_graveyard_creature_exile,
                    SelectedOtherGraveyardCreatureExileCostSpec,
                ):
                    raise TypeError("Selected graveyard exile requires its typed cost")
                if ability.selected_sacrifice is not None:
                    raise ValueError(
                        "Selected movement costs share one participant envelope"
                    )
                printed_cost += ", " if printed_cost else ""
                printed_cost += (
                    ability.selected_other_graveyard_creature_exile.printed_cost()
                )
            if ability.selected_tap is not None:
                from mtgai.rules.ability_specs import SelectedTapCostSpec

                if not isinstance(ability.selected_tap, SelectedTapCostSpec):
                    raise TypeError("Selected tap cost requires its typed declaration")
                printed_cost += ", " if printed_cost else ""
                printed_cost += ability.selected_tap.printed_cost()
            if ability.selected_discard is not None:
                from mtgai.rules.ability_specs import SelectedDiscardCostSpec

                if not isinstance(ability.selected_discard, SelectedDiscardCostSpec):
                    raise TypeError("Selected discard requires its typed declaration")
                printed_cost += ", " if printed_cost else ""
                printed_cost += ability.selected_discard.printed_cost()
            if type(ability.sorcery_only) is not bool or ability.sorcery_only != rule[
                "text"
            ].split(" (", 1)[0].endswith("Activate only as a sorcery."):
                raise ValueError("Activation timing requires its printed declaration")
            if type(ability.own_turn_only) is not bool or ability.own_turn_only != rule[
                "text"
            ].endswith("Activate only during your turn."):
                raise ValueError("Own-turn activation requires its printed declaration")
            from mtgai.rules.ability_specs import CompletedLookActivationSpec

            look_restriction = CompletedLookActivationSpec().printed_restriction()
            if ability.completed_look is not None and not isinstance(
                ability.completed_look, CompletedLookActivationSpec
            ):
                raise TypeError(
                    "Completed-look eligibility requires its typed declaration"
                )
            if (ability.completed_look is not None) != rule["text"].endswith(
                look_restriction
            ):
                raise ValueError("Completed-look eligibility differs from printed card")
            if type(ability.exhaust) is not bool or ability.exhaust != rule[
                "text"
            ].startswith("Exhaust — "):
                raise ValueError("Exhaust requires its printed declaration")
            if ability.exhaust:
                if ability.source_zone != abi.ZONE["battlefield"]:
                    raise ValueError("Exhaust requires a permanent source")
                printed_cost = "Exhaust — " + printed_cost
            from mtgai.rules.ability_specs import GraveyardThresholdActivationSpec

            threshold_text = GraveyardThresholdActivationSpec().printed_restriction()
            if ability.graveyard_threshold is not None and not isinstance(
                ability.graveyard_threshold, GraveyardThresholdActivationSpec
            ):
                raise TypeError("Graveyard threshold requires its typed declaration")
            if (ability.graveyard_threshold is not None) != (
                rule["text"].startswith("Threshold — ")
                and rule["text"].endswith(threshold_text)
            ):
                raise ValueError("Graveyard activation threshold differs from printing")
            if ability.graveyard_threshold is not None:
                if ability.source_zone != abi.ZONE["battlefield"]:
                    raise ValueError("Threshold activation requires a permanent source")
                printed_cost = "Threshold — " + printed_cost
            printed_costs = {printed_cost}
            from mtgai.rules.ability_specs import OpponentNoncombatDamageActivationSpec

            damage_restriction = (
                OpponentNoncombatDamageActivationSpec().printed_restriction()
            )
            if ability.opponent_noncombat_damage is not None and not isinstance(
                ability.opponent_noncombat_damage, OpponentNoncombatDamageActivationSpec
            ):
                raise TypeError(
                    "Opponent noncombat damage requires its typed declaration"
                )
            if (ability.opponent_noncombat_damage is not None) != rule["text"].endswith(
                damage_restriction
            ):
                raise ValueError("Opponent noncombat damage differs from printed card")
            if ability.tap and ability.cost:
                separate = ability.cost + ", {T}"
                grouped = ability.cost + "{T}"
                if printed_cost.startswith(separate):
                    printed_costs.add(grouped + printed_cost[len(separate) :])
            if rule["text"].split(":", 1)[0] not in printed_costs:
                raise ValueError(
                    f"Activation requires its printed declared cost: {spec.definition}"
                )
            activations.append(
                activation_row(
                    spec.definition,
                    ability.ability,
                    ability.source_zone,
                    implemented=True,
                    program=PROGRAM_STARTS[ability.program],
                    target_filter=ability.target_filter,
                    exhaust_mask=(1 << exhaust_abilities.index(ability.ability))
                    if ability.exhaust
                    else 0,
                    cost=ability.cost,
                    source_move_to=ability.source_move_to,
                    tap_cost=ability.tap,
                    selected_tap_types=ability.selected_tap.types
                    if ability.selected_tap
                    else 0,
                    selected_tap_count=ability.selected_tap.count
                    if ability.selected_tap
                    else 0,
                    sorcery_only=ability.sorcery_only,
                    own_turn_only=ability.own_turn_only,
                    selected_discard=ability.selected_discard.descriptor()
                    if ability.selected_discard is not None
                    else 0,
                    selected_other_graveyard_creature_exile=(
                        ability.selected_other_graveyard_creature_exile is not None
                    ),
                    graveyard_threshold_minimum=(
                        ability.graveyard_threshold.minimum
                        if ability.graveyard_threshold is not None
                        else 0
                    ),
                    requires_completed_look=ability.completed_look is not None,
                    requires_opponent_noncombat_damage=(
                        ability.opponent_noncombat_damage is not None
                    ),
                    selected_sacrifice_other=(
                        ability.selected_sacrifice.other
                        if ability.selected_sacrifice
                        else False
                    ),
                    selected_sacrifice_types=(
                        ability.selected_sacrifice.types
                        if ability.selected_sacrifice
                        else 0
                    ),
                )
            )
        for ability in spec.equip_abilities:
            wording = f"Equip {ability.cost}"
            if ability.target_counter_reduction is not None and not isinstance(
                ability.target_counter_reduction, TargetCounterCostReductionSpec
            ):
                raise TypeError("Equip reduction requires its typed declaration")
            if ability.target_counter_reduction is not None:
                wording += ". " + ability.target_counter_reduction.printed_restriction()
            if (
                "Equipment" not in card.get("subtypes", "").split()
                or printed[ability.ability]["text"] != wording
            ):
                raise ValueError(f"Equip differs from printed card: {spec.definition}")
            activations.append(
                activation_row(
                    spec.definition,
                    ability.ability,
                    abi.ZONE["battlefield"],
                    implemented=True,
                    program=PROGRAM_STARTS["equip_source"],
                    target_filter=abi.TARGET_FILTER["FRIENDLY_CREATURE"],
                    cost=ability.cost,
                    sorcery_only=True,
                    target_counter_reduction=ability.target_counter_reduction,
                )
            )
        for ability in spec.loyalty_abilities:
            rule = printed[ability.ability]
            if spec.kind != abi.CARD_KIND["PLANESWALKER"] or (
                rule["loyalty_cost"] != "-X"
                if ability.variable_cost
                else int(rule["loyalty_cost"]) != ability.cost
            ):
                raise ValueError(
                    f"Loyalty cost differs from rules text: {spec.definition}"
                )
            activations.append(
                activation_row(
                    spec.definition,
                    ability.ability,
                    abi.ZONE["battlefield"],
                    implemented=True,
                    program=PROGRAM_STARTS[ability.program],
                    loyalty=True,
                    loyalty_cost=ability.cost,
                    variable_loyalty=ability.variable_cost,
                    loyalty_subtype=ability.loyalty_subtype,
                    loyalty_minimum=ability.loyalty_minimum,
                    target_filter=ability.target_roles.primary
                    if ability.target_roles
                    else ability.target_filter,
                    secondary_target_filter=ability.target_roles.secondary
                    if ability.target_roles
                    else 0,
                    targets_distinct=bool(
                        ability.target_roles and ability.target_roles.distinct
                    ),
                )
            )
        for ability in spec.mana_abilities:
            if ability.granting_ability:
                text = '{3}, Exile this card from your hand: Target land gains "{T}: Add {C}{C}" until this card is cast from exile. You may cast this card for as long as it remains exiled.'
                provider = next(
                    (
                        a
                        for a in spec.activations
                        if a.ability == ability.granting_ability
                    ),
                    None,
                )
                if (
                    provider is None
                    or printed[provider.ability]["text"] != text
                    or ability.color != 5
                    or ability.amount != 2
                    or ability.color_choices
                    or ability.sacrifice
                    or ability.restriction
                    or ability.chosen_entry_color
                    or ability.distinct_power_amount
                    or ability.source_zone != abi.ZONE["battlefield"]
                    or not any(
                        p.name == provider.program
                        and p.instructions
                        == (
                            (
                                abi.OP["GRANT_LAND_MANA_UNTIL_EXILE_CAST"],
                                ability.ability,
                                0,
                            ),
                            (abi.OP["END"], 0, 0),
                        )
                        for p in spec.programs
                    )
                ):
                    raise ValueError(
                        "External mana grant differs from printed printed clause"
                    )
                activations.append(
                    activation_row(
                        spec.definition,
                        ability.ability,
                        ability.source_zone,
                        mana=True,
                        color=ability.color,
                        amount=ability.amount,
                        granting_ability=ability.granting_ability,
                        implemented=True,
                    )
                )
                continue
            # These are explicit reusable profiles, checked against printed
            # rules. The provider cannot classify an arbitrary activation as mana.
            distinct = (
                ability.distinct_power_amount
                and ability.color == -1
                and ability.amount == 1
                and ability.color_choices == 31
                and not ability.sacrifice
                and not ability.chosen_entry_color
            )
            entry_chosen = (
                ability.chosen_entry_color
                and spec.entry_color_choice is not None
                and ability.color == -1
                and ability.amount == 1
                and not ability.color_choices
                and not ability.sacrifice
            )
            fixed = (
                0 <= ability.color < abi.MANA_TYPE_COUNT
                and ability.amount == 1
                and ability.color_choices == 0
                and not ability.sacrifice
            )
            chosen_sacrifice = (
                ability.color == -1
                and type(ability.amount) is int
                and ability.amount in (1, 3)
                and ability.color_choices == 31
                and ability.sacrifice
            )
            chosen_any_color = (
                ability.color == -1
                and ability.amount == 1
                and type(ability.color_choices) is int
                and ability.color_choices == 31
                and not ability.sacrifice
            )
            chosen_pair = (
                ability.color == -1
                and ability.amount == 1
                and type(ability.color_choices) is int
                and ability.color_choices > 0
                and not (ability.color_choices & ~31)
                and ability.color_choices.bit_count() == 2
                and not ability.sacrifice
            )
            if ability.source_zone != abi.ZONE["battlefield"] or not (
                fixed
                or chosen_sacrifice
                or chosen_pair
                or chosen_any_color
                or entry_chosen
                or distinct
            ):
                raise ValueError(f"Unsupported tap-mana profile: {spec.definition}")
            if distinct:
                text = "{T}: Choose a color. Add one mana of that color for each different power among creatures you control."
            elif entry_chosen:
                text = "{T}: Add one mana of the chosen color."
            elif chosen_any_color:
                text = "{T}: Add one mana of any color."
            elif fixed:
                text = "{T}: Add {" + "WUBRGC"[ability.color] + "}."
            elif chosen_pair:
                symbols = [
                    "{" + color + "}"
                    for index, color in enumerate("WUBRG")
                    if ability.color_choices & (1 << index)
                ]
                text = "{T}: Add " + " or ".join(symbols) + "."
            elif ability.amount == 1:
                text = "{T}, Sacrifice this token: Add one mana of any color."
            else:
                text = "{T}, Sacrifice this token: Add three mana of any one color."
            if (
                type(ability.restriction) is not int
                or ability.restriction not in abi.MANA_RESTRICTION.values()
            ):
                raise ValueError(f"Unsupported mana restriction: {spec.definition}")
            if ability.restriction == abi.MANA_RESTRICTION["NOT_HAND_SPELL"]:
                text += " This mana can't be spent to cast spells from your hand."
            if ability.restriction == abi.MANA_RESTRICTION["PLANESWALKER_SPELL"]:
                text += " Spend this mana only to cast a planeswalker spell."
            valid_texts = {text}
            if chosen_pair:
                alternative = "{T}: Add " + " or ".join(reversed(symbols)) + "."
                if ability.restriction == abi.MANA_RESTRICTION["NOT_HAND_SPELL"]:
                    alternative += (
                        " This mana can't be spent to cast spells from your hand."
                    )
                valid_texts.add(alternative)
            if printed[ability.ability]["text"] not in valid_texts:
                raise ValueError(
                    f"Tap-mana ability differs from rules text: {spec.definition}"
                )
            activations.append(
                activation_row(
                    spec.definition,
                    ability.ability,
                    ability.source_zone,
                    mana=True,
                    color=ability.color,
                    amount=ability.amount,
                    color_choices=ability.color_choices,
                    chosen_entry_color=ability.chosen_entry_color,
                    distinct_power_amount=ability.distinct_power_amount,
                    sacrifice=ability.sacrifice,
                    mana_restriction=ability.restriction,
                    implemented=True,
                )
            )
        registered.add(spec.definition)
    # Cosmetic printings share their canonical card's rows.
    for printing, canonical in sorted(cards.alternate_printings.items()):
        card_rows = [d for d in definitions if d[abi.CARD["definition"]] == canonical]
        ability_rows = [
            a for a in activations if a[abi.ACTIVATION["definition"]] == canonical
        ]
        for source, table, field in (
            (card_rows, definitions, abi.CARD["definition"]),
            (ability_rows, activations, abi.ACTIVATION["definition"]),
        ):
            for original in source:
                copy = list(original)
                copy[field] = printing
                table.append(copy)
    for definition in definitions:
        face_id = definition[abi.CARD["prepared_face"]]
        if not face_id:
            continue
        face = next(
            (d for d in definitions if d[abi.CARD["definition"]] == face_id), None
        )
        if (
            face is None
            or face[abi.CARD["cast_profile"]] != abi.CAST_PROFILE["PREPARED_ONLY"]
            or face[abi.CARD["kind"]]
            not in (abi.CARD_KIND["INSTANT"], abi.CARD_KIND["SORCERY"])
        ):
            raise ValueError("Preparation requires an admitted inset spell profile")
    return definitions, activations


def row(
    card,
    kind,
    *,
    program=None,
    target_filter=abi.TARGET_FILTER["NONE"],
    keywords=0,
    inherent_uncounterable=False,
    flash=False,
    flashback=None,
    behold=None,
    sacrifice_or_pay=None,
    replicate=None,
    characteristic_pt=None,
    graveyard_cast_minimum=0,
    enters_plus_counters=0,
    prepared_face=0,
    enters_prepared=0,
    cast_profile=abi.CAST_PROFILE["ORDINARY"],
    entry_policy=abi.ENTRY_POLICY["ORDINARY"],
    entry_color_choice=0,
    entry_copy=0,
    copy_vanishing_ability=0,
    copy_vanishing_counters=0,
    enchant_filter=0,
    colors=None,
    noncreature_cast_reduction=0,
    conditional_generic_reduction=0,
    generic_reduction_condition=abi.SPELL_COST_CONDITION["NONE"],
):
    token = bool(card.get("token", False) or "Token" in card["card_type"].split())
    if kind == abi.CARD_KIND["LAND"]:
        cost_text = ""
    elif token:
        # Predefined token metadata can omit its absent mana cost. A copied
        # token profile that supplies a cost keeps that cost and mana value.
        cost_text = card.get("mana_text", "")
    else:
        cost_text = card["mana_text"]
    cost = parse_mana_cost(cost_text)
    values = {key: 0 for key in abi.CARD}
    values.update(flashback or {})
    values.update(behold or {})
    values.update(sacrifice_or_pay or {})
    values.update(replicate or {})
    values.update(
        definition=card["grp"],
        kind=kind,
        legendary=int("Legendary" in card["card_type"]),
        # Exact printed English-name identity, not a possibly colliding title ID.
        # Rules look this up through the current copiable face, not original grp.
        name_key=name_key(card.get("name")),
        flash=int(flash),
        inherent_uncounterable=int(inherent_uncounterable),
        noncreature_cast_reduction=noncreature_cast_reduction,
        conditional_generic_reduction=conditional_generic_reduction,
        generic_reduction_condition=generic_reduction_condition,
        token=int(token),
        types=type_mask(card["card_type"]),
        subtypes=subtype_mask(card.get("subtypes", "")),
        mountain=int("Mountain" in card.get("subtypes", "").split()),
        plains=int("Plains" in card.get("subtypes", "").split()),
        island=int("Island" in card.get("subtypes", "").split()),
        equipment=int("Equipment" in card.get("subtypes", "").split()),
        enchant_filter=enchant_filter,
        target_filter=target_filter,
        enters_plus_counters=enters_plus_counters,
        mana_value=cost.mana_value,
        prepared_face=prepared_face,
        enters_prepared=enters_prepared,
        cast_profile=cast_profile,
        entry_policy=entry_policy,
        entry_color_choice=entry_color_choice,
        entry_copy=entry_copy,
        copy_vanishing_ability=copy_vanishing_ability,
        copy_vanishing_counters=copy_vanishing_counters,
        characteristic_pt=(
            2
            if isinstance(characteristic_pt, DomainPowerSpec)
            else int(characteristic_pt is not None)
        ),
        x_symbols=cost.x_symbols,
        mana_cost_present=int(bool(cost_text)),
        basic_land_types=sum(
            1 << i
            for i, name in enumerate(
                ("Plains", "Island", "Swamp", "Mountain", "Forest")
            )
            if name in card.get("subtypes", "").split()
        ),
        graveyard_cast_minimum=graveyard_cast_minimum,
        colors=card["color_mask"] if colors is None else colors,
    )
    for index, word in enumerate(printed_planeswalker_types(card.get("subtypes", ""))):
        values[f"planeswalker_types_{index}"] = word
    for index, word in enumerate(printed_creature_types(card.get("subtypes", ""))):
        values[f"creature_types_{index}"] = word
    # Keep the immutable declaration even for immediate land-play actions.
    # Basic-land rows without a CardSpec retain the default zero address.
    if kind == abi.CARD_KIND["LAND"] and program is not None:
        values["program"] = program
    if kind == abi.CARD_KIND["CREATURE"]:
        values["program"] = (
            PROGRAM_STARTS["creature_spell"] if program is None else program
        )
        values["keywords"] = keywords
    if values["types"] & abi.CARD_TYPE["CREATURE"]:
        values.update(
            power=0 if characteristic_pt else int(card["power"]),
            toughness=1
            if characteristic_pt and not isinstance(characteristic_pt, DomainPowerSpec)
            else int(card["toughness"]),
        )
    if kind in (
        abi.CARD_KIND["ENCHANTMENT"],
        abi.CARD_KIND["ARTIFACT"],
        abi.CARD_KIND["PLANESWALKER"],
    ):
        if program is None:
            raise ValueError(
                "Enchantment descriptors require an explicit entry program"
            )
        values["program"] = program
        values["keywords"] = keywords
    if kind == abi.CARD_KIND["PLANESWALKER"]:
        values["loyalty"] = card["loyalty"]
    if kind in (abi.CARD_KIND["INSTANT"], abi.CARD_KIND["SORCERY"]):
        if program is None:
            raise ValueError("Spell descriptors require an explicit effect program")
        values["program"] = program
        values["target_filter"] = target_filter
    if kind != abi.CARD_KIND["LAND"]:
        values.update(cost.fields())
    return [values[key] for key in abi.CARD]


def activation_row(
    definition,
    ability,
    zone,
    *,
    mana=False,
    color=-1,
    implemented=False,
    program=0,
    target_filter=0,
    cost="",
    amount=1,
    color_choices=0,
    sacrifice=False,
    loyalty=False,
    loyalty_cost=0,
    variable_loyalty=False,
    loyalty_subtype=0,
    loyalty_minimum=0,
    source_move_to=-1,
    sorcery_only=False,
    chosen_entry_color=False,
    distinct_power_amount=False,
    tap_cost=False,
    mana_restriction=0,
    selected_sacrifice_types=0,
    selected_sacrifice_other=False,
    selected_tap_types=0,
    selected_tap_count=0,
    granting_ability=0,
    own_turn_only=False,
    selected_discard=False,
    selected_other_graveyard_creature_exile=False,
    requires_completed_look=False,
    requires_opponent_noncombat_damage=False,
    target_counter_reduction=None,
    secondary_target_filter=0,
    targets_distinct=False,
    exhaust_mask=0,
    graveyard_threshold_minimum=0,
):
    values = {key: 0 for key in abi.ACTIVATION}
    values.update(
        definition=definition,
        ability=ability,
        zone=zone,
        mana=int(mana),
        color=color,
        implemented=int(implemented),
        program=program,
        target_filter=target_filter,
        secondary_target_filter=secondary_target_filter,
        targets_distinct=int(targets_distinct),
        exhaust_mask=exhaust_mask,
        graveyard_threshold_minimum=graveyard_threshold_minimum,
        amount=amount if mana else 0,
        color_choices=color_choices,
        chosen_entry_color=int(chosen_entry_color),
        distinct_power_amount=int(distinct_power_amount),
        sacrifice=int(sacrifice),
        loyalty=int(loyalty),
        loyalty_cost=loyalty_cost,
        variable_loyalty=int(variable_loyalty),
        loyalty_subtype=loyalty_subtype,
        loyalty_minimum=loyalty_minimum,
        source_move_to=source_move_to,
        sorcery_only=int(sorcery_only),
        own_turn_only=int(own_turn_only),
        selected_discard=int(selected_discard),
        selected_other_graveyard_creature_exile=int(
            selected_other_graveyard_creature_exile
        ),
        requires_completed_look=int(requires_completed_look),
        requires_opponent_noncombat_damage=int(requires_opponent_noncombat_damage),
        target_counter_field=(
            target_counter_reduction.field if target_counter_reduction else 0
        ),
        target_counter_reduction=(
            target_counter_reduction.amount if target_counter_reduction else 0
        ),
        tap_cost=int(tap_cost or mana),
        mana_restriction=mana_restriction,
        selected_sacrifice_types=selected_sacrifice_types,
        selected_sacrifice_other=int(selected_sacrifice_other),
        selected_tap_types=selected_tap_types,
        selected_tap_count=selected_tap_count,
        granting_ability=granting_ability,
    )
    values.update(parse_mana_cost(cost).fields())
    return [values[key] for key in abi.ACTIVATION]


def ability_templates():
    """GPU-bindable descriptors, shared once per batch rather than per object."""
    templates = []
    for definition, triggers in CARDS.items():
        templates.extend(
            trigger.bind(0, 0, 0, definition=definition) for trigger in triggers
        )
    for definition, abilities in STATICS.items():
        obj = [0] * len(abi.FIELDS)
        obj[abi.F["definition"]] = definition
        templates.extend(ability.bind(0, obj) for ability in abilities)
    from mtgai.rules.card_abilities import vanishing_templates

    templates.extend(vanishing_templates())
    return templates


def validate_copiable_additions(spec, card):
    """Pin the full creating clause and its intrinsic quoted trigger together."""
    from mtgai.rules.programs import ProgramRef

    for trigger in spec.triggers:
        if trigger.source_binding != abi.SOURCE_BINDING["COPIABLE_ADDITION"]:
            continue
        printed = {rule["ability_id"]: rule["text"] for rule in card["rules"]}
        text = (
            "For each creature target player controls, create a token that's a copy "
            'of that creature, except it has haste and "At the beginning of the end '
            "step, if you don't control a planeswalker, sacrifice this creature.\""
        )
        instruction = (
            abi.OP["COPY_TARGET_PLAYER_CREATURES"],
            abi.KEYWORD["HASTE"],
            ProgramRef(trigger.program),
        )
        if (
            printed.get(trigger.granting_ability) != text
            or trigger.event != abi.EVENT["PHASE_BEGAN"]
            or trigger.turn_step != abi.STEP["END"]
            or trigger.relation != abi.RELATION["ANY"]
            or trigger.condition != abi.CONDITION["CONTROLLER_NO_PLANESWALKER"]
            or trigger.condition_min != 0
            or trigger.target_filter
            or trigger.predicate
            or spec.target_filter != abi.TARGET_FILTER["PLAYER"]
            or not any(
                instruction in program.instructions
                for program in spec.programs
                if program.name == spec.program
            )
            or not any(
                program.name == trigger.program
                and program.instructions
                == ((abi.OP["SACRIFICE_SOURCE"], 0, 0), (abi.OP["END"], 0, 0))
                for program in spec.programs
            )
        ):
            raise ValueError(f"Unrepresented copiable addition: {spec.definition}")


def validate_source_token_copy(spec, card):
    """A departure self-copy must encode every clause of the printed card."""
    programs = {p.name: p.instructions for p in spec.programs}
    for trigger in spec.triggers:
        program = programs.get(trigger.program, ())
        if not any(
            isinstance(row, tuple) and row[0] == abi.OP["COPY_SOURCE_TOKEN"]
            for row in program
        ):
            continue
        text = next(
            (r["text"] for r in card["rules"] if r["ability_id"] == trigger.ability),
            None,
        )
        if not (
            text
            == "When this creature dies, if it isn't a token, create a token that's a copy of it."
            and trigger.event == abi.EVENT["ZONE_CHANGED"]
            and trigger.from_zone == trigger.source_zone == abi.ZONE["battlefield"]
            and trigger.to_zone == abi.ZONE["graveyard"]
            and trigger.predicate == abi.PREDICATE["SOURCE_SUBJECT"]
            and trigger.subject_token == 0
            and trigger.condition == abi.CONDITION["SOURCE_NONTOKEN"]
            and trigger.condition_min == trigger.target_filter == 0
            and program == ((abi.OP["COPY_SOURCE_TOKEN"], 0, 0), (abi.OP["END"], 0, 0))
        ):
            raise ValueError("Departure source-copy differs from printed card")


def validate_temporary_and_delayed_copies(spec, card):
    """Bind each clause of the two new copy compositions to its exact printing."""
    from mtgai.rules.programs import ProgramRef

    programs = {p.name: p.instructions for p in spec.programs}
    printed = {r["ability_id"]: r["text"] for r in card["rules"]}
    for activation in spec.activations:
        program = programs.get(activation.program, ())
        if not any(
            isinstance(row, tuple) and row[0] == abi.OP["COPY_SOURCE_TARGET_UNTIL_END"]
            for row in program
        ):
            continue
        if not (
            printed.get(activation.ability)
            == '{5}: This land becomes a copy of target creature you control until end of turn. The "legend rule" doesn\'t apply to permanents you control this turn.'
            and spec.kind == abi.CARD_KIND["LAND"]
            and activation.cost == "{5}"
            and not activation.tap
            and activation.target_filter == abi.TARGET_FILTER["FRIENDLY_CREATURE"]
            and program
            == (
                (abi.OP["COPY_SOURCE_TARGET_UNTIL_END"], 0, 0),
                (abi.OP["GRANT_CONTROLLER_LEGEND_EXEMPT"], 0, 0),
                (abi.OP["END"], 0, 0),
            )
        ):
            raise ValueError("Temporary copy composition differs from printed card")
    for provider in spec.statics:
        grant = provider.attached_activation
        if grant is None:
            continue
        program = programs.get(grant.program, ())
        if not (
            spec.enchant_creature
            and grant.effect_text
            == "Create a token that's a copy of this creature, except it has haste. Exile that token at the beginning of the next end step."
            and len(program) == 2
            and program[0][0] == abi.OP["COPY_SOURCE_TOKEN_DELAYED"]
            and isinstance(program[0][1], ProgramRef)
            and program[0][2] == 128642
            and program[1] == (abi.OP["END"], 0, 0)
            and programs.get(program[0][1].name)
            == ((abi.OP["EXILE_DELAYED_TOKEN"], 0, 0), (abi.OP["END"], 0, 0))
        ):
            raise ValueError("Delayed copy composition differs from printed card")


def validate_land_threshold_destroy_token(spec, card):
    """Bind each clause of the admitted opposing-permanent token composition."""
    programs = {p.name: p.instructions for p in spec.programs}
    for trigger in spec.triggers:
        program = programs.get(trigger.program, ())
        if trigger.condition != abi.CONDITION["CONTROLLER_LANDS_AT_LEAST"] and not any(
            isinstance(row, tuple) and row[0] == abi.OP["CREATE_OPPONENT_TOKENS"]
            for row in program
        ):
            continue
        text = next(
            (r["text"] for r in card["rules"] if r["ability_id"] == trigger.ability),
            None,
        )
        expected = (
            f"When {card['name'].split(',')[0]} enters, if you control six or more lands, "
            "destroy target permanent an opponent controls. They create a Treasure token."
        )
        if not (
            text == expected
            and trigger.event == abi.EVENT["ZONE_CHANGED"]
            and trigger.to_zone == trigger.source_zone == abi.ZONE["battlefield"]
            and trigger.from_zone == trigger.creature == trigger.turn_step == -1
            and trigger.relation == abi.RELATION["ANY"]
            and trigger.predicate == abi.PREDICATE["SOURCE_SUBJECT"]
            and trigger.condition == abi.CONDITION["CONTROLLER_LANDS_AT_LEAST"]
            and trigger.condition_min == 6
            and trigger.target_filter == abi.TARGET_FILTER["OPPONENT_PERMANENT"]
            and trigger.per_turn_limit == 0
            and trigger.target_roles is None
            and program
            == (
                (abi.OP["DESTROY_TARGET"], abi.TARGET_INFORMATION["CURRENT"], 0),
                (abi.OP["CREATE_OPPONENT_TOKENS"], 106565, 1),
                (abi.OP["END"], 0, 0),
            )
        ):
            raise ValueError(
                "Land-threshold destruction/token differs from printed card"
            )


def validate_mill_reflexive_tapped_return(spec, card):
    """Admit the complete printed mill/reflexive composition, not a partial clause."""
    from mtgai.rules.ability_specs import TriggerSpec
    from mtgai.rules.programs import Label, ProgramRef

    if (
        not any(
            isinstance(row, tuple) and row[0] == abi.OP["RETURN_TARGET_TAPPED"]
            for program in spec.programs
            for row in program.instructions
        )
        and spec.definition != 106383
    ):
        return
    programs = {program.name: program.instructions for program in spec.programs}
    expected_trigger = TriggerSpec(
        208251,
        abi.EVENT["ZONE_CHANGED"],
        "primal_mill",
        to_zone=abi.ZONE["battlefield"],
        predicate=abi.PREDICATE["SOURCE_SUBJECT"],
    )
    printed = {rule["ability_id"]: rule["text"] for rule in card["rules"]}
    if not (
        spec.definition == 106383
        and spec.program == "permanent_spell"
        and spec.target_filter == 0
        and spec.triggers == (expected_trigger,)
        and printed.get(208251)
        == (
            "When this creature enters, mill four cards. When you do, return target "
            "land card from your graveyard to the battlefield tapped."
        )
        and programs.get("primal_mill")
        == (
            (abi.OP["MILL_CONTROLLER"], 4, 0),
            (abi.OP["BRANCH"], "completed", "done"),
            Label("completed"),
            (abi.OP["QUEUE_REFLEXIVE"], ProgramRef("primal_return"), 0),
            Label("done"),
            (abi.OP["END"], 0, 0),
        )
        and programs.get("primal_return")
        == (
            (
                abi.OP["REFLEXIVE_ENTRY"],
                208430,
                abi.TARGET_FILTER["OWN_GRAVEYARD_LAND_CARD"],
            ),
            (abi.OP["RETURN_TARGET_TAPPED"], 0, 0),
            (abi.OP["END"], 0, 0),
        )
    ):
        raise ValueError("Mill/reflexive tapped return differs from printed card")


def validate_conditional_exile_return(spec, card):
    """Each conditional movement clause remains bound to its printed card."""
    from mtgai.rules.programs import ProgramRef

    programs = {p.name: p.instructions for p in spec.programs}
    operation = abi.OP["RETURN_MOVED_CARD_TAPPED_NEXT_END"]
    for program in spec.programs:
        if not any(
            isinstance(row, tuple) and row[0] == operation
            for row in program.instructions
        ):
            continue
        instructions = program.instructions
        valid = (
            spec.kind == abi.CARD_KIND["INSTANT"]
            and spec.target_filter == abi.TARGET_FILTER["CREATURE_OR_PLANESWALKER"]
            and spec.program == program.name
            and card["mana_text"] == "{W}{B}{B}"
            and any(
                r["text"]
                == "Exile target creature or planeswalker. If that permanent's mana value was 3 or less, return it to the battlefield tapped under your control. Exile it at the beginning of the next end step."
                for r in card["rules"]
            )
            and len(instructions) == 3
            and instructions[0] == (abi.OP["EXILE_TARGET_CARD_RECEIPT"], 4, 0)
            and instructions[1][0] == operation
            and isinstance(instructions[1][1], ProgramRef)
            and instructions[1][2] == 208431
            and instructions[2] == (abi.OP["END"], 0, 0)
            and programs.get(instructions[1][1].name)
            == ((abi.OP["EXILE_DELAYED_TOKEN"], 0, 0), (abi.OP["END"], 0, 0))
        )
        if not valid:
            raise ValueError("Conditional exile/return differs from printed card")
