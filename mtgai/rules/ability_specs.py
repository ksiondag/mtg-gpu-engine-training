"""Typed declarations of abilities, used by the card definitions.

Each spec checks its own fields when created, so an unsupported combination
fails when the card is defined rather than during a game. Specs that
correspond to a printed phrase can reproduce it (``printed_cost``,
``printed_text``...), which lets a card definition be checked against the
card's rules text.
"""

from dataclasses import dataclass

from mtgai.rules import target_filters
from mtgai.rules.schema import (
    CARD_TYPE,
    CONDITION,
    CREATURE_TYPE_ID,
    EVENT,
    EVENT_MASK_LIMIT,
    PREDICATE,
    RELATION,
    SELECTED_DISCARD,
    SOURCE_BINDING,
    SUBTYPE,
    TARGET_FILTER,
    TARGET_FLAG,
    TARGET_SET_TYPES,
    ZONE,
    F,
)
from mtgai.rules.subtypes import creature_type_names


@dataclass(frozen=True)
class TargetCounterCostReductionSpec:
    """Generic reduction per current target counter, fixed at announcement."""

    field: int
    amount: int = 1

    def __post_init__(self):
        if (
            type(self.field) is not int
            or self.field != F["counters"]
            or type(self.amount) is not int
            or not 0 < self.amount < 2**31
        ):
            raise ValueError("Unsupported target-counter activation reduction")

    def printed_restriction(self):
        return (
            f"This ability costs {{{self.amount}}} less to activate for each "
            "+1/+1 counter on the creature it targets."
        )


@dataclass(frozen=True)
class GraveyardThresholdActivationSpec:
    """A current physical-card graveyard threshold checked before any costs."""

    minimum: int = 7

    def __post_init__(self):
        if type(self.minimum) is not int or self.minimum != 7:
            raise ValueError("Unsupported printed graveyard activation threshold")

    def printed_restriction(self):
        return "Activate only if there are seven or more cards in your graveyard."


@dataclass(frozen=True)
class CompletedLookActivationSpec:
    """The activating player must have completed scry or surveil this turn."""

    def printed_restriction(self):
        return "Activate only if you've scried or surveilled this turn."


@dataclass(frozen=True)
class OpponentNoncombatDamageActivationSpec:
    """Any opponent must have been dealt positive noncombat damage this turn."""

    def printed_restriction(self):
        return "Activate only if an opponent has been dealt noncombat damage this turn."


@dataclass(frozen=True)
class SelectedTapCostSpec:
    """Distinct controlled untapped permanents; no tap-symbol readiness rule."""

    types: int
    count: int

    def __post_init__(self):
        if (
            type(self.types) is not int
            or self.types != CARD_TYPE["ARTIFACT"]
            or type(self.count) is not int
            or self.count != 2
        ):
            raise ValueError("Unsupported selected tap cost")

    def printed_cost(self):
        return "Tap two untapped artifacts you control"


@dataclass(frozen=True)
class SelfExileCostSpec:
    """An explicit printed self-reference, distinct from sacrificing the source."""

    name: str

    def printed_cost(self):
        return "Exile " + self.name


@dataclass(frozen=True)
class SelectedDiscardCostSpec:
    """Choose one actual card from the activating controller's hand as a cost."""

    legendary: bool = False

    def __post_init__(self):
        if type(self.legendary) is not bool:
            raise ValueError("Selected discard legendary qualifier must be boolean")

    def printed_cost(self):
        return "Discard a legendary card" if self.legendary else "Discard a card"

    def descriptor(self):
        return SELECTED_DISCARD["LEGENDARY_CARD" if self.legendary else "CARD"]


@dataclass(frozen=True)
class GraveyardTypesPTSpec:
    """All-zone layer-7a P/T from distinct card types among graveyard cards."""

    ability: int

    def __post_init__(self):
        if type(self.ability) is not int or not 0 < self.ability < 2**31:
            raise ValueError("Invalid characteristic-defining ability")

    def printed_text(self, name):
        return (
            f"{name}'s power is equal to the number of card types among cards "
            "in all graveyards and its toughness is equal to that number plus 1."
        )


