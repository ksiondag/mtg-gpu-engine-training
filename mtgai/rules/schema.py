"""Game-state layout and codes shared by the Python host and the CUDA engine.

Every table here is emitted as ``#define`` lines (``cuda_definitions``), so
CUDA code reads state only through these names. Two kinds of tables:

* **Layouts** give each field's word offset in a row of state (an object, a
  stack frame, the per-game header...). They are built with
  :mod:`mtgai.rules.layout`, which keeps runs that CUDA indexes by offset
  (per-player pairs, mana colors, bit-set words, fixed-size rows) together.
* **Codes** are the values stored in a field. They are numbered in the order
  listed. Zero means "none" (or "end"/"idle") wherever a zeroed row must be
  inert. Values the learned model observes keep fixed numbers and are marked.

Some layouts are scanned by range in CUDA (for example "every announcement
word from ``plan_start`` on"); their field order is significant and noted.
"""

from mtgai.rules.layout import (  # noqa: F401 (fields is part of this module's API)
    MANA_COLORS,
    PLAYERS,
    codes,
    fields,
    flags,
    mana,
    per_player,
    prefixed,
    rows,
    words,
)
from mtgai.rules.policy_capacity import cuda_definitions as policy_capacity_definitions

# ---------------------------------------------------------------------------
# Capacities: rows of per-game state and their limits.

PLAYER_COUNT = PLAYERS
MANA_TYPE_COUNT = len(MANA_COLORS)
MANA_WORDS = PLAYER_COUNT * MANA_TYPE_COUNT
SUBSCRIPTIONS = 64
EVENTS = 32
QUEUE = 64
COMMANDS = 128
TRACES = 256
EFFECTS = 32
DECLARATIONS = 32
TARGET_ROLES = 5
SOURCE_FACTS = 128
SPELL_COPY_SNAPSHOTS = 32
ZONE_DURATIONS = 32
PLAY_PERMISSIONS = 32
RESTRICTED_MANA_LOTS = 4
DRAW_OBSERVATIONS = 8
ACTION_OBSERVATIONS = 8
LOOK_OBSERVATIONS = 8
PUBLIC_MOVE_OBSERVATIONS = 8
SEARCH_OBSERVATIONS = 128
LIBRARY_SHUFFLE_CAPACITY = 128
LIBRARY_BANK_CAPACITY_MAX = 32
TARGET_SET_SIZE = 8
CARD_COPY_SIZE = 8

COMMAND_WORDS = 5
DECLARATION_WORDS = 5
MOVE_WORDS = 3  # Slot, expected incarnation, destination zone.
PROGRAM_WORDS = 3  # Opcode and two operands.
TRACE_WORDS = 7  # Kind, source, incarnation, ability instance, value, total, group.
SOURCE_REQUIREMENT_WORDS = 2  # A 64-bit source-property mask per program entry.

# Creature and planeswalker types are bit sets spread over 31-bit words.
CREATURE_TYPE_ID = dict(FIRST=1024, COUNT=324, WORDS=11, BITS=31)
PLANESWALKER_TYPE_ID = dict(WORDS=3, BITS=31, COUNT=79)
CREATURE_TYPE_WORDS = CREATURE_TYPE_ID["WORDS"]
PLANESWALKER_TYPE_WORDS = PLANESWALKER_TYPE_ID["WORDS"]

# ---------------------------------------------------------------------------
# Objects. A slot is a physical card position; its incarnation increases each
# time the card changes zones, so a stale reference can be detected.

# Model input: zone numbers are observed by the policy.
ZONES = (
    "void",
    "library",
    "hand",
    "battlefield",
    "graveyard",
    "exile",
    "stack",
    "pending",
    "command",
    "sideboard",
    "outside",
)
ZONE = {name: index for index, name in enumerate(ZONES)}

# Model input: counter order is observed by the policy.
COUNTERS = (
    "counters",
    "minus_counters",
    "charge_counters",
    "loyalty",
    "time_counters",
    "stun_counters",
    "finality_counters",
)
FIELDS = (
    "definition",
    "printed_definition",
    "creature",
    "printed_creature",
    "owner",
    "controller",
    "zone",
    "token",
    "spell_copy",
    "incarnation",
    "tapped",
    "damage",
    "attached",
    "attached_incarnation",
    "exiled_link",
    "exiled_incarnation",
    *COUNTERS,
)
F = fields(FIELDS)

COPY_KIND = codes("NONE", "SPELL", "CARD")
# A negative F.exiled_link marks a stack object that is exiled when it leaves.
STACK_LIFETIME = dict(EXIT_EXILE=-1)

# Current characteristics, recomputed from printed values and effects.
# Fields before "ability_loss_timestamp" can be recorded as source facts
# (see SOURCE_PROPERTY), so they stay at the front.
STAT = fields(
    "known",
    "incarnation",
    "underlying_power",
    "underlying_toughness",
    "power",
    "toughness",
    "indestructible",
    "state_based_death",
    "underlying_keywords",
    "keywords",
    "keywords_known",
    "deathtouch_damage",
    "types",
    "mana_value",
    "current_colors",
    "legendary",
    "cant_be_blocked",
    "subtypes",
    "ability_loss_timestamp",
    "lifetime_combat_damage",
    "mountain",
    "plains",
    "island",
    "creature_types_known",
    words("creature_types", CREATURE_TYPE_WORDS),
    "basic_land_types",
    # An attached type-changing effect keeps the values it replaced.
    "aura",
    "type_layer_incarnation",
    "type_layer_types",
    "type_layer_creature",
    "type_layer_known",
    "type_layer_creature_types_known",
    words("type_layer_creature_types", CREATURE_TYPE_WORDS),
    "planeswalker_types_known",
    words("planeswalker_types", PLANESWALKER_TYPE_WORDS),
)
PT_KNOWLEDGE = codes("UNKNOWN", "BOTH", "POWER_ONLY", "TOUGHNESS_ONLY")

# Per-object history that survives within one incarnation or one turn.
TURN_OBJECT = fields(
    "untap_allowed",
    "library_rank",
    # Inclusive library-position bounds, stored plus one; zero is unbounded.
    "library_lower_plus_one",
    "library_upper_plus_one",
    "entry_incarnation",
    "entry_turn",
    "entry_history_turn",
    "entry_plan_lifetime",
    "entry_plan_host",
    "entry_plan_host_lifetime",
    "entry_copy_lifetime",
    "entry_copy_donor",
    "entry_copy_donor_lifetime",
    "chosen_color_lifetime",
    "chosen_color",
    "legend_keep_lifetime",
    "attack_incarnation",
    "last_attack_turn",
    "attack_history_turn",
    "loyalty_used_turn",
    "loyalty_history_turn",
    "exhaust_lifetime",
    "exhaust_used",
    "preparation_lifetime",
    "preparation_partner",
    "preparation_partner_lifetime",
    "attachment_timestamp",
    "cast_lifetime",
    "cast_player",
    "card_public_lifetime",
    # Positive incarnation: eligible; negative: ineligible; zero: unknown.
    "outside_eligibility_lifetime",
)

# Combat membership per object. Words from "attacking" on are cleared when
# attackers are declared and when combat ends.
COMBAT = fields(
    "known",
    "incarnation",
    "controlled_since_start",
    "attacking",
    "defender_kind",
    "defender",
    "defender_incarnation",
    "blocked",
    "first_step_member",
    "blocking",
    "blocking_incarnation",
)
DEFENDER = codes("PLAYER", "PLANESWALKER", "BATTLE", start=1)

# Continuous effects (EFFECTS rows per game).
EFFECT = fields(
    "active",
    "target",
    "incarnation",
    "power",
    "toughness",
    "turn",
    "keywords",
    "kind",
    "timestamp",
)
EFFECT_KIND = codes(
    # Characteristic-changing effects. CUDA treats kinds up to ABILITY_LOSS,
    # plus ADDITIVE_UNTIL_NEXT_TURN, as power/toughness/ability layers.
    "ADDITIVE",
    "BASE_POWER_TOUGHNESS",
    "CANT_BE_BLOCKED",
    "ABILITY_LOSS",
    "ADDITIVE_UNTIL_NEXT_TURN",
    "COPY_UNTIL_END",
    # Permissions and replacements granted for a duration.
    "NEXT_SPELL_UNCOUNTERABLE",
    "PROTECTED_STACK_SPELL",
    "GRAVEYARD_MANA_COST_FLASHBACK",
    "EXILE_CAST_PERMISSION",
    "MOUNTAIN_TAP_RED_MANA",
    "LINKED_LAND_MANA",
    "DIES_EXILE_THIS_TURN",
    "PLAYER_LEGEND_EXEMPT",
    # Inert receipts that link a resolved effect to its later parts.
    "CREATED_TOKEN_COHORT",
    "MOVED_CARD",
    "LINKED_EXILE_CARD",
    "PENDING_ATTACK_RECIPIENT",
    "OUTSIDE_REVEALED_PAIR",
)

# ---------------------------------------------------------------------------
# Card characteristics, as encoded for printed cards and tokens.

