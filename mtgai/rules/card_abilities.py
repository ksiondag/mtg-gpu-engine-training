"""Link card definitions into effect programs and ability templates.

``PROGRAMS``/``PROGRAM_STARTS`` hold every effect procedure, assembled into
one instruction table. ``CARDS`` and ``STATICS`` map a card's Arena ID to its
triggered and static abilities, which ``subscriptions()`` binds to the
objects of a game as SUB rows.
"""

from mtgai.rules.ability_specs import (
    RecipientCounterSpec,
    StaticAbilitySpec,
    TriggerSpec,
    event_filter,
)
from mtgai.rules.card_specs import load_modules
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.programs import Label, ProgramRef, assemble
from mtgai.rules.schema import (
    CONDITION,
    EVENT,
    KEYWORD,
    LOOK,
    OP,
    PREDICATE,
    PREDICATE_QUALIFIER,
    RELATION,
    SOURCE_BINDING,
    STATIC_RULE,
    STEP,
    SUB,
    TARGET_FILTER,
    TARGET_FLAG,
    TARGET_INFORMATION,
    ZONE,
    F,
)
from mtgai.rules.trigger_mode_sets import link_programs


class Trigger(TriggerSpec):
    """Linked declaration preserving the existing bind API."""

    def bind(self, slot, incarnation, controller, *, definition=0, zone=None):
        values = dict(
            active=int(zone is None or zone == self.source_zone),
            source=slot,
            incarnation=incarnation,
            controller=controller,
            ability=self.ability,
            event=event_filter(self.event),
            from_zone=self.from_zone,
            to_zone=self.to_zone,
            creature=self.creature,
            turn_step=self.turn_step,
            relation=self.relation,
            program=PROGRAM_STARTS[self.program],
            modal_parent=next(
                (
                    mode.ability
                    for spec in CARD_MODULES
                    if spec.definition == definition
                    for mode in spec.trigger_modes
                    if mode.ability == self.ability
                ),
                0,
            ),
            definition=definition,
            source_zone=self.source_zone,
            condition=self.condition,
            condition_min=self.condition_min,
            target_filter=self.target_filter
            if self.target_roles is None
            else self.target_roles.primary,
            timestamp=0,
            entry_types=(
                self.entry_types.types
                if self.entry_types is not None
                else self.death_types.types
                if self.death_types is not None
                else self.cast_types.types
                if self.cast_types is not None
                else 0
            ),
            entry_plains=self.entry_types.plains + 1
            if self.entry_types is not None
            else 0,
            secondary_target_filter=0
            if self.target_roles is None
            else self.target_roles.secondary,
            predicate=(
                PREDICATE["ENTRY_BASIC_LAND_TYPES"]
                if self.entry_types is not None and self.entry_types.basic_land_types
                else PREDICATE["EVENT_SUBJECT_POWER_MIN"]
                if self.subject_power_min is not None
                else PREDICATE["EVENT_SUBJECT_PT_MAX"]
                if self.subject_pt_max is not None
                else PREDICATE["EVENT_SUBJECT_MANA_VALUE_MAX"]
                if self.subject_mana_value_max is not None
                else PREDICATE["LOYALTY_COST_REMOVED_AT_LEAST"]
                if self.loyalty_cost_removed is not None
                else self.predicate
            )
            | (
                0
                if self.subject_token < 0
                else PREDICATE_QUALIFIER["TOKEN" if self.subject_token else "NONTOKEN"]
            ),
            predicate_value=(
                self.entry_types.basic_land_types
                if self.entry_types is not None and self.entry_types.basic_land_types
                else self.subject_power_min.minimum
                if self.subject_power_min is not None
                else self.subject_pt_max.maximum
                if self.subject_pt_max is not None
                else self.subject_mana_value_max.maximum
                if self.subject_mana_value_max is not None
                else self.loyalty_cost_removed.minimum
                if self.loyalty_cost_removed is not None
                else 0
            ),
            static_rule=STATIC_RULE["NONE"],
            enabled=1,
            turn_limit=self.per_turn_limit,
            used_turn=-1 if self.per_turn_limit and slot else -2,
            used_incarnation=incarnation,
            history_turn=-1,
            static_value=0,
            source_binding=self.source_binding,
            granted_keywords=0,
            copy_layer_timestamp=0,
            target_set_types=0 if self.target_set is None else self.target_set.types,
        )
        return [values[key] for key in SUB]