@dataclass(frozen=True)
class DomainPowerSpec:
    """All-zone power-only CDA from controlled lands' five basic subtypes."""

    ability: int

    def __post_init__(self):
        if type(self.ability) is not int or not 0 < self.ability < 2**31:
            raise ValueError("Invalid domain characteristic ability")

    def printed_text(self, name):
        return (
            "Domain — "
            + name.split(",")[0]
            + "'s power is equal to the number of basic land types among lands you control."
        )


@dataclass(frozen=True)
class ZoneCountPowerSpec:
    """Layer-7c power per N cards in a zone owned by this source's controller."""

    zone: int
    per: int
    power: int
    types: int = 0


@dataclass(frozen=True)
class ZoneThresholdSpec:
    """Current controller's zone card threshold grants additive P/T and keywords."""

    zone: int
    minimum: int
    power: int
    toughness: int
    keywords: int = 0


@dataclass(frozen=True)
class EquippedStatsSpec:
    """A fixed layer-7c modifier for the source's current equipped creature."""

    power: int
    toughness: int
    keywords: int = 0


@dataclass(frozen=True)
class AttachedStatsSpec:
    """A fixed P/T and keyword grant to the source's attached creature."""

    power: int
    toughness: int
    keywords: int = 0


@dataclass(frozen=True)
class AttachedAnimationSpec:
    """Add creature/type identity in layer 4 and set base P/T in layer 7b."""

    creature_type: int
    power: int
    toughness: int

    def __post_init__(self):
        if (
            type(self.creature_type) is not int
            or not CREATURE_TYPE_ID["FIRST"]
            <= self.creature_type
            < CREATURE_TYPE_ID["FIRST"] + CREATURE_TYPE_ID["COUNT"]
            or any(
                type(n) is not int or not -(2**31) < n < 2**31
                for n in (self.power, self.toughness)
            )
        ):
            raise ValueError("Invalid attached animation")

    def printed_text(self):
        name = creature_type_names()[self.creature_type - CREATURE_TYPE_ID["FIRST"]]
        return (
            f"Enchanted permanent is a {name} creature with base power and "
            f"toughness {self.power}/{self.toughness} in addition to its other types."
        )


@dataclass(frozen=True)
class EntryCountersSpec:
    """Fixed or announced-X as-enters counters, never an ETB trigger."""

    ability: int
    field: int
    amount: int
    chosen_x: bool = False


@dataclass(frozen=True)
class RecipientCounterSpec:
    """A live recipient counter threshold, not an event or source condition."""

    field: int
    minimum: int = 1

    def __post_init__(self):
        if (
            type(self.field) is not int
            or self.field != F["counters"]
            or type(self.minimum) is not int
            or not 0 < self.minimum < 2**31
        ):
            raise ValueError("Unsupported recipient counter criterion")


@dataclass(frozen=True)
class GrantedLoyaltySpec:
    """A child loyalty template granted by a controlled-planeswalker clause."""

    ability: int
    cost: int
    program: str
    effect_text: str
    target_roles: "TargetRolesSpec | None" = None
    target_filter: int = 0

    def __post_init__(self):
        if (
            type(self.ability) is not int
            or not 0 < self.ability < 2**31
            or type(self.cost) is not int
            or not -(2**31) < self.cost < 2**31
            or not self.program.isidentifier()
            or not self.effect_text
        ):
            raise ValueError("Invalid granted-loyalty template")
        if (
            not target_filters.is_valid(self.target_filter)
            or self.target_filter & TARGET_FLAG["OPTIONAL"]
        ):
            raise ValueError("Granted loyalty requires a required single-target filter")
        if self.target_roles is not None and (
            not isinstance(self.target_roles, TargetRolesSpec)
            or self.target_roles.distinct
            or self.target_filter
        ):
            raise ValueError("Granted loyalty requires independent typed target roles")


@dataclass(frozen=True)
class ControlledSubtypeSpec:
    """Current controlled permanent type/subtype criterion, independent of card ID."""

    types: int
    subtype: int

    def __post_init__(self):
        if (
            type(self.types) is not int
            or self.types != CARD_TYPE["PLANESWALKER"]
            or type(self.subtype) is not int
            or self.subtype not in SUBTYPE.values()
        ):
            raise ValueError("Unsupported controlled type/subtype criterion")


