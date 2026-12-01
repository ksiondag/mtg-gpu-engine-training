"""The declarations a card definition is written in.

Each module in ``card_definitions`` exports one ``CardSpec`` as ``SPEC``.
``load_modules()`` imports them all and checks that their declarations are
well formed; ``card_catalog`` then checks them against the rules text.
"""

from collections import Counter
from dataclasses import dataclass, replace
from importlib import import_module
from pkgutil import iter_modules

from mtgai.rules import card_definitions
from mtgai.rules.ability_specs import (
    CompletedLookActivationSpec,
    DomainPowerSpec,
    EntryCountersSpec,
    GraveyardThresholdActivationSpec,
    GraveyardTypesPTSpec,
    OpponentNoncombatDamageActivationSpec,
    SelectedDiscardCostSpec,
    SelectedOtherGraveyardCreatureExileCostSpec,
    SelectedSacrificeCostSpec,
    SelectedTapCostSpec,
    SelfExileCostSpec,
    SelfSacrificeCostSpec,
    StaticAbilitySpec,
    TargetCounterCostReductionSpec,
    TargetRolesSpec,
    TriggerSpec,
    event_filter,
)
from mtgai.rules.programs import ProgramEntry
from mtgai.rules.schema import (
    EVENT,
    PREDICATE,
    SOURCE_BINDING,
    SPELL_COST_CONDITION,
    ZONE,
)


@dataclass(frozen=True)
class EffectProgram:
    name: str
    instructions: tuple[ProgramEntry, ...]


@dataclass(frozen=True)
class ActivationSpec:
    """Stack activation with a mana cost and optional declared source-movement cost."""

    ability: int
    source_zone: int
    cost: str
    program: str
    target_filter: int = 0
    source_move_to: int = -1
    tap: bool = False
    selected_sacrifice: SelectedSacrificeCostSpec | None = None
    selected_tap: SelectedTapCostSpec | None = None
    selected_other_graveyard_creature_exile: (
        SelectedOtherGraveyardCreatureExileCostSpec | None
    ) = None
    sorcery_only: bool = False
    self_sacrifice: SelfSacrificeCostSpec | None = None
    self_exile: SelfExileCostSpec | None = None
    own_turn_only: bool = False
    selected_discard: SelectedDiscardCostSpec | None = None
    completed_look: CompletedLookActivationSpec | None = None
    opponent_noncombat_damage: OpponentNoncombatDamageActivationSpec | None = None
    exhaust: bool = False
    graveyard_threshold: GraveyardThresholdActivationSpec | None = None


@dataclass(frozen=True)
class BasicLandcyclingSpec:
    """Printed typecycling cost; the common rule supplies its hand/discard/search."""

    ability: int
    cost: str


@dataclass(frozen=True)
class EquipAbilitySpec:
    """Ordinary equip with an optional typed target-dependent generic reduction."""

    ability: int
    cost: str
    target_counter_reduction: TargetCounterCostReductionSpec | None = None


@dataclass(frozen=True)
class LoyaltyAbilitySpec:
    """A signed loyalty counter cost with CR 606 timing and per-permanent use."""

    ability: int
    cost: int
    program: str
    loyalty_subtype: int = 0
    loyalty_minimum: int = 0
    target_filter: int = 0
    variable_cost: bool = False
    target_roles: TargetRolesSpec | None = None

    def __post_init__(self):
        if self.target_roles is not None and (
            not isinstance(self.target_roles, TargetRolesSpec) or self.target_filter
        ):
            raise ValueError(
                "Loyalty target roles require a typed exclusive declaration"
            )


@dataclass(frozen=True)
class TapManaAbilitySpec:
    """Targetless tap-mana profile, optionally choosing a color/sacrificing self."""

    ability: int
    color: int = -1
    source_zone: int = ZONE["battlefield"]
    amount: int = 1
    color_choices: int = 0
    sacrifice: bool = False
    restriction: int = 0
    chosen_entry_color: bool = False
    distinct_power_amount: bool = False
    granting_ability: int = 0


@dataclass(frozen=True)
class EntryPolicySpec:
    """One printed as-enters rule; ordinary entry remains the default."""

    ability: int
    rule: int
    behold_subtype: int = 0