CARD_KIND = codes(
    "LAND",
    "CREATURE",
    "INSTANT",
    "ENCHANTMENT",
    "ARTIFACT",
    "PLANESWALKER",
    "SORCERY",
    start=1,
)
CARD_TYPE = flags(
    "CREATURE",
    "LAND",
    "ARTIFACT",
    "ENCHANTMENT",
    "PLANESWALKER",
    "INSTANT",
    "SORCERY",
    "BATTLE",
    "KINDRED",
)
# Subtypes the engine checks by name; zero means none of these.
SUBTYPE = flags("JACE", "EQUIPMENT", "THOPTER", "ANGEL", "AURA")
BASIC_LAND_TYPE = flags("PLAINS", "ISLAND", "SWAMP", "MOUNTAIN", "FOREST")
CARD_COLOR = flags("WHITE", "BLUE", "BLACK", "RED", "GREEN")
KEYWORD = flags(
    "FIRST_STRIKE",
    "DOUBLE_STRIKE",
    "VIGILANCE",
    "HASTE",
    "DEFENDER",
    "DEATHTOUCH",
    "FLYING",
    "TRAMPLE",
    "LIFELINK",
    "HEXPROOF",
    "SHROUD",
    "REACH",
    "MENACE",
    "INDESTRUCTIBLE",
    "CONVOKE",
)
# Model input: player counter order is observed by the policy.
PLAYER_COUNTER = codes("POISON", "ENERGY", "EXPERIENCE", "RADIATION", "TICKET")

CARD = fields(
    # "definition" must stay first: card rows are looked up by column zero.
    "definition",
    "name_key",
    "kind",
    "types",
    "subtypes",
    "legendary",
    "token",
    "equipment",
    "colors",
    "basic_land_types",
    "mountain",
    "plains",
    "island",
    words("creature_types", CREATURE_TYPE_WORDS),
    words("planeswalker_types", PLANESWALKER_TYPE_WORDS),
    # Mana cost.
    "mana_cost_present",
    "generic",
    mana(),
    "hybrid_mask",
    "hybrid_count",
    "two_brid",
    "x_symbols",
    "mana_value",
    # Creature and planeswalker values.
    "power",
    "toughness",
    "characteristic_pt",
    "keywords",
    "loyalty",
    # Casting.
    "flash",
    "cast_profile",
    "program",
    "target_filter",
    "enchant_filter",
    "inherent_uncounterable",
    "graveyard_cast_minimum",
    "prepared_face",
    # Cost changes and alternative costs.
    "noncreature_cast_reduction",
    "generic_reduction_condition",
    "conditional_generic_reduction",
    "sacrifice_or_pay_types",
    "sacrifice_or_pay_generic",
    "sacrifice_or_pay_ability",
    "replicate_generic",
    "replicate_ability",
    "behold_subtype",
    "behold_generic",
    # Flashback cost.
    "flashback",
    "flashback_generic",
    mana("flashback_"),
    "flashback_hybrid_mask",
    "flashback_hybrid_count",
    "flashback_two_brid",
    "flashback_selected_discard",
    # Entering the battlefield.
    "entry_policy",
    "entry_color_choice",
    "enters_plus_counters",
    "enters_prepared",
    "entry_copy",
    "copy_vanishing_ability",
    "copy_vanishing_counters",
)
CAST_PROFILE = codes("ORDINARY", "PREPARED_ONLY")
ENTRY_POLICY = codes(
    "ORDINARY",
    "TAPPED_UNLESS_CONTROLLER_PLANESWALKER",
    "TAPPED",
    "TAPPED_UNLESS_CONTROLLER_TWO_OTHER_LANDS",
    "TAPPED_UNLESS_BEHOLD",
)
SPELL_COST_CONDITION = codes(
    "NONE",
    "NONCREATURE_CAST_THIS_TURN",
    "CONTROLLED_LEGENDARY_CREATURE",
    "GREATEST_CONTROLLED_CREATURE_TOUGHNESS",
    "GREATEST_CONTROLLED_CREATURE_POWER",
)
SPELL_COST_CHOICE = codes("UNSELECTED", "SACRIFICE", "PAY_GENERIC")
SPELL_BASE_COST = codes("MANA", "FREE")
SELECTED_DISCARD = codes("NONE", "CARD", "LEGENDARY_CARD")
FLASHBACK_OPTION = codes("DEFAULT", "INTRINSIC", "MANA_COST_GRANT")

# Activated abilities, one row per printed or granted ability.
ACTIVATION = fields(
    # "definition" must stay first, as for CARD.
    "definition",
    "ability",
    "zone",
    "implemented",
    "granting_ability",
    "program",
    # Mana abilities.
    "mana",
    "color",
    "amount",
    "color_choices",
    "chosen_entry_color",
    "mana_restriction",
    "distinct_power_amount",
    # Costs.
    "generic",
    mana(),
    "hybrid_mask",
    "hybrid_count",
    "two_brid",
    "tap_cost",
    "sacrifice",
    "source_move_to",
    "selected_sacrifice_types",
    "selected_sacrifice_other",
    "selected_tap_types",
    "selected_tap_count",
    "selected_discard",
    "selected_other_graveyard_creature_exile",
    "exhaust_mask",
    # Loyalty abilities.
    "loyalty",
    "loyalty_cost",
    "variable_loyalty",
    "loyalty_subtype",
    "loyalty_minimum",
    # Timing and conditions.
    "sorcery_only",
    "own_turn_only",
    "requires_completed_look",
    "requires_opponent_noncombat_damage",
    "graveyard_threshold_minimum",
    # Targets.
    "target_filter",
    "secondary_target_filter",
    "targets_distinct",
    "target_counter_field",
    "target_counter_reduction",
)
ACTION = codes("CAST", "ACTIVATE_NONMANA", "ACTIVATE_MANA")

# Modal spells: one row per mode. Ability zero is the ordinary spell.
SPELL_DECLARATION = dict(ORDINARY_ABILITY=0)
SPELL_MODE = fields(
    "definition",
    "ability",
    "program",
    "target_filter",
    "secondary_target_filter",
    "targets_distinct",
    "trigger_parent",
    "selection",
    "selected_modes",
    # Third to fifth target roles; CUDA indexes them as a run.
    prefixed(("third_", "fourth_", "fifth_"), ("target_filter",)),
    words("target_child", TARGET_ROLES),
)

# Library-search criteria for a card (see LIBRARY_SEARCH for special profiles).
SEARCH_DEFINITION = fields(
    "definition",
    "name_key",
    "basic_land",
    "types",
    "colors",
    "legendary",
    words("creature_types", CREATURE_TYPE_WORDS),
)

# ---------------------------------------------------------------------------
# Target selection.

TARGET_ROLE = codes("PRIMARY", "SECONDARY", "ALL")
# Target filters keep their historical encoding: small IDs in the low five
# bits combined with TARGET_FLAG qualifiers, plus later single-value IDs
# chosen above those bits. Redesigning it means changing the CUDA decoder.
TARGET_FILTER = dict(
    NONE=0,
    OTHER_FRIENDLY_CREATURE=1,
    CREATURE=2,
    OTHER_NONLAND_PERMANENT=3,
    FRIENDLY_CREATURE=4,
    OPPONENT_CREATURE_OR_PLANESWALKER=5,
    CREATURE_OR_PLANESWALKER=6,
    ANY_TARGET=7,
    OWN_GRAVEYARD_PERMANENT_CARD=8,
    CREATURE_WITH_PLUS_COUNTER=9,
    OPPONENT_PLAYER=10,
    WHITE_OR_BLACK_SPELL=11,
    CREATURE_WITH_FLYING=12,
    OPPONENT_CREATURE=13,
    ARTIFACT_OR_ENCHANTMENT=14,
    FRIENDLY_PERMANENT=15,
    OPPONENT_NONLAND_PERMANENT=16,
    ATTACKING_CREATURE=17,
    OTHER_CONTROLLED_CREATURE=18,
    OWN_GRAVEYARD_CARD=19,
    PLAYER=20,
    OTHER_CONTROLLED_PERMANENT=21,
    OTHER_CONTROLLED_CREATURE_OR_PLANESWALKER=22,
    SPELL=23,
    CREATURE_OR_LEGENDARY_SPELL=24,
    CREATURE_ENTERED_THIS_TURN=25,
    OWN_GRAVEYARD_LAND_CARD=26,
    FRIENDLY_PLANESWALKER=27,
    OTHER_CREATURE_OR_PLANESWALKER=28,
    OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD=29,
    OWN_GRAVEYARD_OTHER_CREATURE_CARD=30,
    TRIGGERED_ABILITY_OR_COLORLESS_SPELL=31,
    # Base-zero extension IDs.
    NONCREATURE_SPELL=32,
    ANY_GRAVEYARD_CARD=64,
    NONCREATURE_NONLAND_PERMANENT=96,
    SPELL_OR_CREATURE=128,
    ARTIFACT_OR_CREATURE=160,
    OWN_GRAVEYARD_CREATURE_CARD=192,
    OWN_GRAVEYARD_INSTANT_OR_SORCERY_CARD=224,
    OPPONENT_PERMANENT=512,
    CREATURE_ATTACKED_THIS_TURN=1024,
    OPPONENT_ARTIFACT_OR_CREATURE=2048,
    ATTACKING_OR_BLOCKING_CREATURE=4096,
    CONTROLLED_CREATURE_OR_PLANESWALKER=8192,
    LAND=16384,
    ARTIFACT_OR_NONAURA_ENCHANTMENT=32768,
    ACTIVATED_OR_TRIGGERED_ABILITY=65536,
)
TARGET_PROFILE_ENCODING = dict(
    LEGACY_BASE_MASK=31, EXTENSION_TAG=64, EXTENSION_MASK=192
)
TARGET_FLAG = dict(
    BOUND_POWER=1 << 5,
    NONLEGENDARY=64,
    LEGENDARY=128,
    OPTIONAL=256,
    COLOR_SHIFT=9,
    COLOR_MASK=0x3E00,
    BOUND_MAXIMUM=1 << 14,
    BOUND_TOUGHNESS=1 << 15,
    BOUND_SHIFT=16,
    BOUND_MASK=0x7FFF0000,
    MANA_VALUE_MAXIMUM=1 << 14,
    MANA_VALUE_SHIFT=16,
    MANA_VALUE_MASK=0x7FFF0000,
)
# Object targets are positive slots; players use negative values.
TARGET_SELECTION = dict(PENDING=0, NONE=-1, PLAYER0=-2, PLAYER1=-3)
# Bits in slot zero of a target-options buffer.
TARGET_OPTION = flags("NONE", "PLAYER0", "PLAYER1")
TARGET_INFORMATION = codes("SNAPSHOT", "CURRENT")
TARGET_TRAIT = codes("LEGENDARY", start=1)
STACK_ABILITY_KIND = codes("UNKNOWN", "TRIGGERED", "ACTIVATED")
# Card types a "one of each type" target set can contain.
TARGET_SET_TYPES = tuple(
    CARD_TYPE[name]
    for name in (
        "ARTIFACT",
        "BATTLE",
        "CREATURE",
        "ENCHANTMENT",
        "INSTANT",
        "KINDRED",
        "PLANESWALKER",
        "SORCERY",
    )
)
RELATION = codes("ANY", "CONTROLLER", "OPPONENT", "ACTOR_CONTROLLER")