class StaticAbility(StaticAbilitySpec):
    """Linked persistent declaration using the active-subscription registry."""

    def bind(self, slot, obj):
        values = {key: 0 for key in SUB}
        count = self.zone_count_power
        threshold = self.zone_threshold
        equipped = (
            self.equipped_stats or self.attached_stats or self.creature_token_stats
        )
        recipient_counter = self.recipient_counter
        controlled = self.controlled_subtype
        if recipient_counter is not None and (
            not isinstance(recipient_counter, RecipientCounterSpec)
            or self.rule != STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"]
        ):
            raise ValueError("Recipient counters require controller keyword statics")
        animation = self.attached_animation
        if animation is not None:
            static_value = animation.power
        elif self.token_creation_replacement is not None:
            static_value = self.token_creation_replacement.types
        elif self.rule == STATIC_RULE["ATTACHED_CREATURE_GRANTED_ACTIVATION"]:
            static_value = self.attached_activation.ability
        elif self.rule == STATIC_RULE["LINKED_EXILE_CAST"]:
            static_value = self.linked_exile_minimum
        elif self.rule == STATIC_RULE["CONTROLLER_MAX_HAND_SIZE"]:
            static_value = self.maximum_hand_size
        elif threshold is not None:
            static_value = threshold.power
        elif self.rule == STATIC_RULE["CONTROLLER_CREATURE_PT_MAX_CANT_BE_BLOCKED"]:
            static_value = self.unblockable_pt_maximum
        elif self.rule == STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"]:
            static_value = self.granted_loyalty.ability
        elif self.rule == STATIC_RULE["CONTROLLER_NONCOMBAT_OPPONENT_DAMAGE_BONUS"]:
            static_value = self.damage_bonus
        elif self.rule == STATIC_RULE["CONTROLLER_CREATURE_EXTRA_PLUS_COUNTER"]:
            static_value = self.counter_bonus
        elif self.rule == STATIC_RULE["CONTROLLED_PLANESWALKER_ATTACK_LIMIT"]:
            static_value = self.planeswalker_attack_limit
        elif self.rule in (
            STATIC_RULE["TYPES_ENTER_TAPPED"],
            STATIC_RULE["TYPES_ENTER_DONT_TRIGGER"],
        ):
            static_value = self.entry_types
        elif self.rule in (
            STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"],
            STATIC_RULE["CONTROLLER_TYPED_KEYWORDS"],
            STATIC_RULE["CONTROLLER_LAND_KEYWORDS"],
            STATIC_RULE["SELF_CONTROLLED_SUBTYPE_KEYWORDS"],
            STATIC_RULE["SELF_CONTROLLER_TURN_KEYWORDS"],
            STATIC_RULE["SELF_OPPONENT_NONCOMBAT_DAMAGE_KEYWORDS"],
            STATIC_RULE["SELF_NO_LIFETIME_COMBAT_DAMAGE_KEYWORDS"],
        ):
            static_value = self.keywords
        elif (
            self.rule == STATIC_RULE["SELF_CONTROLLER_ZONE_COUNT_POWER"]
            and count is not None
        ):
            static_value = count.power
        elif (
            self.rule
            in (
                STATIC_RULE["EQUIPPED_CREATURE_STATS"],
                STATIC_RULE["ATTACHED_CREATURE_STATS"],
                STATIC_RULE["CONTROLLER_CREATURE_TOKEN_STATS"],
            )
            and equipped is not None
        ):
            static_value = equipped.power
        else:
            static_value = self.generic_cost
        if threshold is not None:
            secondary = threshold.minimum
        elif count is not None:
            secondary = count.per
        elif equipped is not None:
            secondary = equipped.toughness
        elif recipient_counter is not None:
            secondary = recipient_counter.minimum
        elif controlled is not None:
            secondary = controlled.subtype
        else:
            secondary = 0
        values.update(
            active=int(obj[F["zone"]] == ZONE["battlefield"]),
            source=slot,
            incarnation=obj[F["incarnation"]],
            controller=obj[F["controller"]],
            ability=self.ability,
            definition=obj[F["definition"]],
            source_zone=ZONE["battlefield"],
            static_rule=self.rule,
            static_value=static_value,
            from_zone=(
                threshold.zone
                if threshold is not None
                else count.zone
                if count is not None
                else recipient_counter.field + 1
                if recipient_counter is not None
                else controlled.types
                if controlled is not None
                else self.recipient_types
                if self.rule == STATIC_RULE["CONTROLLER_TYPED_KEYWORDS"]
                else 0
            ),
            condition_min=secondary,
            granted_keywords=(
                threshold.keywords
                if threshold is not None
                else equipped.keywords
                if equipped is not None
                else 0
            ),
            to_zone=(
                animation.toughness
                if animation is not None
                else threshold.toughness
                if threshold is not None
                else count.types
                if count is not None
                else int(self.recipient_excludes_source)
            ),
            predicate_value=self.token_creation_replacement.definition
            if self.token_creation_replacement is not None
            else animation.creature_type
            if animation is not None
            else self.spell_types
            or self.colorless_creature_type
            or self.recipient_subtype,
            predicate=PREDICATE["SPELL_TYPES"]
            if self.spell_types
            else PREDICATE["SPELL_COLORLESS_CREATURE_TYPE"]
            if self.colorless_creature_type
            else 0,
            relation=self.relation,
            creature=self.creature,
            enabled=1,
        )
        values["target_set_types"] = 0
        return [values[key] for key in SUB]