@dataclass(frozen=True)
class VanishingSpec:
    """One intrinsic vanishing instance; zero is the unnumbered version."""

    ability: int
    counters: int = 0

    def __post_init__(self):
        if type(self.ability) is not int or not 0 < self.ability < 2**31:
            raise ValueError("Invalid vanishing ability")
        if type(self.counters) is not int or not 0 <= self.counters < 2**31:
            raise ValueError("Invalid vanishing numeral")


@dataclass(frozen=True)
class EntryCopySpec:
    """Optional any-battlefield-creature copy and a conditional intrinsic exception."""

    ability: int
    unless_vanishing: VanishingSpec | None = None


@dataclass(frozen=True)
class EntryColorChoiceSpec:
    """A printed as-enters color choice, remembered for this object lifetime."""

    ability: int


@dataclass(frozen=True)
class PreparationSpec:
    """The printed inset face and represented as-enters prepared ability."""

    face: int
    enters_ability: int = 0


@dataclass(frozen=True)
class SpellModeSpec:
    """One selected spell mode, with its own effect and target declaration."""

    ability: int
    program: str
    target_filter: int = 0
    target_roles: TargetRolesSpec | None = None

    def __post_init__(self):
        if self.target_roles is not None and (
            not isinstance(self.target_roles, TargetRolesSpec) or self.target_filter
        ):
            raise ValueError("Spell target roles require a typed exclusive declaration")


@dataclass(frozen=True)
class SpellModesSpec:
    """Choose distinct children of one printed spell ability, in printed order."""

    ability: int
    modes: tuple[SpellModeSpec, ...]
    minimum: int = 1
    maximum: int = 1

    def __post_init__(self):
        if (
            type(self.minimum) is not int
            or type(self.maximum) is not int
            or not 1 <= self.minimum <= self.maximum <= len(self.modes) <= 30
        ):
            raise ValueError("Invalid spell mode-set cardinality")


@dataclass(frozen=True)
class TriggerModesSpec:
    """Choose a distinct printed mode set during one trigger's placement."""

    ability: int
    modes: tuple[SpellModeSpec, ...]
    minimum: int = 1
    maximum: int = 1

    def __post_init__(self):
        if (
            type(self.minimum) is not int
            or type(self.maximum) is not int
            or not 1 <= self.minimum <= self.maximum <= len(self.modes) <= 30
        ):
            raise ValueError("Invalid trigger mode-set cardinality")


@dataclass(frozen=True)
class NoncreatureCastReductionSpec:
    """Intrinsic generic reduction if this controller cast a noncreature this turn."""

    ability: int
    amount: int


@dataclass(frozen=True)
class ConditionalGenericReductionSpec:
    """Intrinsic generic reduction selected by a named CR601.2f condition."""

    ability: int
    amount: int
    condition: int

    def __post_init__(self):
        if (
            type(self.ability) is not int
            or not 0 < self.ability < 2**31
            or type(self.amount) is not int
            or not 0 < self.amount < 2**31
            or type(self.condition) is not int
            or self.condition
            not in (
                SPELL_COST_CONDITION["NONCREATURE_CAST_THIS_TURN"],
                SPELL_COST_CONDITION["CONTROLLED_LEGENDARY_CREATURE"],
                SPELL_COST_CONDITION["GREATEST_CONTROLLED_CREATURE_TOUGHNESS"],
                SPELL_COST_CONDITION["GREATEST_CONTROLLED_CREATURE_POWER"],
            )
        ):
            raise ValueError("Invalid conditional intrinsic generic reduction")

    def printed_text(self):
        if self.condition in (
            SPELL_COST_CONDITION["GREATEST_CONTROLLED_CREATURE_TOUGHNESS"],
            SPELL_COST_CONDITION["GREATEST_CONTROLLED_CREATURE_POWER"],
        ):
            if self.amount != 1:
                raise ValueError(
                    "Greatest characteristic reduction requires unit scaling"
                )
            characteristic = (
                "power"
                if self.condition
                == SPELL_COST_CONDITION["GREATEST_CONTROLLED_CREATURE_POWER"]
                else "toughness"
            )
            return (
                "This spell costs {X} less to cast, where X is the greatest "
                + characteristic
                + " among creatures you control."
            )
        condition = {
            SPELL_COST_CONDITION[
                "NONCREATURE_CAST_THIS_TURN"
            ]: "you've cast a noncreature spell this turn",
            SPELL_COST_CONDITION[
                "CONTROLLED_LEGENDARY_CREATURE"
            ]: "you control a legendary creature",
        }[self.condition]
        return f"This spell costs {{{self.amount}}} less to cast if {condition}."