# ---------------------------------------------------------------------------
# Effect programs: rows of (opcode, first operand, second operand).

INSTRUCTION_FIELD = dict(OPCODE=0)
COUNTER_ARGUMENT = dict(FIELD=1, AMOUNT=2)
# A positive second word fixes the mana amount; zero uses the current value.
MANA_ARGUMENT = dict(COLOR=1)
ZONE_ARGUMENT = dict(FROM=1, TO=2)
BRANCH_ARGUMENT = dict(IF_TRUE=1, IF_FALSE=2)
MODIFIER_ARGUMENT = dict(POWER=1, TOUGHNESS=2)
KEYWORD_ARGUMENT = dict(MASK=1)
SELECTED_DAMAGE_OPTION = dict(REVERSE_ROLES=1, RECIPIENT_ABILITY_LOSS=2)
EFFECT_AMOUNT = codes("LIFE_GAINED_THIS_TURN", start=1)
# Special search profiles; a creature-type search passes -(type identity).
LIBRARY_SEARCH = dict(
    DISTINCT_BASIC_NAMES_X=-1,
    LANDS_EVENT_DAMAGE=-2,
    COLORLESS_CREATURE=-3,
)
REVEALED_HAND_SELECTOR = codes("NONLAND_PERMANENT", "NONLAND")
LIBRARY_PLACEMENT = codes("TOP", "BOTTOM")

OP = codes(
    # Program control. END must be zero: unused program rows are zeroed.
    "END",
    "BRANCH",
    "MAY",
    "MAY_PLAYER_APNAP",
    "REFLEXIVE_ENTRY",
    "QUEUE_REFLEXIVE",
    "QUEUE_DISCARD_REFLEXIVE",
    "SELECT_TARGET_ROLE",
    "CAPTURE_TARGET",
    # Reading a value for later instructions.
    "READ_COUNTER",
    "READ_LOOK_HISTORY",
    "READ_SNAPSHOT_ATTACKING",
    "READ_SNAPSHOT_TRAITS",
    "READ_TARGET_TRAITS",
    "READ_CAST_ORIGIN",
    "READ_ENTRY_SUBJECT_MOUNTAIN",
    "READ_CONTROLLER_LIBRARY_EMPTY",
    "READ_CONTROLLER_ZONE_THRESHOLD",
    "READ_CONTROLLER_DISCARD_HISTORY",
    "READ_CONTROLLER_GRAVEYARD_MAX_MANA_VALUE",
    "READ_CONTROLLED_OTHER_TYPES_COLORS",
    "READ_GREATEST_CONTROLLED_CREATURE_POWER",
    "READ_TARGET_PLAYER_LIBRARY_GRAVEYARD_HISTORY",
    "COUNT_CONTROLLER_CREATURES",
    "COUNT_CONTROLLER_ISLANDS",
    "COUNT_CONTROLLER_TYPE",
    "COUNT_CONTROLLER_ZONE_CARDS",
    # Counters.
    "ADD_COUNTER",
    "ADD_TARGET_COUNTER",
    "ADD_TARGET_COUNTER_VALUE",
    "ADD_TARGET_GROUP_COUNTER",
    "ADD_TARGET_ROLE_PLUS_COUNTER",
    "ADD_TARGET_CHOSEN_X_COUNTER",
    "ADD_TARGET_PLAYER_CREATURE_COUNTERS",
    "ADD_EVENT_SUBJECT_COUNTER_VALUE",
    "ADD_CONTROLLER_CREATURE_COUNTERS",
    "ADD_CONTROLLER_CREATURE_COUNTERS_VALUE",
    "ADD_CONTROLLER_PLANESWALKER_COUNTERS",
    "ADD_CONTROLLER_SUBTYPE_COUNTERS",
    "ADD_COUNTERED_CONTROLLER_CREATURE_COUNTERS",
    "ADD_OTHER_CONTROLLED_TOKEN_TYPE_COUNTERS",
    "ADD_CREATED_TOKEN_ZONE_COUNTERS",
    "COPY_SOURCE_COUNTERS_TARGET",
    "REMOVE_TARGET_COUNTERS_UP_TO",
    "REMOVE_SOURCE_TIME_COUNTER",
    "PAY_SOURCE_COUNTER_OTHER_CREATURES",
    "MAY_PAY_SOURCE_COUNTER",
    "PROLIFERATE_CONTROLLED_PLANESWALKER_TYPES",
    "EMPOWER",
    "EMPOWER_VALUE",
    "EMPOWER_EXCESS",
    # Mana and payments.
    "ADD_MANA",
    "ADD_NONCREATURE_SPELL_MANA",
    "GRANT_MOUNTAIN_TAP_RED_MANA",
    "GRANT_LAND_MANA_UNTIL_EXILE_CAST",
    "MAY_PAY_GENERIC",
    "PAY_CONTROLLER_LIFE",
    # Spells on the stack.
    "COUNTER_TARGET_SPELL",
    "COUNTER_UNLESS_PAY_GENERIC",
    "COUNTER_UNLESS_PAY_DISCARD",
    "COUNTER_UNLESS_SACRIFICE",
    "REGISTER_NEXT_SPELL_COPY",
    "COPY_EVENT_SPELL",
    "GRANT_NEXT_SPELL_UNCOUNTERABLE",
    "GRANT_TARGET_MANA_COST_FLASHBACK",
    "GRANT_LOYALTY_INSTANT",
    "EXILE_TOP_OPTIONAL_CAST",
    "EXILE_COPY_TARGET_SET",
    "CAST_CARD_COPIES_BUDGET",
    # Damage, life and winning.
    "DAMAGE_OPPONENT",
    "DAMAGE_EACH_PLAYER",
    "DAMAGE_TARGET",
    "DAMAGE_TARGET_RESULT",
    "DAMAGE_TARGET_CHOSEN_X",
    "DAMAGE_OPPOSING_CREATURES_PLANESWALKERS",
    "DAMAGE_CREATURES_EXCEPT_CONTROLLER_TOKENS",
    "DAMAGE_TOP_PLACEMENT_OWNER",
    "DAMAGE_EVENT_SUBJECT_CONTROLLER",
    "DAMAGE_EVENT_SUBJECT_OPPONENTS",
    "SELECTED_PERMANENT_DAMAGE",
    "FIGHT_SOURCE_TARGET",
    "FIGHT_TARGETS",
    "GAIN_CONTROLLER",
    "LOSE_CONTROLLER_LIFE",
    "LOSE_CONTROLLER_DRAWN_LIFE",
    "LOSE_TARGET_PLAYER_LIFE",
    "WIN_CONTROLLER",
    # Drawing, discarding, milling and looking.
    "DRAW_CONTROLLER",
    "DRAW_CONTROLLER_VALUE",
    "DRAW_SNAPSHOT_CONTROLLER",
    "DRAW_TARGET_PLAYER",
    "DRAW_CHOSEN_PLAYER_APNAP",
    "DISCARD_CONTROLLER",
    "DISCARD_CONTROLLER_GROUP",
    "DISCARD_CONTROLLER_HAND",
    "DISCARD_OPPONENT",
    "DISCARD_OPPONENT_GROUP",
    "DISCARD_CHOSEN_HANDS",
    "DISCARD_NONLAND_COUNT_PREDICATE",
    "MAY_DISCARD",
    "RANDOM_DISCARD_CONTROLLER",
    "RANDOM_DISCARD_TARGET_CHOSEN_X",
    "REVEAL_TARGET_HAND",
    "CHOOSE_TARGET_HAND_DISCARD",
    "CHOOSE_TARGET_HAND_EXILE",
    "MILL_CONTROLLER",
    "LOOK_ONE",
    # Libraries and searching.
    "SEARCH_BASIC_LAND",
    "SHUFFLE_SOURCE_OWNER_LIBRARY",
    "SHUFFLE_TARGET_OWNER_LIBRARY",
    "MOVE_TARGET_OWNER_LIBRARY",
    "EXILE_OPPONENT_LIBRARIES_EXCEPT_BOTTOM",
    "EXILE_TOP_PLAY_THROUGH_NEXT_TURN",
    "REVEAL_UNTIL_PERMANENT_RANDOM_BOTTOM",
    "REVEAL_OUTSIDE_DISTINCT_PAIR",
    "MAY_REVEAL_OUTSIDE_DISTINCT_PAIR",
    "OPPONENT_CHOOSE_REVEALED_TO_HAND",
    # Moving permanents and cards between zones.
    "ENTER_PERMANENT",
    "MOVE_SOURCE",
    "MOVE_TARGET",
    "MOVE_MATCHING_PERMANENTS",
    "DESTROY_TARGET",
    "DESTROY_MATCHING_PERMANENTS",
    "DESTROY_EXCEPT_CHOSEN_CREATURE_TYPE",
    "SACRIFICE_SOURCE",
    "MAY_SACRIFICE_CONTROLLED_TYPE",
    "EACH_PLAYER_SACRIFICE_TYPE",
    "EXILE_TARGET_UNTIL_SOURCE_LEAVES",
    "EXILE_TARGET_CARD_RECEIPT",
    "EXILE_DELAYED_TOKEN",
    "MAY_EXILE_SELF_AND_NAMED_GRAVEYARD",
    "RETURN_SOURCE_WITH_FINALITY",
    "RETURN_EVENT_SUBJECT",
    "RETURN_GRAVEYARD_NONLAND_PERMANENTS",
    "RETURN_GRAVEYARD_WITH_COUNTERS",
    "RETURN_TARGET_OWNER_HAND",
    "RETURN_TARGET_TAPPED",
    "RETURN_MOVED_CARD",
    "RETURN_MOVED_CARD_TAPPED_NEXT_END",
    "RETURN_SURVEILLED_CARDS",
    "RETURN_SURVEILLED_MANA_VALUE",
    "MAY_RETURN_MILLED_PERMANENT",
    # Tokens, emblems and copies.
    "CREATE_TOKENS",
    "CREATE_TAPPED_TOKENS",
    "CREATE_TOKENS_DYNAMIC",
    "CREATE_TOKEN_RESULT",
    "CREATE_TOKEN_COHORT",
    "CREATE_TOKEN_KEYWORDS_EOT",
    "CREATE_OPPONENT_TOKENS",
    "CREATE_CAST_EMBLEM",
    "CREATE_CAST_DAMAGE_EMBLEM",
    "CREATE_CREATURE_BOOST_EMBLEM",
    "COPY_SOURCE_TOKEN",
    "COPY_SOURCE_TOKEN_DELAYED",
    "COPY_TARGET_TOKEN",
    "COPY_TARGET_PLAYER_CREATURES",
    "COPY_SOURCE_TARGET_UNTIL_END",
    # Power, toughness, keywords and types.
    "MODIFY_TARGET",
    "MODIFY_TARGET_VALUE",
    "MODIFY_TARGET_UNTIL_NEXT_TURN",
    "MODIFY_SOURCE",
    "MODIFY_SOURCE_VALUE",
    "MODIFY_SOURCE_ENTRY_POWER",
    "MODIFY_EVENT_SUBJECT",
    "MODIFY_CONTROLLER_CREATURES",
    "MODIFY_CONTROLLER_CREATURES_VALUE",
    "MODIFY_ALL_CREATURES",
    "SET_BASE_TARGET",
    "GRANT_SUBJECT_KEYWORDS",
    "GRANT_TARGET_KEYWORDS",
    "GRANT_SOURCE_KEYWORDS",
    "GRANT_CONTROLLER_CREATURES_KEYWORDS",
    "CHOOSE_SOURCE_KEYWORD",
    "CHOOSE_CREATURE_TYPE",
    "TARGET_CANT_BE_BLOCKED",
    # Tapping, attaching and preparing permanents.
    "UNTAP_TARGET",
    "UNTAP_TARGET_ROLE",
    "UNTAP_SOURCE",
    "UNTAP_CONTROLLER_TOKENS",
    "UNTAP_CONTROLLER_TYPES",
    "TAP_TARGET_GROUP",
    "ATTACH_SOURCE_TARGET",
    "PREPARE_SOURCE",
    "PREPARE_TARGET",
    "PREPARE_CONTROLLER_CREATURES",
    # Delayed triggers and lasting grants.
    "REGISTER_ATTACK_DEFENSE",
    "REGISTER_SOURCE_COMBAT_DRAW",
    "REGISTER_OPPONENT_ATTACK_GRANT",
    "GRANT_ATTACK_COHORT",
    "GRANT_TARGET_DIES_EXILE_THIS_TURN",
    "GRANT_CONTROLLER_LEGEND_EXEMPT",
    "ADDITIONAL_LAND_PLAY",
)