@dataclass(frozen=True)
class CreatureTokenStatsSpec:
    """Additive P/T and keywords for current controlled creature tokens."""

    power: int
    toughness: int
    keywords: int = 0


@dataclass(frozen=True)
class TokenCreationReplacementSpec:
    """Creation characteristic replacement, before any token exists."""

    types: int
    definition: int


@dataclass(frozen=True)
class AttachedActivationSpec:
    """An external tap ability granted to the current attached creature."""

    ability: int
    program: str
    effect_text: str

    def __post_init__(self):
        if (
            type(self.ability) is not int
            or not 0 < self.ability < 2**31
            or not self.program.isidentifier()
            or not self.effect_text
        ):
            raise ValueError("Invalid attached activation template")


@dataclass(frozen=True)
class StaticAbilitySpec:
    """A persistent rule declaration, distinct from event-triggered programs."""

    ability: int
    rule: int
    keywords: int = 0
    generic_cost: int = 0
    colorless_creature_type: int = 0
    spell_types: int = 0
    relation: int = RELATION["ANY"]
    creature: int = -1
    zone_count_power: ZoneCountPowerSpec | None = None
    zone_threshold: ZoneThresholdSpec | None = None
    equipped_stats: EquippedStatsSpec | None = None
    attached_stats: AttachedStatsSpec | None = None
    attached_animation: AttachedAnimationSpec | None = None
    recipient_counter: RecipientCounterSpec | None = None
    recipient_subtype: int = 0
    recipient_types: int = 0
    recipient_excludes_source: bool = False
    damage_bonus: int = 0
    entry_types: int = 0
    planeswalker_attack_limit: int = 0
    counter_bonus: int = 0
    granted_loyalty: GrantedLoyaltySpec | None = None
    attached_activation: AttachedActivationSpec | None = None
    controlled_subtype: ControlledSubtypeSpec | None = None
    unblockable_pt_maximum: int | None = None
    maximum_hand_size: int | None = None
    linked_exile_minimum: int | None = None
    creature_token_stats: CreatureTokenStatsSpec | None = None
    token_creation_replacement: TokenCreationReplacementSpec | None = None


@dataclass(frozen=True)
class EventSubjectPowerMinSpec:
    """Entry-only power threshold checked in the completed entry world."""

    minimum: int

    def __post_init__(self):
        if type(self.minimum) is not int or not 0 <= self.minimum < 2**31:
            raise ValueError("Entry power minimum must fit nonnegative int32")


@dataclass(frozen=True)
class EventSubjectManaValueMaxSpec:
    """Occurrence-only comparison against the event subject's exact lifetime."""

    maximum: int

    def __post_init__(self):
        if type(self.maximum) is not int or not 0 <= self.maximum < 2**31:
            raise ValueError(
                "Event-subject mana-value maximum must fit nonnegative int32"
            )


@dataclass(frozen=True)
class TargetRolesSpec:
    """Two ordered target roles, each with independent cardinality."""

    primary: int
    secondary: int
    distinct: bool = False

    def __post_init__(self):
        if type(self.distinct) is not bool:
            raise ValueError("Distinct target declaration must be boolean")
        for value in (self.primary, self.secondary):
            if type(value) is not int or value <= 0:
                raise ValueError("Target roles require nonempty filters")
            if not target_filters.is_valid(value):
                raise ValueError("Unsupported target profile qualifiers")
            profile = value & ~(TARGET_FLAG["OPTIONAL"] | TARGET_FLAG["COLOR_MASK"])
            if profile not in (
                TARGET_FILTER["OTHER_CONTROLLED_CREATURE"],
                TARGET_FILTER["OTHER_NONLAND_PERMANENT"],
                TARGET_FILTER["FRIENDLY_CREATURE"],
                TARGET_FILTER["FRIENDLY_PLANESWALKER"],
                TARGET_FILTER["OPPONENT_CREATURE"],
                TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"],
                TARGET_FILTER["CREATURE"],
                TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
                TARGET_FILTER["PLAYER"],
                TARGET_FILTER["LAND"],
            ):
                raise ValueError("Unsupported object-target role")