@dataclass(frozen=True)
class GraveyardCastPermissionSpec:
    """Casting requires a current minimum of physical cards in its caster's graveyard."""

    ability: int
    minimum: int


@dataclass(frozen=True)
class TokenColorBasis:
    """A named token's colors explicitly stated by its printed creation rule."""

    creator_definition: int
    ability: int
    colors: int
    named: bool = True
    legendary: bool = False
    enters: bool = True
    keywords: int = 0
    granted_loyalty_cost: int | None = None
    intrinsic_ability: int = 0


@dataclass(frozen=True)
class FlashbackSpec:
    """Printed alternative cost and its printed ability identity."""

    ability: int
    cost: str
    selected_discard: SelectedDiscardCostSpec | None = None


@dataclass(frozen=True)
class SacrificeOrPaySpec:
    """Additional selected permanent sacrifice, or generic mana, before cost locking."""

    ability: int
    types: int
    generic: int


@dataclass(frozen=True)
class BeholdOrPaySpec:
    """Additional cost: select/reveal the named subtype, or add generic mana."""

    ability: int
    subtype: int
    generic: int


@dataclass(frozen=True)
class ReplicateSpec:
    """Repeated generic additional cost and its ordinary cast-trigger program."""

    ability: int
    generic: int


@dataclass(frozen=True)
class CardSpec:
    definition: int
    kind: int
    program: str
    target_filter: int = 0
    programs: tuple[EffectProgram, ...] = ()
    keywords: int = 0
    flash: bool = False
    flashback: FlashbackSpec | None = None
    replicate: ReplicateSpec | None = None
    behold_or_pay: BeholdOrPaySpec | None = None
    sacrifice_or_pay: SacrificeOrPaySpec | None = None
    activations: tuple[ActivationSpec, ...] = ()
    basic_landcycling: tuple[BasicLandcyclingSpec, ...] = ()
    triggers: tuple[TriggerSpec, ...] = ()
    mana_abilities: tuple[TapManaAbilitySpec, ...] = ()
    statics: tuple[StaticAbilitySpec, ...] = ()
    loyalty_abilities: tuple[LoyaltyAbilitySpec, ...] = ()
    equip_abilities: tuple[EquipAbilitySpec, ...] = ()
    entry_counters: tuple[EntryCountersSpec, ...] = ()
    preparation: PreparationSpec | None = None
    prepared_only: bool = False
    entry_policy: EntryPolicySpec | None = None
    spell_modes: SpellModesSpec | None = None
    trigger_modes: tuple[TriggerModesSpec, ...] = ()
    noncreature_cast_reduction: NoncreatureCastReductionSpec | None = None
    conditional_generic_reduction: ConditionalGenericReductionSpec | None = None
    token_color_basis: TokenColorBasis | None = None
    entry_color_choice: EntryColorChoiceSpec | None = None
    entry_copy: EntryCopySpec | None = None
    vanishing: tuple[VanishingSpec, ...] = ()
    enchant_creature: int = 0
    enchant_artifact_or_nonaura: int = 0
    inherent_uncounterable: int = 0
    target_roles: TargetRolesSpec | None = None
    characteristic_pt: GraveyardTypesPTSpec | DomainPowerSpec | None = None
    graveyard_cast_permission: GraveyardCastPermissionSpec | None = None

    def __post_init__(self):
        if self.entry_copy is not None and (
            not isinstance(self.entry_copy, EntryCopySpec)
            or type(self.entry_copy.ability) is not int
            or self.entry_copy.ability <= 0
            or (
                self.entry_copy.unless_vanishing is not None
                and not isinstance(self.entry_copy.unless_vanishing, VanishingSpec)
            )
        ):
            raise ValueError("Invalid entry-copy declaration")
        if any(not isinstance(v, VanishingSpec) for v in self.vanishing):
            raise ValueError("Invalid vanishing declaration")
        if self.characteristic_pt is not None and not isinstance(
            self.characteristic_pt, (GraveyardTypesPTSpec, DomainPowerSpec)
        ):
            raise ValueError("Invalid characteristic-defining P/T declaration")
        if self.target_roles is not None and (
            not isinstance(self.target_roles, TargetRolesSpec)
            or self.target_filter
            or self.spell_modes is not None
            or self.enchant_creature
            or self.enchant_artifact_or_nonaura
        ):
            raise ValueError(
                "Ordinary spell roles require an exclusive typed declaration"
            )