# Intervening conditions on triggered abilities and effects.
CONDITION = codes(
    "NONE",
    "SOURCE_NOT_PREPARED",
    "SOURCE_NONTOKEN",
    "SOURCE_CAST_BY_CONTROLLER",
    "SOURCE_TIME_COUNTER",
    "CONTROLLER_ACTIVATED_LOYALTY",
    "CONTROLLER_DRAWS_AT_LEAST",
    "CONTROLLER_CAST_NO_SPELL",
    "CONTROLLER_NO_PLANESWALKER",
    "CONTROLLER_LANDS_AT_LEAST",
    "CONTROLLER_OTHER_FORESTS_AT_LEAST",
    "CONTROLLER_GAINED_LIFE",
    "DEATHS_AT_LEAST",
    "OPPONENT_NONCOMBAT_DAMAGE_LAST_TURN",
)

# ---------------------------------------------------------------------------
# Events and the triggered or static abilities that watch them.

EVENT = codes(
    "PHASE_BEGAN",
    # Cards and zones.
    "ZONE_CHANGED",
    "CARD_DRAWN",
    "DISCARDED",
    "LAND_PLAYED",
    "SACRIFICED",
    "TOKEN_CREATED",
    "CARD_REVEALED",
    "LIBRARY_SHUFFLED",
    "SCRIED",
    "SURVEILLED",
    # Spells and abilities.
    "SPELL_CAST",
    "ABILITY_ACTIVATED",
    "BECOMES_TARGET",
    "LOYALTY_ACTIVATED",
    # Mana.
    "TAPPED",
    "UNTAPPED",
    "MANA_ADDED",
    "MANA_SPENT",
    # Combat.
    "ATTACK_DECLARED",
    "BLOCK_DECLARED",
    "BECAME_BLOCKED",
    "COMBAT_DAMAGE_PLAYER",
    "COMBAT_DAMAGE_CREATURE",
    "COMBAT_DAMAGE_PLANESWALKER",
    # Other damage and life.
    "NONCOMBAT_DAMAGE_PLAYER",
    "NONCOMBAT_DAMAGE_PERMANENT",
    "LIFE_GAINED",
    # Permanents.
    "LOYALTY_CHANGED",
    "ATTACHED",
    "BECAME_PREPARED",
    "LAST_TIME_REMOVED",
    start=1,
)
# A subscription matching several event kinds stores -(sum of 1 << kind),
# so kinds used that way must be below 31; ability_specs checks this.
EVENT_MASK_LIMIT = 31

E = fields(
    "kind",
    "subject",
    "incarnation",
    "controller",
    "from_zone",
    "to_zone",
    "creature",
    "player",
    "turn_step",
    "turn",
    "group",
    "defender_kind",
    "defender",
    "defender_incarnation",
    "attackers_at_player",
    "color",
    "amount",
    "recipient",
    "recipient_incarnation",
    "ability",
    "stack_instance",
    "entry_types",
    "entry_plains",
)
# Event words reused by kind. Values are stored plus one; zero is unknown.
# Zone changes: token-ness, the resolving spell's X, and the entering land's
# basic land types.
ZONE_EVENT_TOKEN = E["defender_kind"]
ZONE_EVENT_X = E["color"]
ZONE_EVENT_BASIC_LAND_TYPES = E["defender"]
# Spell casts: facts about the completed cast.
CAST_EVENT_EQUIPMENT = E["defender_kind"]
CAST_EVENT_CONTROLLED_CREATURE_TARGET = E["defender"]
CAST_EVENT_OPPONENT_OR_CREATURE_TARGET = E["defender_incarnation"]

# Triggered and static abilities currently in play (SUBSCRIPTIONS rows).
SUB = fields(
    "active",
    "source",
    "incarnation",
    "controller",
    "ability",
    "event",
    "from_zone",
    "to_zone",
    "creature",
    "turn_step",
    "relation",
    "program",
    "definition",
    "source_zone",
    "condition",
    "condition_min",
    "target_filter",
    "predicate",
    "static_rule",
    "enabled",
    "turn_limit",
    "used_turn",
    "used_incarnation",
    "history_turn",
    "static_value",
    "source_binding",
    "granted_keywords",
    "predicate_value",
    "secondary_target_filter",
    "timestamp",
    "entry_types",
    "entry_plains",
    "modal_parent",
    "copy_layer_timestamp",
    "target_set_types",
)

# Trigger predicates. Values stay below 256: the high bits are qualifiers.
PREDICATE = codes(
    "NONE",
    # The event's subject.
    "SOURCE_SUBJECT",
    "OTHER_SUBJECT",
    "SOURCE_OR_CREATURE_SUBJECT",
    "ENCHANTED_SUBJECT",
    "SOURCE_ENTERS_OR_DIES",
    "SOURCE_RECEIVES_DAMAGE_GROUP",
    "EVENT_SUBJECT_MANA_VALUE_MAX",
    "EVENT_SUBJECT_PT_MAX",
    "EVENT_SUBJECT_POWER_MIN",
    "ENTRY_BASIC_LAND_TYPES",
    # Combat.
    "ATTACKS_PLAYER_ALONE",
    "PLAYER_ATTACKS",
    "OPPONENT_COMBAT_DURING_CONTROLLER_TURN",
    # Spells cast.
    "FIRST_NONCREATURE_CAST",
    "PREPARE_SPELL_CAST",
    "REPLICATE_CAST",
    "EQUIPMENT_OR_CONTROLLED_CREATURE_TARGET_CAST",
    "OPPONENT_OR_OPPONENT_CREATURE_TARGET_CAST",
    "SPELL_COLORLESS_CREATURE_TYPE",
    "SPELL_TYPES",
    # Amounts.
    "POSITIVE_AMOUNT",
    "LOYALTY_COST_REMOVED_AT_LEAST",
    "OPPONENT_NONCOMBAT_DAMAGE_GROUP",
)
PREDICATE_QUALIFIER = dict(BASE_MASK=255, NONTOKEN=256, TOKEN=512)