@dataclass(frozen=True)
class EventEntryTypesSpec:
    """One union of current permanent types at a battlefield-entry occurrence."""

    types: int
    plains: int = -1
    basic_land_types: int = 0

    def __post_init__(self):
        if type(self.plains) is not int or self.plains not in (-1, 0, 1):
            raise ValueError("Entry Plains property must be unknown or boolean")
        if (
            type(self.basic_land_types) is not int
            or not 0 <= self.basic_land_types <= 31
            or (self.basic_land_types and self.types != CARD_TYPE["LAND"])
        ):
            raise ValueError(
                "Entry land-subtype filter requires an exclusive land entry"
            )
        permanent = (
            CARD_TYPE["ARTIFACT"]
            | CARD_TYPE["CREATURE"]
            | CARD_TYPE["ENCHANTMENT"]
            | CARD_TYPE["LAND"]
            | CARD_TYPE["PLANESWALKER"]
            | CARD_TYPE["BATTLE"]
        )
        if type(self.types) is not int or self.types <= 0 or self.types & ~permanent:
            raise ValueError("Entry type criterion requires a permanent-type union")


@dataclass(frozen=True)
class EventCastTypesSpec:
    """One union of current spell types at a completed cast occurrence."""

    types: int

    def __post_init__(self):
        if (
            type(self.types) is not int
            or self.types <= 0
            or self.types & ~sum(CARD_TYPE.values())
        ):
            raise ValueError("Cast type criterion requires a card-type union")


@dataclass(frozen=True)
class EventDeathTypesSpec:
    """Union of a dying permanent's current types before battlefield departure."""

    types: int

    def __post_init__(self):
        EventEntryTypesSpec(self.types)


@dataclass(frozen=True)
class LoyaltyCostRemovedSpec:
    """Counters actually removed during the loyalty activation's cost commit."""

    minimum: int

    def __post_init__(self):
        if type(self.minimum) is not int or not 0 < self.minimum < 2**31:
            raise ValueError("Invalid paid loyalty threshold")


@dataclass(frozen=True)
class EventSubjectPowerOrToughnessMaxSpec:
    """Occurrence-only three-valued OR over current power and toughness."""

    maximum: int

    def __post_init__(self):
        if type(self.maximum) is not int or not -(2**31) < self.maximum < 2**31:
            raise ValueError("Invalid event-subject P/T maximum")


@dataclass(frozen=True)
class CardTypeTargetSetSpec:
    """Optional distinct own-graveyard cards, matched to separate nonland types."""

    types: int

    def __post_init__(self):
        if (
            type(self.types) is not int
            or self.types <= 0
            or self.types & ~sum(TARGET_SET_TYPES)
        ):
            raise ValueError("Invalid bounded nonland card-type target set")