def validate_trigger_occurrences(spec):
    """Admit explicit repeated printed listeners without weakening other ID guards.

    Declaration order supplies the stable template/subscription occurrence order;
    each matching row receives its own ordinary runtime frame instance.
    """
    groups = {}
    for trigger in spec.triggers:
        if not isinstance(trigger, TriggerSpec):
            raise TypeError(f"Invalid trigger declaration: {spec.definition}")
        if (
            type(trigger.printed_occurrence) is not int
            or trigger.printed_occurrence < 0
        ):
            raise ValueError(f"Invalid printed trigger occurrence: {spec.definition}")
        groups.setdefault(trigger.ability, []).append(trigger)
    for triggers in groups.values():
        if len(triggers) == 1:
            if triggers[0].printed_occurrence:
                raise ValueError(
                    f"Singleton trigger cannot name an occurrence: {spec.definition}"
                )
            continue
        if (
            [trigger.printed_occurrence for trigger in triggers]
            != list(range(1, len(triggers) + 1))
            or any(
                trigger.source_binding != SOURCE_BINDING["PRINTED"]
                for trigger in triggers
            )
            or any(
                replace(trigger, printed_occurrence=0)
                != replace(triggers[0], printed_occurrence=0)
                for trigger in triggers
            )
        ):
            raise ValueError(
                f"Repeated trigger requires ordered identical printed occurrences: {spec.definition}"
            )
    return groups


def validate_printed_trigger_occurrences(spec, card):
    """Check multiplicity before the ordinary printing coverage uses sets/dicts."""
    groups = validate_trigger_occurrences(spec)
    printed = Counter(rule["ability_id"] for rule in card["rules"])
    for ability, triggers in groups.items():
        if triggers[0].source_binding == SOURCE_BINDING["PRINTED"] and printed[
            ability
        ] != len(triggers):
            raise ValueError(
                f"Printed trigger occurrence count mismatch: {spec.definition}"
            )