# Where a listening ability comes from: printed, granted, or a delayed trigger
# that keeps its creating controller and expires by turn.
SOURCE_BINDING = codes(
    "PRINTED",
    "EQUIPPED_CREATURE",
    "COPIABLE_ADDITION",
    "DELAYED_NEXT_SPELL",
    "DELAYED_NEXT_END",
    "DELAYED_ATTACK_DEFENSE",
    "DELAYED_OPPONENT_ATTACK_GRANT",
    "DELAYED_SOURCE_COMBAT_DRAW",
)

STATIC_RULE = codes(
    "NONE",
    # Creature characteristics.
    "CONTROLLER_CREATURE_STATS",
    "CONTROLLER_CREATURE_TOKEN_STATS",
    "EQUIPPED_CREATURE_STATS",
    "ATTACHED_CREATURE_STATS",
    "ATTACHED_ANIMATION",
    "ATTACHED_CREATURE_GRANTED_ACTIVATION",
    "SELF_CONTROLLER_ZONE_COUNT_POWER",
    "SELF_CONTROLLER_ZONE_THRESHOLD",
    "CONTROLLER_CREATURE_KEYWORDS",
    "CONTROLLER_TYPED_KEYWORDS",
    "CONTROLLER_LAND_KEYWORDS",
    "SELF_CONTROLLED_SUBTYPE_KEYWORDS",
    "SELF_CONTROLLER_TURN_KEYWORDS",
    "SELF_NO_LIFETIME_COMBAT_DAMAGE_KEYWORDS",
    "SELF_OPPONENT_NONCOMBAT_DAMAGE_KEYWORDS",
    # Combat.
    "COMBAT_ACTION_LOCK",
    "ENCHANTED_CREATURE_RESTRICTIONS",
    "CONTROLLER_CREATURE_PT_MAX_CANT_BE_BLOCKED",
    "CONTROLLER_ATTACK_WITH_DEFENDER",
    "SELF_ATTACK_WITH_DEFENDER_AFTER_LOOK",
    "CONTROLLER_TOUGHNESS_COMBAT_DAMAGE_IF_GREATER",
    "SELF_NEGATIVE_POWER_POSITIVE_COMBAT_DAMAGE",
    "CONTROLLED_PLANESWALKER_ATTACK_LIMIT",
    # Spells and costs.
    "GENERIC_SPELL_COST",
    "HAND_FREE_BASE_CREATURE_COUNT",
    "CONTROLLER_INSTANT_SORCERY_SPLIT_SECOND",
    "LINKED_EXILE_CAST",
    # Planeswalkers.
    "CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY",
    "CONTROLLED_PLANESWALKERS_KEEP_ZERO_LOYALTY",
    # Replacements on entering, dying, tokens, counters and damage.
    "TYPES_ENTER_TAPPED",
    "TYPES_ENTER_DONT_TRIGGER",
    "CONTROLLER_CREATURE_EXTRA_PLUS_COUNTER",
    "CONTROLLER_TOKEN_CREATION_REPLACEMENT",
    "CONTROLLER_GRAVEYARD_EXILE",
    "OPPONENT_CREATURE_DIES_EXILE",
    "CONTROLLER_NONCOMBAT_OPPONENT_DAMAGE_BONUS",
    # Turn structure.
    "CONTROLLER_SKIP_DRAW_STEP",
    "CONTROLLER_MAX_HAND_SIZE",
    "SELF_SKIP_CONTROLLER_UNTAP",
)

# ---------------------------------------------------------------------------
# Source facts: what a resolving ability may need to know about its source
# after the source has left. Properties below len(FIELDS) are object fields;
# the next ones are STAT fields (offset by len(FIELDS)); then come the
# derived properties below. A program's needs form one 64-bit mask.

SOURCE_FACT = fields("source", "incarnation", "property", "value", "known")
_SOURCE_PROPERTY_BASE = len(FIELDS) + STAT["ability_loss_timestamp"]
SOURCE_PROPERTY = codes(
    "PREPARED",
    "ENTRY_SUBJECT_MOUNTAIN",
    "ENTRY_SUBJECT_POWER",
    "EVENT_SUBJECT_CONTROLLER",
    "EVENT_SUBJECT_DAMAGE",
    "CAST_PLAYER",
    "COPY_LAYER",
    start=_SOURCE_PROPERTY_BASE,
)
SOURCE_PROPERTIES = _SOURCE_PROPERTY_BASE + len(SOURCE_PROPERTY)

# ---------------------------------------------------------------------------
# The stack: pending triggers and stack objects share the FRAME layout.

# Zero is unknown, -1 explicitly not cast, otherwise the cast zone plus one.
CAST_ORIGIN = dict(UNKNOWN=0, UNCAST=-1)
# Words from "target_set_types" on are cleared when a trigger is queued.
FRAME = fields(
    "valid",
    "instance",
    "source",
    "incarnation",
    "controller",
    "ability",
    "program",
    "event_subject",
    "event_group",
    "condition",
    "condition_min",
    "target_filter",
    "target",
    "target_incarnation",
    "event_subject_incarnation",
    "spell",
    "related_stack_instance",
    "secondary_target_filter",
    "secondary_target",
    "secondary_target_incarnation",
    "cast_origin",
    "library_placement_result",
    "modal_parent",
    "ability_kind",
    "replicate_count",
    "copy_target_eligible",
    "selected_modes",
    "damage_result_ready",
    "damage_result_actual",
    "damage_result_excess",
    "chosen_x",
    "grouped_discard_first_slot",
    "grouped_discard_first_incarnation",
    "effect_discard_nonland_count",
    "target_group_limit",
    # Zero is unknown; otherwise the triggering damage plus one.
    "event_damage_amount",
    "secondary_related_stack_instance",
    # Third to fifth target roles, four words each; CUDA indexes them as rows.
    prefixed(
        ("third_", "fourth_", "fifth_"),
        ("target_filter", "target", "target_incarnation", "related_stack_instance"),
    ),
    "active_target_role",
    "target_set_types",
    "target_set_cursor",
    rows("target_set", TARGET_SET_SIZE, ("slot", "incarnation")),
)
# A grouped choice in progress keeps its first pick in these frame words.
GROUP_CHOICE_SCRATCH = dict(
    FIRST_SLOT=FRAME["grouped_discard_first_slot"],
    FIRST_INCARNATION=FRAME["grouped_discard_first_incarnation"],
)
# A spell copy remembers the copied spell's frame until its delayed trigger.
SPELL_COPY_SNAPSHOT = fields("trigger_instance", "definition", "printed_definition")
SPELL_COPY_SNAPSHOT_FRAME = len(SPELL_COPY_SNAPSHOT)
SPELL_COPY_SNAPSHOT_WORDS = SPELL_COPY_SNAPSHOT_FRAME + len(FRAME)

# One snapshot of an object as it was when an effect began resolving.
SNAPSHOT = fields("valid", "slot", "incarnation")
SNAPSHOT_OBJECT = len(SNAPSHOT)
SNAPSHOT_STAT = SNAPSHOT_OBJECT + len(FIELDS)
SNAPSHOT_COMBAT = SNAPSHOT_STAT + len(STAT)
SNAPSHOT_WORDS = SNAPSHOT_COMBAT + len(COMBAT)

# ---------------------------------------------------------------------------
# Turn structure and the engine's processing state.

STEP = codes(
    "UNTAP",
    "UPKEEP",
    "DRAW",
    "FIRST_MAIN",
    "BEGIN_COMBAT",
    "DECLARE_ATTACKERS",
    "DECLARE_BLOCKERS",
    "FIRST_STRIKE_DAMAGE",
    "COMBAT_DAMAGE",
    "END_COMBAT",
    "SECOND_MAIN",
    "END",
    "CLEANUP",
)
MODE = codes(
    "IDLE",
    "FINISHED",
    "ERROR",
    # The engine is processing on its own.
    "MATCH",
    "STABILIZE",
    "RESOLVE",
    "CLEANUP",
    "TURN_ACTION",
    "EFFECT_DRAW",
    "ZONE_RETURN",
    # Waiting for a player's decision.
    "OPENING",
    "PRIORITY",
    "ANNOUNCEMENT",
    "TARGET",
    "ORDER",
    "TRIGGER_MODE",
    "DAMAGE_ASSIGNMENT",
    "LOOK_CHOICE",
    "UNLESS_PAYMENT",
    "OBJECT_CHOICE",
    # Waiting for an observed fact while replaying a recorded game.
    "ACTION_OBSERVATION",
    "LOOK_OBSERVATION",
    "PUBLIC_MOVE_OBSERVATION",
    "SEARCH_OBSERVATION",
    "CHANCE_OBSERVATION",
)
# What the event matcher resumes once triggers are placed.
CONTINUATION = codes("PLACE_TRIGGERS", "RESOLVE_EFFECT", "TURN_ACTION", "CLEANUP")
ERROR = codes(
    "COMMAND",
    "CAPACITY",
    "STALE",
    "UNKNOWN",
    "PROGRAM",
    "LKI_REQUIRED",
    "UNSUPPORTED",
    start=1,
)
FINISH_REASON = codes("NONE", "CONCEDE", "TIMEOUT")
OPENING = codes("START_PLAYER", "DEAL", "MULLIGAN", "KEEP", "BOTTOM", "BEGIN", start=1)
# Model input: which kind of outside-the-game rules apply.
OUTSIDE_FORMAT = codes("UNKNOWN", "SANCTIONED_SIDEBOARD", "CASUAL_OUTSIDE")