@dataclass(frozen=True)
class TriggerSpec:
    """A listener; repeated printed abilities explicitly name their 1-based occurrence."""

    ability: int
    event: int | tuple[int, ...]
    program: str
    from_zone: int = -1
    to_zone: int = -1
    creature: int = -1
    turn_step: int = -1
    relation: int = RELATION["ANY"]
    source_zone: int = ZONE["battlefield"]
    condition: int = CONDITION["NONE"]
    condition_min: int = 0
    target_filter: int = TARGET_FILTER["NONE"]
    predicate: int = PREDICATE["NONE"]
    per_turn_limit: int = 0
    source_binding: int = SOURCE_BINDING["PRINTED"]
    granting_ability: int = 0
    subject_mana_value_max: EventSubjectManaValueMaxSpec | None = None
    subject_token: int = -1
    target_roles: TargetRolesSpec | None = None
    entry_types: EventEntryTypesSpec | None = None
    death_types: EventDeathTypesSpec | None = None
    cast_types: EventCastTypesSpec | None = None
    loyalty_cost_removed: LoyaltyCostRemovedSpec | None = None
    subject_pt_max: EventSubjectPowerOrToughnessMaxSpec | None = None
    printed_occurrence: int = 0
    subject_power_min: EventSubjectPowerMinSpec | None = None
    target_set: CardTypeTargetSetSpec | None = None

    def __post_init__(self):
        if self.target_set is not None and (
            not isinstance(self.target_set, CardTypeTargetSetSpec)
            or self.target_filter
            or self.target_roles is not None
        ):
            raise ValueError("A target set requires an exclusive typed declaration")

        if self.subject_power_min is not None and (
            not isinstance(self.subject_power_min, EventSubjectPowerMinSpec)
            or self.event != EVENT["ZONE_CHANGED"]
            or self.to_zone != ZONE["battlefield"]
            or self.predicate != PREDICATE["NONE"]
            or self.subject_mana_value_max is not None
            or self.subject_pt_max is not None
            or self.loyalty_cost_removed is not None
        ):
            raise ValueError("Power minimum requires an exclusive entry predicate")
        if self.subject_pt_max is not None and (
            not isinstance(self.subject_pt_max, EventSubjectPowerOrToughnessMaxSpec)
            or self.event != EVENT["BLOCK_DECLARED"]
            or self.predicate != PREDICATE["NONE"]
            or self.subject_mana_value_max is not None
            or self.loyalty_cost_removed is not None
        ):
            raise ValueError("P/T occurrence filter requires an exclusive blocks event")
        if self.predicate == PREDICATE["EVENT_SUBJECT_PT_MAX"]:
            raise ValueError("Declare the typed P/T occurrence filter")
        if (
            self.predicate == PREDICATE["PREPARE_SPELL_CAST"]
            and self.event != EVENT["SPELL_CAST"]
        ):
            raise ValueError("Prepare spell selector requires an actual cast event")

        if self.loyalty_cost_removed is not None and (
            not isinstance(self.loyalty_cost_removed, LoyaltyCostRemovedSpec)
            or self.event != EVENT["LOYALTY_ACTIVATED"]
            or self.predicate != PREDICATE["NONE"]
            or self.subject_mana_value_max is not None
        ):
            raise ValueError("Paid loyalty filter requires a loyalty activation")
        if self.predicate == PREDICATE["LOYALTY_COST_REMOVED_AT_LEAST"]:
            raise ValueError("Declare the typed paid loyalty filter")
        if self.target_roles is not None and (
            not isinstance(self.target_roles, TargetRolesSpec)
            or self.target_filter
            or self.target_roles.distinct
        ):
            raise ValueError("Trigger roles require independent target declarations")
        if self.entry_types is not None and (
            not isinstance(self.entry_types, EventEntryTypesSpec)
            or self.event != EVENT["ZONE_CHANGED"]
            or self.to_zone != ZONE["battlefield"]
            or self.creature != -1
        ):
            raise ValueError(
                "Typed entry criteria require an exclusive battlefield entry"
            )
        if (
            self.entry_types is not None
            and self.entry_types.basic_land_types
            and (
                self.predicate != PREDICATE["NONE"]
                or self.subject_mana_value_max is not None
                or self.subject_pt_max is not None
                or self.loyalty_cost_removed is not None
            )
        ):
            raise ValueError(
                "Entry land-subtype filter requires an exclusive predicate"
            )
        if self.predicate == PREDICATE["ENTRY_BASIC_LAND_TYPES"]:
            raise ValueError("Declare the typed entry land-subtype filter")

        if self.death_types is not None and (
            not isinstance(self.death_types, EventDeathTypesSpec)
            or self.entry_types is not None
            or self.event != EVENT["ZONE_CHANGED"]
            or self.from_zone != ZONE["battlefield"]
            or self.to_zone != ZONE["graveyard"]
            or self.creature != -1
        ):
            raise ValueError(
                "Typed death criteria require a battlefield-to-graveyard event"
            )

        if self.cast_types is not None and (
            not isinstance(self.cast_types, EventCastTypesSpec)
            or self.event != EVENT["SPELL_CAST"]
            or self.entry_types is not None
            or self.death_types is not None
            or self.creature != -1
        ):
            raise ValueError("Typed cast criteria require an exclusive cast event")

        if type(self.subject_token) is not int or self.subject_token not in (-1, 0, 1):
            raise ValueError(
                "Subject token qualifier must be unknown, nontoken or token"
            )
        if self.subject_token >= 0 and self.event != EVENT["ZONE_CHANGED"]:
            raise ValueError(
                "Subject token occurrence qualifier requires zone movement"
            )
        if self.predicate == PREDICATE["REPLICATE_CAST"] and (
            self.event != EVENT["SPELL_CAST"] or self.source_zone != ZONE["stack"]
        ):
            raise ValueError("Replicate trigger requires its own cast on the stack")
        if type(self.predicate) is not int or self.predicate not in PREDICATE.values():
            raise ValueError("Use typed subject qualifiers, not raw predicate bits")
        if (
            self.predicate == PREDICATE["SOURCE_ENTERS_OR_DIES"]
            and self.event != EVENT["ZONE_CHANGED"]
        ):
            raise ValueError("Enters-or-dies selector requires zone movement")
        if self.predicate == PREDICATE["EVENT_SUBJECT_MANA_VALUE_MAX"]:
            raise ValueError(
                "Declare event-subject mana value through its typed filter"
            )
        if self.subject_mana_value_max is not None and (
            not isinstance(self.subject_mana_value_max, EventSubjectManaValueMaxSpec)
            or self.predicate != PREDICATE["NONE"]
        ):
            raise ValueError(
                "Mana-value subject filter requires its typed exclusive predicate"
            )