def load_modules():
    """Load deterministic card data; program references may reuse shared entries."""
    specs = []
    definitions = set()
    programs = set()
    for module in sorted(iter_modules(card_definitions.__path__), key=lambda m: m.name):
        spec = import_module(f"{card_definitions.__name__}.{module.name}").SPEC
        if not isinstance(spec, CardSpec):
            raise TypeError(f"{module.name}.SPEC must be a CardSpec")
        if spec.definition in definitions:
            raise ValueError(f"Duplicate card definition: {module.name}")
        if not spec.program.isidentifier():
            raise ValueError(f"Invalid effect program reference: {spec.program}")
        for program in spec.programs:
            if (
                not isinstance(program, EffectProgram)
                or not program.name.isidentifier()
            ):
                raise ValueError(f"Invalid effect program: {module.name}")
            if program.name in programs:
                raise ValueError(f"Duplicate effect program: {program.name}")
            programs.add(program.name)
        abilities = (
            *((spec.characteristic_pt,) if spec.characteristic_pt else ()),
            *(
                (spec.graveyard_cast_permission,)
                if spec.graveyard_cast_permission
                else ()
            ),
            *spec.activations,
            *spec.basic_landcycling,
            *spec.loyalty_abilities,
            *spec.mana_abilities,
            *spec.statics,
            *spec.equip_abilities,
            *spec.entry_counters,
        )
        if spec.preparation is not None and not isinstance(
            spec.preparation, PreparationSpec
        ):
            raise TypeError(f"Invalid preparation declaration: {module.name}")
        if spec.entry_policy is not None and not isinstance(
            spec.entry_policy, EntryPolicySpec
        ):
            raise TypeError(f"Invalid entry policy declaration: {module.name}")
        trigger_groups = validate_trigger_occurrences(spec)
        ability_ids = [ability.ability for ability in abilities] + list(trigger_groups)
        if spec.entry_policy is not None:
            ability_ids.append(spec.entry_policy.ability)
        if spec.preparation is not None and spec.preparation.enters_ability:
            ability_ids.append(spec.preparation.enters_ability)
        if len(set(ability_ids)) != len(ability_ids):
            raise ValueError(f"Duplicate declared ability: {module.name}")
        if any(not isinstance(a, EntryCountersSpec) for a in spec.entry_counters):
            raise TypeError(f"Invalid entry-counter declaration: {module.name}")
        if any(not isinstance(a, BasicLandcyclingSpec) for a in spec.basic_landcycling):
            raise TypeError(f"Invalid basic-landcycling declaration: {module.name}")
        if any(not isinstance(a, EquipAbilitySpec) for a in spec.equip_abilities):
            raise TypeError(f"Invalid equip declaration: {module.name}")
        if any(not isinstance(trigger, TriggerSpec) for trigger in spec.triggers):
            raise TypeError(f"Invalid trigger declaration: {module.name}")
        if any(
            not isinstance(ability, TapManaAbilitySpec)
            for ability in spec.mana_abilities
        ):
            raise TypeError(f"Invalid tap-mana declaration: {module.name}")
        if any(not isinstance(ability, StaticAbilitySpec) for ability in spec.statics):
            raise TypeError(f"Invalid static declaration: {module.name}")
        for trigger in spec.triggers:
            if trigger.source_binding == SOURCE_BINDING["PRINTED"]:
                if trigger.granting_ability:
                    raise ValueError(
                        f"Printed listener cannot name a grant: {module.name}"
                    )
            elif trigger.source_binding == SOURCE_BINDING["EQUIPPED_CREATURE"]:
                if (
                    trigger.source_zone != ZONE["battlefield"]
                    or trigger.event != EVENT["ATTACK_DECLARED"]
                    or trigger.predicate != PREDICATE["SOURCE_SUBJECT"]
                    or trigger.per_turn_limit
                    or trigger.granting_ability not in {a.ability for a in spec.statics}
                ):
                    raise ValueError(
                        f"Unsupported granted listener profile: {module.name}"
                    )
            elif trigger.source_binding == SOURCE_BINDING["COPIABLE_ADDITION"]:
                if (
                    not trigger.granting_ability
                    or trigger.source_zone != ZONE["battlefield"]
                    or trigger.per_turn_limit
                    or trigger.printed_occurrence
                ):
                    raise ValueError(
                        f"Invalid copiable trigger addition: {module.name}"
                    )
            else:
                raise ValueError(f"Unknown listener source binding: {module.name}")
        for trigger in spec.triggers:
            event_filter(trigger.event)
        if any(trigger.per_turn_limit not in (0, 1) for trigger in spec.triggers):
            raise ValueError(f"Unsupported per-turn trigger limit: {module.name}")
        if any(
            not isinstance(a, LoyaltyAbilitySpec)
            or type(a.cost) is not int
            or type(a.variable_cost) is not bool
            or (a.variable_cost and a.cost != 0)
            for a in spec.loyalty_abilities
        ):
            raise TypeError(f"Invalid loyalty declaration: {module.name}")
        if type(spec.flash) is not bool:
            raise TypeError(f"Flash declaration must be boolean: {module.name}")
        if type(spec.prepared_only) is not bool:
            raise TypeError(f"Invalid prepared-only declaration: {module.name}")
        if spec.token_color_basis is not None and not isinstance(
            spec.token_color_basis, TokenColorBasis
        ):
            raise TypeError(f"Invalid named-token color basis: {module.name}")
        definitions.add(spec.definition)
        specs.append(spec)
    return tuple(specs)