CHOICE_KIND = codes(
    # Choosing objects.
    "OBJECT",
    "SPELL_COPY_TARGET",
    "LEGEND_KEEP",
    "COUNTER_REMOVAL",
    "PROLIFERATE",
    "ENTRY_COPY",
    # Choosing a value.
    "MAY",
    "MANA_COLOR",
    "KEYWORD",
    "CREATURE_TYPE",
    "ENTRY_COLOR",
    "ENTRY_BEHOLD",
    "LIBRARY_PLACEMENT",
    # Optional payments.
    "OPTIONAL_MANA_PAYMENT",
    "OPTIONAL_LIFE_PAYMENT",
    "NAMED_GRAVEYARD_EXILE_COST",
    # Discarding.
    "OPTIONAL_DISCARD",
    "MANDATORY_DISCARD",
    "GROUPED_DISCARD",
    "REVEALED_HAND_DISCARD",
    "RANDOM_DISCARD",
    "RANDOM_DISCARD_GROUP",
    # Searching.
    "BASIC_LAND_SEARCH",
    "DISTINCT_BASIC_LAND_SEARCH",
    "LAND_BATTLEFIELD_GROUP_SEARCH",
    "LAND_GRAVEYARD_SEARCH",
    "ENCHANTMENT_SEARCH",
    "CREATURE_TYPE_SEARCH",
    "COLORLESS_CREATURE_SEARCH",
    "PLANESWALKER_SEARCH",
    "PRIVATE_CARD_SEARCH",
    # Casting during resolution.
    "RESOLUTION_CAST",
    "RESOLUTION_COPY_CAST",
    # Cards from outside the game.
    "OUTSIDE_PAIR",
    "OUTSIDE_PICK",
    "OUTSIDE_MAY",
    start=1,
)
OBJECT_CHOICE_FILTER = codes(
    "CONTROLLED_TOKEN_DEFINITION",
    "OPTIONAL_CONTROLLED_TYPE",
    "MANDATORY_CONTROLLED_TYPE",
    "GREATEST_MANA_VALUE_CONTROLLED_TYPE",
    "CONTROLLED_PLANESWALKER_TOKEN_SUBTYPE",
    "OPTIONAL_MILLED_PERMANENT",
    "AURA_ENTRY_HOST",
    "EFFECTIVE_AURA_ENTRY_HOST",
    start=1,
)

# Diagnostic trace rows (TRACES per game).
TRACE = codes(
    # Engine.
    "EVENT",
    "TRIGGER",
    "STACK",
    "PASS",
    "CONDITION_FAILED",
    "TURN_ACTION",
    "CLEANUP",
    "GAME_OVER",
    # Casting and paying.
    "CAST",
    "ACTIVATE",
    "NONMANA_ACTIVATE",
    "LAND",
    "LAND_PERMISSION",
    "MANA",
    "PAYMENT",
    "PAYMENT_CHOICE",
    "SPELL_COST",
    "SOURCE_MOVE_COST",
    "TARGET",
    "INVALID_TARGET",
    "STACK_COUNTERED",
    # Combat, damage and life.
    "DECLARATION",
    "BLOCK_DECLARATION",
    "DAMAGE_ASSIGNMENT",
    "DAMAGE",
    "CREATURE_DAMAGE",
    "PLANESWALKER_DAMAGE",
    "NONCOMBAT_DAMAGE",
    "LIFE_GAIN",
    # Permanents.
    "ENTER",
    "SACRIFICE",
    "TOKEN_CREATED",
    "ATTACHMENT",
    "COUNTER",
    "MODIFIER",
    "BASE_POWER_TOUGHNESS",
    "KEYWORDS",
    "UNTAP",
    # Cards and libraries.
    "DRAW",
    "DISCARD",
    "LOOK",
    "LOOK_CHOICE",
    "LIBRARY_PLACEMENT",
    "SEARCH_BASIC_LAND",
    "REVEAL",
    "SHUFFLE",
    start=1,
)

# ---------------------------------------------------------------------------
# Commands: how players and the host drive the engine. Each is COMMAND_WORDS
# long; word zero is the kind and the rest are named per kind.

COMMAND = codes(
    # Game flow.
    "OPENING",
    "BEGIN_PHASE",
    "DRIVE_TURN",
    "PASS",
    "CONCEDE",
    "EXTERNAL_TIMEOUT",
    # Casting spells and activating abilities.
    "BEGIN_ANNOUNCEMENT",
    "SELECT_ANNOUNCEMENT",
    "BEGIN_MANA",
    "COMPLETE_ANNOUNCEMENT",
    "ANNOUNCE",
    "TARGET",
    "TRIGGER_MODE",
    "ORDER",
    # Combat.
    "DECLARE_ATTACKERS",
    "DECLARE_BLOCKERS",
    "ASSIGN_DAMAGE",
    # Choices while resolving.
    "CHOOSE_OBJECT",
    "CHOOSE_RESOLUTION",
    "LOOK_CHOICE",
    "PAY_UNLESS",
    "DISCARD_TO_LIMIT",
    # Facts supplied while replaying a recorded game.
    "MOVE_GROUP",
    "VALIDATE_CHARACTERISTICS",
    "OBSERVE_CHANCE",
    "OBSERVE_LIBRARY_PLACEMENT",
    start=1,
)
COMMAND_FIELD = dict(KIND=0)
PASS_FIELD = dict(PLAYER=1)
ORDER_FIELD = dict(PENDING_INDEX=1, PLAYER=2)
MOVE_GROUP_FIELD = dict(START=1, COUNT=2, GROUP=3)
BEGIN_PHASE_FIELD = dict(TURN_STEP=1, ACTIVE=2, TURN=3, GROUP=4)
DRIVE_TURN_FIELD = dict(BOUNDARY_GROUP=1)
TARGET_FIELD = dict(SLOT=1, INCARNATION=2, PLAYER=3)
DECLARATION_COMMAND_FIELD = dict(START=1, COUNT=2, PLAYER=3)
DAMAGE_COMMAND_FIELD = dict(START=1, COUNT=2, PLAYER=3, REQUEST=4)
OBJECT_CHOICE_COMMAND = dict(SLOT=1, INCARNATION=2, PLAYER=3, REQUEST=4)
RESOLUTION_CHOICE_COMMAND = dict(VALUE=1, PLAYER=2, REQUEST=3)
ANNOUNCE_COMMAND = dict(INDEX=1, PLAYER=2)
UNLESS_PAYMENT_COMMAND = dict(REQUEST=1, PLAYER=2)
LOOK_COMMAND = dict(PLAYER=1, CHOICE=2, RETAINED_ORDER=3)

# Command payload rows.
SELECTION = fields("slot", "incarnation")
MOVEMENT_FIELD = dict(SLOT=0, INCARNATION=1, DESTINATION=2)
DECLARATION_FIELD = dict(
    SLOT=0, INCARNATION=1, DEFENDER_KIND=2, DEFENDER=3, DEFENDER_INCARNATION=4
)
BLOCK_DECLARATION_FIELD = dict(
    BLOCKER=0, INCARNATION=1, ATTACKER=2, ATTACKER_INCARNATION=3, RESERVED=4
)
DAMAGE_ASSIGNMENT_FIELD = dict(
    SOURCE=0, INCARNATION=1, RECIPIENT=2, RECIPIENT_INCARNATION=3, AMOUNT=4
)

# An announcement: one request to play a land, cast a spell or activate an
# ability, with its choices and payment. CUDA checks that words past certain
# points (plan_start, ability, target) are unused, so field order matters.
ANNOUNCE_KIND = codes("PLAY_LAND", "ACTIVATE", "CAST", "PAY_COST", start=1)
ANNOUNCEMENT = fields(
    "kind",
    "slot",
    "incarnation",
    "ability",
    "plan_start",
    "plan_count",
    mana(),
    "target",
    "target_incarnation",
    "mana_choice",
    "restricted_start",
    "restricted_count",
    "sacrifice_slot",
    "sacrifice_incarnation",
    "secondary_target",
    "secondary_target_incarnation",
    "discard_slot",
    "discard_incarnation",
    "behold_slot",
    "behold_incarnation",
    "behold_definition",
    "tap_first_slot",
    "tap_first_incarnation",
    "tap_second_slot",
    "tap_second_incarnation",
    "cost_choice",
    "replicate_count",
    "convoke_start",
    "convoke_count",
    "chosen_x",
    "flashback_option",
    "sacrifice_start",
    "sacrifice_count",
    "two_brid_colored",
    # Third to fifth target roles; CUDA indexes them as rows.
    prefixed(("third_", "fourth_", "fifth_"), ("target", "target_incarnation")),
    "base_cost",
)
PAYMENT_SOURCE = fields("slot", "incarnation", "ability", "mana_choice")
UNLESS_COST = dict(SACRIFICE_OFFSET=1)

# Mana with a spending restriction is tracked in lots within the mana pool.
MANA_RESTRICTION = codes(
    "NONE", "NOT_HAND_SPELL", "NONCREATURE_SPELL", "PLANESWALKER_SPELL"
)
RESTRICTED_MANA = fields("player", "color", "restriction", "amount")
RESTRICTED_SPEND = fields("color", "restriction", "amount")

# ---------------------------------------------------------------------------
# Observations a recorded game supplies while it is replayed, and diagnostic
# mana records.