def event_filter(event):
    """Encode one subscription's alternatives, keeping one ability-use quota.

    A single kind is stored as itself. Several kinds are stored as the
    negated sum of ``1 << kind``, so each must be below EVENT_MASK_LIMIT.
    """
    if type(event) is int and event in EVENT.values():
        return event
    if (
        not isinstance(event, tuple)
        or len(event) < 2
        or len(set(event)) != len(event)
        or any(
            type(kind) is not int
            or kind not in EVENT.values()
            or not 0 <= kind < EVENT_MASK_LIMIT
            for kind in event
        )
    ):
        raise ValueError("Invalid alternative trigger events")
    return -sum(1 << kind for kind in event)


def any_event(*events):
    """Readable declaration of alternative kinds matched by the same ability."""
    event_filter(events)
    return events


@dataclass(frozen=True)
class SelfSacrificeCostSpec:
    """Printed self-reference wording; it imposes no current-type restriction."""

    reference: str

    def __post_init__(self):
        if self.reference not in (
            "permanent",
            "creature",
            "land",
            "artifact",
            "enchantment",
        ):
            raise ValueError("Unsupported printed self-sacrifice reference")

    def printed_cost(self):
        return "Sacrifice this " + self.reference


@dataclass(frozen=True)
class SelectedOtherGraveyardCreatureExileCostSpec:
    """One other physical creature card, chosen and exiled during payment."""

    def printed_cost(self):
        return "Exile another creature card from your graveyard"


@dataclass(frozen=True)
class SelectedSacrificeCostSpec:
    """One controlled permanent chosen as a cost; any matching current type suffices."""

    types: int
    plains: int = -1
    other: bool = False

    def __post_init__(self):
        if type(self.other) is not bool:
            raise ValueError("Other sacrifice qualifier must be boolean")
        if type(self.plains) is not int or self.plains not in (-1, 0, 1):
            raise ValueError("Entry Plains property must be unknown or boolean")
        permanent = sum(
            CARD_TYPE[name]
            for name in (
                "ARTIFACT",
                "CREATURE",
                "ENCHANTMENT",
                "LAND",
                "PLANESWALKER",
                "BATTLE",
            )
        )
        if type(self.types) is not int or self.types <= 0 or self.types & ~permanent:
            raise ValueError("Sacrifice costs require a nonempty permanent type mask")

    def printed_cost(self):
        names = [
            name.lower()
            for name in (
                "ARTIFACT",
                "CREATURE",
                "ENCHANTMENT",
                "LAND",
                "PLANESWALKER",
                "BATTLE",
            )
            if self.types & CARD_TYPE[name]
        ]
        article = "an" if names[0][0] in "aeiou" else "a"
        phrase = (
            names[0]
            if len(names) == 1
            else (
                " or ".join(names)
                if len(names) == 2
                else ", ".join(names[:-1]) + ", or " + names[-1]
            )
        )
        article = "another" if self.other else article
        return f"Sacrifice {article} {phrase}"