# Gardenize's first trigger increments a charge counter on its source.
# Its second program evaluates the source counter count only during resolution.
PROGRAM_DEFINITIONS = {
    "gardenize_charge": [
        (OP["ADD_COUNTER"], F["charge_counters"], 1),
        (OP["END"], 0, 0),
    ],
    "gardenize_mana": [
        (OP["READ_COUNTER"], F["charge_counters"], 0),
        (OP["ADD_MANA"], SYMBOLS["G"], 0),
        (OP["END"], 0, 0),
    ],
    "return_source": [
        (OP["MOVE_SOURCE"], ZONE["graveyard"], ZONE["battlefield"]),
        (OP["END"], 0, 0),
    ],
    "boost_or_counter_after_look": [
        (OP["READ_LOOK_HISTORY"], 0, 0),
        (OP["BRANCH"], "counter", "boost"),
        Label("counter"),
        (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
        (OP["END"], 0, 0),
        Label("boost"),
        (OP["MODIFY_TARGET"], 1, 1),
        (OP["END"], 0, 0),
    ],
    "grant_subject_double_strike": [
        (OP["GRANT_SUBJECT_KEYWORDS"], KEYWORD["DOUBLE_STRIKE"], 0),
        (OP["END"], 0, 0),
    ],
    "creature_spell": [
        (OP["ENTER_PERMANENT"], 0, 0),
        (OP["END"], 0, 0),
    ],
    "prophesied_end": [
        (OP["CAPTURE_TARGET"], 0, 0),
        (OP["DESTROY_TARGET"], 0, 0),
        (OP["READ_SNAPSHOT_ATTACKING"], 0, 0),
        (OP["BRANCH"], "finish", "draw"),
        Label("draw"),
        (OP["DRAW_SNAPSHOT_CONTROLLER"], 0, 0),
        Label("finish"),
        (OP["END"], 0, 0),
    ],
}
PROGRAM_DEFINITIONS["surveil_one"] = [
    (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
    (OP["END"], 0, 0),
]
PROGRAM_DEFINITIONS["scry_one"] = [
    (OP["LOOK_ONE"], LOOK["SCRY"], 1),
    (OP["END"], 0, 0),
]
# Shared programs come first, in a fixed order that existing program indices
# depend on; new shared compositions follow, then each card's own programs.
PROGRAM_DEFINITIONS.update(
    {
        "empower_jace_one": [
            (OP["EMPOWER"], 106555, 1),
            (OP["END"], 0, 0),
        ],
        "owner_library_placement": [
            (OP["MOVE_TARGET_OWNER_LIBRARY"], 0, 0),
            (OP["END"], 0, 0),
        ],
        "basic_landcycling": [
            (OP["SEARCH_BASIC_LAND"], 0, 0),
            (OP["END"], 0, 0),
        ],
    }
)
PROGRAM_ALIASES = {
    "permanent_spell": "creature_spell",
    "draw_one_controller": "bloombrute_draw",
}
PROGRAM_DEFINITIONS["vanishing_remove_time"] = (
    (OP["REMOVE_SOURCE_TIME_COUNTER"], 0, 0),
    (OP["END"], 0, 0),
)
PROGRAM_DEFINITIONS["vanishing_sacrifice"] = (
    (OP["SACRIFICE_SOURCE"], 0, 0),
    (OP["END"], 0, 0),
)
CARD_MODULES = load_modules()
for spec in CARD_MODULES:
    for program in spec.programs:
        if program.name in PROGRAM_DEFINITIONS:
            raise ValueError(f"Duplicate built-in effect program: {program.name}")
        PROGRAM_DEFINITIONS[program.name] = program.instructions
PROGRAM_DEFINITIONS["mill_controller_three"] = [
    (OP["MILL_CONTROLLER"], 3, 0),
    (OP["END"], 0, 0),
]
PROGRAM_DEFINITIONS["equip_source"] = [
    (OP["ATTACH_SOURCE_TARGET"], 0, 0),
    (OP["END"], 0, 0),
]
PROGRAM_DEFINITIONS["pay_two_optional"] = [
    (OP["MAY_PAY_GENERIC"], 2, 0),
    (OP["END"], 0, 0),
]
PROGRAM_DEFINITIONS["reflexive_payment_control"] = [
    (OP["MAY_PAY_GENERIC"], 2, 0),
    (OP["BRANCH"], "paid", "done"),
    Label("paid"),
    (OP["QUEUE_REFLEXIVE"], ProgramRef("reflexive_destroy_control"), 0),
    Label("done"),
    (OP["END"], 0, 0),
]
PROGRAM_DEFINITIONS["reflexive_destroy_control"] = [
    (
        OP["REFLEXIVE_ENTRY"],
        208427,
        TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"] | TARGET_FLAG["OPTIONAL"],
    ),
    (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
    (OP["END"], 0, 0),
]
PROGRAM_DEFINITIONS["choose_combat_keyword_control"] = [
    (OP["CHOOSE_SOURCE_KEYWORD"], KEYWORD["TRAMPLE"] | KEYWORD["DEATHTOUCH"], 0),
    (OP["END"], 0, 0),
]
PROGRAM_DEFINITIONS["copy_source_counters_target"] = [
    (OP["COPY_SOURCE_COUNTERS_TARGET"], 0, 0),
    (OP["END"], 0, 0),
]
for spec in CARD_MODULES:
    for name in (
        spec.program,
        *(a.program for a in spec.activations),
        *(a.program for a in spec.loyalty_abilities),
        *(t.program for t in spec.triggers),
    ):
        if PROGRAM_ALIASES.get(name, name) not in PROGRAM_DEFINITIONS:
            raise ValueError(f"Unknown effect program reference: {name}")
link_programs(CARD_MODULES, PROGRAM_DEFINITIONS, PROGRAM_ALIASES)
PROGRAMS, PROGRAM_STARTS = assemble(PROGRAM_DEFINITIONS)
for alias, name in PROGRAM_ALIASES.items():
    PROGRAM_STARTS[alias] = PROGRAM_STARTS[name]
YURIKO = (
    Trigger(
        208326,
        EVENT["ATTACK_DECLARED"],
        "grant_subject_double_strike",
        relation=RELATION["CONTROLLER"],
        predicate=PREDICATE["ATTACKS_PLAYER_ALONE"],
    ),
)
CARDS = {106455: YURIKO}
for spec in CARD_MODULES:
    if not spec.triggers:
        continue
    if spec.definition in CARDS:
        raise ValueError(f"Duplicate trigger registration: {spec.definition}")
    CARDS[spec.definition] = tuple(
        Trigger(**vars(trigger)) for trigger in spec.triggers
    )
STATICS = {106455: (StaticAbility(208325, STATIC_RULE["COMBAT_ACTION_LOCK"]),)}
for spec in CARD_MODULES:
    if not spec.statics:
        continue
    if spec.definition in STATICS:
        raise ValueError(f"Duplicate static registration: {spec.definition}")
    STATICS[spec.definition] = tuple(StaticAbility(**vars(a)) for a in spec.statics)


def vanishing_templates():
    rows = []
    for spec in CARD_MODULES:
        declarations = [(v, False) for v in spec.vanishing]
        if spec.entry_copy and spec.entry_copy.unless_vanishing:
            declarations.append((spec.entry_copy.unless_vanishing, True))
        for vanishing, addition in declarations:
            for event, program, condition, step, predicate in (
                (
                    EVENT["PHASE_BEGAN"],
                    "vanishing_remove_time",
                    CONDITION["SOURCE_TIME_COUNTER"],
                    STEP["UPKEEP"],
                    0,
                ),
                (
                    EVENT["LAST_TIME_REMOVED"],
                    "vanishing_sacrifice",
                    0,
                    -1,
                    PREDICATE["SOURCE_SUBJECT"],
                ),
            ):
                row = Trigger(
                    vanishing.ability,
                    event,
                    program,
                    relation=RELATION["CONTROLLER"] if step >= 0 else RELATION["ANY"],
                    turn_step=step,
                    condition=condition,
                    predicate=predicate,
                ).bind(0, 0, 0, definition=spec.definition)
                row[SUB["source_binding"]] = (
                    SOURCE_BINDING["COPIABLE_ADDITION"]
                    if addition
                    else SOURCE_BINDING["PRINTED"]
                )
                row[SUB["predicate_value"]] = vanishing.counters if step < 0 else 0
                rows.append(row)
    return rows


def initial_subscription_prefix(objects, *, defer_inactive_battlefield=False):
    """Reserve the first rooted subscription group in its canonical order."""
    result = []
    # Outside storage retains physical card identities, but those cards are not
    # in-game objects yet. Their genuine admission binds printed abilities on
    # the device; reserve existing in-game listeners without consuming pool rows.
    outside_zones = (ZONE["sideboard"], ZONE["outside"])
    for slot, obj in enumerate(objects):
        if obj[F["zone"]] in outside_zones:
            continue
        if defer_inactive_battlefield and obj[F["zone"]] != ZONE["battlefield"]:
            continue
        for descriptor in vanishing_templates():
            if (
                descriptor[SUB["source_binding"]] == SOURCE_BINDING["PRINTED"]
                and descriptor[SUB["definition"]] == obj[F["definition"]]
            ):
                row = descriptor.copy()
                row[SUB["source"]] = slot
                row[SUB["incarnation"]] = obj[F["incarnation"]]
                row[SUB["controller"]] = obj[F["controller"]]
                row[SUB["active"]] = int(obj[F["zone"]] == ZONE["battlefield"])
                result.append(row)
    return result


def subscriptions(objects, *, defer_inactive_battlefield=False):
    """Bind rooted listeners, optionally leaving fresh permanents to native entry.

    Other-zone triggers remain reserved: entering a graveyard need not pass
    through the permanent-entry service. Historical recording roots keep their
    original prebinding and canonical row order by default.
    """
    result = initial_subscription_prefix(
        objects, defer_inactive_battlefield=defer_inactive_battlefield
    )
    outside_zones = (ZONE["sideboard"], ZONE["outside"])
    for slot, obj in enumerate(objects):
        if obj[F["zone"]] in outside_zones:
            continue
        for trigger in CARDS.get(obj[F["definition"]], ()):
            if trigger.source_binding == SOURCE_BINDING["COPIABLE_ADDITION"]:
                continue
            if (
                defer_inactive_battlefield
                and obj[F["zone"]] != ZONE["battlefield"]
                and trigger.source_zone == ZONE["battlefield"]
            ):
                continue
            # Reserve known objects' listeners once. CUDA activates/rebinds them
            # on zone changes; inactive rows do not participate in matching.
            controller = obj[
                F["controller"]
                if trigger.source_zone == ZONE["battlefield"]
                else F["owner"]
            ]
            result.append(
                trigger.bind(
                    slot,
                    obj[F["incarnation"]],
                    controller,
                    definition=obj[F["definition"]],
                    zone=obj[F["zone"]],
                )
            )
        if not defer_inactive_battlefield or obj[F["zone"]] == ZONE["battlefield"]:
            result.extend(
                ability.bind(slot, obj)
                for ability in STATICS.get(obj[F["definition"]], ())
            )
    return result