# Action observations share ANNOUNCE_KIND's values and add two of their own.
ACTION_OBSERVATION = fields("kind", "slot", "incarnation", "definition")
ACTION_OBSERVATION_KIND = dict(
    PUBLIC_OUTSIDE_CONTEXT=len(ANNOUNCE_KIND) + 1,
    PUBLIC_OUTSIDE_CARD=len(ANNOUNCE_KIND) + 2,
)
OUTSIDE_PAIR_OBSERVATION = fields("kind", "frame", "request", "source")
DRAW_OBSERVATION = fields("slot", "incarnation", "definition", "creature")
SEARCH_OBSERVATION = fields(
    "request", "player", "slot", "incarnation", "definition", "creature"
)
PUBLIC_MOVE = fields(
    "player", "slot", "incarnation", "from_zone", "to_zone", "definition", "creature"
)

LOOK = flags("SCRY", "SURVEIL", "REVEAL_UNTIL")
LOOK_CHOICE = codes("KEEP", "GRAVEYARD", "BOTTOM")
# The two-card look window repeats the first card's five columns.
LOOK_STATE = fields(
    "active",
    "instance",
    "player",
    "kind",
    "library_count",
    "top",
    "incarnation",
    "definition",
    "creature",
    "public_disclosure",
    "amount",
    "ready",
    "second_top",
    "second_incarnation",
    "second_definition",
    "second_creature",
    "second_public_disclosure",
    "graveyard_mask",
)
LOOK_OBSERVATION = fields(
    "player", "slot", "incarnation", "definition", "creature", "public_disclosure"
)

MANA_OBSERVATION = fields(
    "kind",
    "player",
    "source",
    "incarnation",
    "definition",
    "ability",
    "color",
    "restriction",
    "amount",
    "reason",
    "transaction",
    "frame_instance",
    "steps",
    "command",
    "turn",
    "step",
    "physical_kind",
    "printed_definition",
)
MANA_OBSERVATION_KIND = codes("ADD", "SPEND", "EXPIRE", start=1)
MANA_OBSERVATION_REASON = codes(
    "BASE", "BONUS", "EFFECT", "PAYMENT", "BOUNDARY", start=1
)
MANA_PHYSICAL_KIND = codes("UNKNOWN", "REAL_CARD", "TOKEN", "COPY")

# ---------------------------------------------------------------------------
# Lasting per-game rows kept inside the header.

# An exiled card that returns when its source leaves (CR 610.3).
ZONE_DURATION = fields(
    "source",
    "source_incarnation",
    "target",
    "target_incarnation",
    "ready",
    "tapped",
    "color",
    "counter_amount",
)
# Permission to play an exiled card until a later cleanup of the grantee.
PLAY_PERMISSION = fields("slot", "incarnation", "player", "created_turn")

# ---------------------------------------------------------------------------
# The per-game header.

H = fields(
    # Engine processing.
    "mode",
    "error",
    "finish_reason",
    "winner",
    "continuation",
    "command",
    "command_count",
    "event",
    "event_count",
    "scan",
    "subscription_count",
    "pending_count",
    "stack_count",
    "next_instance",
    "pc",
    "value",
    "trace_count",
    "steps",
    "boundary_group",
    "placement_wave",
    "effect_timestamp",
    "priority_return",
    "chance_recording",
    "viewer",
    # Turn and priority.
    "turn",
    "turn_step",
    "turn_cycle",
    "turn_driven",
    "active",
    "priority",
    "passes",
    "order_player",
    "untap_done",
    "cleanup_stage",
    "cleanup_priority",
    # Opening hands.
    "opening_stage",
    "opening_chooser",
    "opening_deal_player",
    "opening_decider",
    "opening_kept",
    "opening_declared",
    "opening_mulligans",
    per_player("opening_count"),
    per_player("opening_bottom"),
    # Players.
    "life_known",
    per_player("life"),
    per_player("hand_limit"),
    per_player("lands_played"),
    per_player("land_limit"),
    per_player("temporary_land_plays"),
    per_player("loyalty_activated"),
    per_player("loyalty_instant_subtypes"),
    # Model input: player counters, player-major in PLAYER_COUNTER order.
    per_player("player_counter", *(kind.lower() for kind in PLAYER_COUNTER)),
    # This turn's history per player.
    per_player("noncreature_casts"),
    per_player("spell_activity"),
    per_player("cards_drawn"),
    per_player("gameplay_drawn"),
    per_player("cards_discarded"),
    per_player("library_graveyard_cards"),
    per_player("noncombat_damage_received"),
    per_player("last_noncombat_damage_received"),
    per_player("life_gained"),
    "life_gained_known",
    "creature_deaths",
    # Combat.
    "combat_known",
    "combat_had_attackers",
    "first_damage_started",
    "damage_request_id",
    "damage_packet_count",
    "damage_ready",
    # Drawing and libraries.
    "draw_index",
    "draw_count",
    "failed_draw",
    "resolution_drawn",
    "shuffle_rng",
    "library_bank_capacity",
    per_player("library_bank_count"),
    "library_replay_request",
    # A player choice in progress.
    "choice_kind",
    "choice_request",
    "choice_frame",
    "choice_player",
    "choice_filter",
    "choice_definition",
    "choice_slot",
    "choice_incarnation",
    "choice_subject",
    "choice_subject_incarnation",
    "choice_answer",
    "payment_amount",
    "payment_player",
    "milled_frame",
    "milled_pc",
    # An announcement in progress, with its locked cost.
    "announcement_frame",
    "announcement_activation_profile",
    "announcement_any_type",
    "announcement_cost_choice",
    "announcement_generic",
    mana("announcement_"),
    "announcement_hybrid_mask",
    "announcement_hybrid_count",
    "announcement_sacrifice_slot",
    "announcement_sacrifice_incarnation",
    "announcement_discard_slot",
    "announcement_discard_incarnation",
    "announcement_behold_slot",
    "announcement_behold_incarnation",
    "announcement_behold_definition",
    "announcement_prepared_source",
    "announcement_prepared_incarnation",
    "mana_ability",
    # Permanents entering.
    "entry_announcement",
    "entry_plan_frame",
    "entry_plan_pc",
    "legend_sba_active",
    "created_token_slot",
    "created_token_incarnation",
    "created_token_frame",
    # Casting cards during a resolving spell. Cleared as one block.
    "resolution_cast_frame",
    "card_copy_frame",
    "card_copy_budget",
    rows("card_copy", CARD_COPY_SIZE, ("slot", "incarnation")),
    # Cards from outside the game.
    "outside_format",
    "outside_complete",
    # Observations supplied while replaying a recorded game.
    "actions_known",
    "announcement_count",
    "action_observation_index",
    "action_observation_count",
    "look_observation_index",
    "look_observation_count",
    "public_move_index",
    "public_move_count",
    "search_observation_index",
    "search_observation_count",
    # Lasting rows, at the end of the header.
    rows("zone_duration", ZONE_DURATIONS, ZONE_DURATION),
    rows("play_permission", PLAY_PERMISSIONS, PLAY_PERMISSION),
)
ZONE_DURATION_HEADER = H["zone_duration_0_source"]
PLAY_PERMISSION_HEADER = H["play_permission_0_slot"]


def cuda_definitions():
    """The ``#define`` block placed at the top of the engine source."""
    groups = {
        "F": F,
        "Z": ZONE,
        "M": MODE,
        "CONT": CONTINUATION,
        "EV": EVENT,
        "STEP": STEP,
        "ERR": ERROR,
        "FINISH_REASON": FINISH_REASON,
        "OPENING": OPENING,
        "OUTSIDE_FORMAT": OUTSIDE_FORMAT,
        "T": TRACE,
        "H": H,
        "E": E,
        "SUB": SUB,
        "FR": FRAME,
        "STAT": STAT,
        "CB": COMBAT,
        "TO": TURN_OBJECT,
        "FX": EFFECT,
        "FX_KIND": EFFECT_KIND,
        "CARD": CARD,
        "CARD_KIND": CARD_KIND,
        "CARD_COLOR": CARD_COLOR,
        "TYPE": CARD_TYPE,
        "SUBTYPE": SUBTYPE,
        "BASIC_LAND_TYPE": BASIC_LAND_TYPE,
        "CREATURE_TYPE_ID": CREATURE_TYPE_ID,
        "PLANESWALKER_TYPE_ID": PLANESWALKER_TYPE_ID,
        "KW": KEYWORD,
        "PLAYER_COUNTER": PLAYER_COUNTER,
        "PT_KNOWLEDGE": PT_KNOWLEDGE,
        "COPY_KIND": COPY_KIND,
        "STACK_LIFETIME": STACK_LIFETIME,
        "CAST_PROFILE": CAST_PROFILE,
        "ENTRY_POLICY": ENTRY_POLICY,
        "SPELL_COST_CONDITION": SPELL_COST_CONDITION,
        "SPELL_COST_CHOICE": SPELL_COST_CHOICE,
        "SELECTED_DISCARD": SELECTED_DISCARD,
        "FLASHBACK_OPTION": FLASHBACK_OPTION,
        "ACTIVATION": ACTIVATION,
        "ACTION": ACTION,
        "SPELL_DECLARATION": SPELL_DECLARATION,
        "SPELL_MODE": SPELL_MODE,
        "SEARCH_DEF": SEARCH_DEFINITION,
        "LIBRARY_SEARCH": LIBRARY_SEARCH,
        "REVEALED_HAND_SELECTOR": REVEALED_HAND_SELECTOR,
        "LIBRARY_PLACEMENT": LIBRARY_PLACEMENT,
        "TARGET_ROLE": TARGET_ROLE,
        "TARGET_FILTER": TARGET_FILTER,
        "TARGET_PROFILE_ENCODING": TARGET_PROFILE_ENCODING,
        "TARGET_FLAG": TARGET_FLAG,
        "TARGET_SELECTION": TARGET_SELECTION,
        "TARGET_OPTION": TARGET_OPTION,
        "TARGET_INFO": TARGET_INFORMATION,
        "TARGET_TRAIT": TARGET_TRAIT,
        "STACK_ABILITY_KIND": STACK_ABILITY_KIND,
        "REL": RELATION,
        "P": INSTRUCTION_FIELD,
        "COUNTER_ARG": COUNTER_ARGUMENT,
        "MANA_ARG": MANA_ARGUMENT,
        "ZONE_ARG": ZONE_ARGUMENT,
        "BRANCH_ARG": BRANCH_ARGUMENT,
        "MODIFIER_ARG": MODIFIER_ARGUMENT,
        "KEYWORD_ARG": KEYWORD_ARGUMENT,
        "EFFECT_AMOUNT": EFFECT_AMOUNT,
        "OP": OP,
        "COND": CONDITION,
        "PRED": PREDICATE,
        "PRED_QUAL": PREDICATE_QUALIFIER,
        "BIND": SOURCE_BINDING,
        "STATIC": STATIC_RULE,
        "LKI": SOURCE_FACT,
        "SOURCE_PROPERTY": SOURCE_PROPERTY,
        "CAST_ORIGIN": CAST_ORIGIN,
        "GROUP_CHOICE": GROUP_CHOICE_SCRATCH,
        "COPY_SNAPSHOT": SPELL_COPY_SNAPSHOT,
        "SNAP": SNAPSHOT,
        "CHOICE_KIND": CHOICE_KIND,
        "OBJECT_CHOICE_FILTER": OBJECT_CHOICE_FILTER,
        "ZONE_EVENT": {
            "TOKEN": ZONE_EVENT_TOKEN,
            "X": ZONE_EVENT_X,
            "BASIC_LAND_TYPES": ZONE_EVENT_BASIC_LAND_TYPES,
        },
        "CAST_EVENT": {
            "EQUIPMENT": CAST_EVENT_EQUIPMENT,
            "CONTROLLED_CREATURE_TARGET": CAST_EVENT_CONTROLLED_CREATURE_TARGET,
            "OPPONENT_OR_CREATURE_TARGET": CAST_EVENT_OPPONENT_OR_CREATURE_TARGET,
        },
        "CMD": COMMAND,
        "C": COMMAND_FIELD,
        "PASS_CMD": PASS_FIELD,
        "ORDER_CMD": ORDER_FIELD,
        "MOVE_CMD": MOVE_GROUP_FIELD,
        "PHASE_CMD": BEGIN_PHASE_FIELD,
        "DRIVE_CMD": DRIVE_TURN_FIELD,
        "TARGET_CMD": TARGET_FIELD,
        "DECL_CMD": DECLARATION_COMMAND_FIELD,
        "DAMAGE_CMD": DAMAGE_COMMAND_FIELD,
        "OBJECT_CHOICE_CMD": OBJECT_CHOICE_COMMAND,
        "RESOLUTION_CHOICE_CMD": RESOLUTION_CHOICE_COMMAND,
        "ANN_CMD": ANNOUNCE_COMMAND,
        "UNLESS_CMD": UNLESS_PAYMENT_COMMAND,
        "LOOK_CMD": LOOK_COMMAND,
        "SEL": SELECTION,
        "MV": MOVEMENT_FIELD,
        "D": DECLARATION_FIELD,
        "BD": BLOCK_DECLARATION_FIELD,
        "DA": DAMAGE_ASSIGNMENT_FIELD,
        "DEFENDER": DEFENDER,
        "ANN_KIND": ANNOUNCE_KIND,
        "ANN": ANNOUNCEMENT,
        "PAY": PAYMENT_SOURCE,
        "UNLESS_COST": UNLESS_COST,
        "MR": MANA_RESTRICTION,
        "RML": RESTRICTED_MANA,
        "RMS": RESTRICTED_SPEND,
        "ACTION_OBS": ACTION_OBSERVATION,
        "ACTION_OBSERVATION_KIND": ACTION_OBSERVATION_KIND,
        "OUTSIDE_PAIR_OBS": OUTSIDE_PAIR_OBSERVATION,
        "DRAW_OBS": DRAW_OBSERVATION,
        "SEARCH_OBS": SEARCH_OBSERVATION,
        "PM": PUBLIC_MOVE,
        "LOOK": LOOK,
        "LOOK_CHOICE": LOOK_CHOICE,
        "LS": LOOK_STATE,
        "LOBS": LOOK_OBSERVATION,
        "MO": MANA_OBSERVATION,
        "MO_KIND": MANA_OBSERVATION_KIND,
        "MO_REASON": MANA_OBSERVATION_REASON,
        "MPK": MANA_PHYSICAL_KIND,
        "ZD": ZONE_DURATION,
        "PP": PLAY_PERMISSION,
    }
    sizes = dict(
        OBJECT_WORDS=len(FIELDS),
        STAT_WORDS=len(STAT),
        COMBAT_WORDS=len(COMBAT),
        TURN_OBJECT_WORDS=len(TURN_OBJECT),
        EFFECT_WORDS=len(EFFECT),
        EFFECTS=EFFECTS,
        CARD_WORDS=len(CARD),
        ACTIVATION_WORDS=len(ACTIVATION),
        ACTION_COUNT=len(ACTION),
        SPELL_MODE_WORDS=len(SPELL_MODE),
        SEARCH_DEFINITION_WORDS=len(SEARCH_DEFINITION),
        KEYWORD_MASK=sum(KEYWORD.values()),
        PLAYER_COUNT=PLAYER_COUNT,
        MANA_TYPE_COUNT=MANA_TYPE_COUNT,
        MANA_WORDS=MANA_WORDS,
        HEADER_WORDS=len(H),
        EVENT_WORDS=len(E),
        EVENTS=EVENTS,
        SUB_WORDS=len(SUB),
        SUBSCRIPTIONS=SUBSCRIPTIONS,
        FRAME_WORDS=len(FRAME),
        QUEUE=QUEUE,
        TARGET_ROLES=TARGET_ROLES,
        PROGRAM_WORDS=PROGRAM_WORDS,
        SOURCE_FACT_WORDS=len(SOURCE_FACT),
        SOURCE_FACTS=SOURCE_FACTS,
        SOURCE_REQUIREMENT_WORDS=SOURCE_REQUIREMENT_WORDS,
        SOURCE_PROPERTIES=SOURCE_PROPERTIES,
        SPELL_COPY_SNAPSHOTS=SPELL_COPY_SNAPSHOTS,
        SPELL_COPY_SNAPSHOT_FRAME=SPELL_COPY_SNAPSHOT_FRAME,
        SPELL_COPY_SNAPSHOT_WORDS=SPELL_COPY_SNAPSHOT_WORDS,
        SNAPSHOT_WORDS=SNAPSHOT_WORDS,
        SNAPSHOT_OBJECT=SNAPSHOT_OBJECT,
        SNAPSHOT_STAT=SNAPSHOT_STAT,
        SNAPSHOT_COMBAT=SNAPSHOT_COMBAT,
        COMMAND_WORDS=COMMAND_WORDS,
        COMMANDS=COMMANDS,
        MOVE_WORDS=MOVE_WORDS,
        DECLARATIONS=DECLARATIONS,
        DECLARATION_WORDS=DECLARATION_WORDS,
        SELECTION_WORDS=len(SELECTION),
        ANNOUNCEMENT_WORDS=len(ANNOUNCEMENT),
        PAYMENT_SOURCE_WORDS=len(PAYMENT_SOURCE),
        RESTRICTED_MANA_LOTS=RESTRICTED_MANA_LOTS,
        RESTRICTED_LOT_WORDS=len(RESTRICTED_MANA),
        RESTRICTED_MANA_WORDS=RESTRICTED_MANA_LOTS * len(RESTRICTED_MANA),
        RESTRICTED_SPEND_WORDS=len(RESTRICTED_SPEND),
        TRACE_WORDS=TRACE_WORDS,
        TRACES=TRACES,
        ACTION_OBSERVATION_WORDS=len(ACTION_OBSERVATION),
        ACTION_OBSERVATIONS=ACTION_OBSERVATIONS,
        DRAW_OBSERVATION_WORDS=len(DRAW_OBSERVATION),
        DRAW_OBSERVATIONS=DRAW_OBSERVATIONS,
        SEARCH_OBSERVATION_WORDS=len(SEARCH_OBSERVATION),
        SEARCH_OBSERVATIONS=SEARCH_OBSERVATIONS,
        LIBRARY_SHUFFLE_CAPACITY=LIBRARY_SHUFFLE_CAPACITY,
        PUBLIC_MOVE_WORDS=len(PUBLIC_MOVE),
        PUBLIC_MOVE_OBSERVATIONS=PUBLIC_MOVE_OBSERVATIONS,
        LOOK_STATE_WORDS=len(LOOK_STATE),
        LOOK_OBSERVATION_WORDS=len(LOOK_OBSERVATION),
        LOOK_OBSERVATIONS=LOOK_OBSERVATIONS,
        MANA_OBSERVATION_WORDS=len(MANA_OBSERVATION),
        ZONE_DURATIONS=ZONE_DURATIONS,
        ZONE_DURATION_WORDS=len(ZONE_DURATION),
        ZONE_DURATION_HEADER=ZONE_DURATION_HEADER,
        PLAY_PERMISSIONS=PLAY_PERMISSIONS,
        PLAY_PERMISSION_WORDS=len(PLAY_PERMISSION),
        PLAY_PERMISSION_HEADER=PLAY_PERMISSION_HEADER,
    )
    lines = [
        f"#define {prefix}_{name.upper()} {value}"
        for prefix, table in groups.items()
        for name, value in table.items()
    ]
    lines.extend(f"#define {name} {value}" for name, value in sizes.items())
    return "\n".join(lines) + "\n" + policy_capacity_definitions()
