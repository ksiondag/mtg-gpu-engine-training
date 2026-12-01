"""Native policy transport operands; printed IDs and slot handles are distinct.

The family/mode/phase values preserve the retained learner vocabulary. This is a
partial bridge: no declaration of full learner ABI compatibility is made here.
"""

from mtgai.rules import schema as a
from mtgai.rules.layout import fields
from mtgai.rules.policy_capacity import (
    CAST_TARGET_CAPACITY,
    MODEL_TOKENS,
    PHYSICAL_CAPACITY,
    RECORD_WORDS,
)

# Re-exported for the policy modules.
__all__ = ["CAST_TARGET_CAPACITY", "RECORD_WORDS"]

# Name used by model-side callers; never a physical slot bound.
CAPACITY = MODEL_TOKENS
OFFERS = 256
COST_UNITS = 31
META = fields(
    "mode",
    "actor",
    "offer_count",
    "kind",
    "cursor",
    "count",
    "request",
    "decision_id",
    "semantic_decisions",
    "components",
    "status",
    "error",
    "turn",
    "step",
    "boundary_steps",
)
FAMILY = dict(
    PASS=1,
    ORDER=3,
    TARGET=4,
    SELECT=5,
    DECLINE=6,
    LAND=7,
    DAMAGE=8,
    CONFIRM=12,
    START=20,
    MULLIGAN=21,
    KEEP=22,
    BOTTOM=23,
    COLOR=25,
    BEHOLD=26,
    DISCARD=28,
    CAST=29,
    PAY=30,
    TOP=32,
    GRAVE=33,
    ACTIVATE=34,
    MODE=35,
    FLOAT=37,
    CONVOKE=39,
    PAY_EXTRA=42,
    SKIP=200,
    ASSIGN=201,
    COMMIT=202,
)
MODE = dict(
    WARD_DISCARD=54,
    WARD_SACRIFICE=83,
    COUNTER_PAY=29,
    OPTIONAL_PAY=38,
    BASE=0,
    PRIORITY=1,
    ORDER=2,
    TARGET=3,
    ATTACKERS=5,
    BLOCKERS=6,
    TERMINAL=8,
    ERROR=9,
    OPENING=10,
    COLOR=11,
    BEHOLD=12,
    ENTRY_COPY=73,
    LINKED_AURA_RETURN=80,
    RETURN_LAND_BEHOLD=81,
    RETURN_GRAVE_AURA=84,
    DISCARD=14,
    CASTING=15,
    CAST_TARGET=17,
    CAST_MODE=28,
    CAST_X=55,
    ADDITIONAL_COST=58,
    OR_COST_CHOOSE=59,
    OR_COST_SACRIFICE=60,
    FLASHBACK_DISCARD=64,
    HYBRID_CHOOSE=65,
    SPELL_COST=205,
    EFFECT_DISCARD=18,
    REVEAL_DISCARD=23,
    EMPOWER=19,
    SURVEIL=21,
    ACTIVATING=24,
    ACTIVATION_TARGET=52,
    LOYALTY_X=82,
    ACTIVATION_DISCARD=57,
    ACTIVATION_COST_TARGET=61,
    ACTIVATION_COST=62,
    ACTIVATION_COST_PAYMENT=63,
    BASIC_SEARCH=25,
    TRIGGER_MODE=26,
    TRIGGER_TARGET=27,
    COPY_TARGET=53,
    RESOLUTION_CAST=70,
    RESOLUTION_COPY_CAST=68,
    MILL_PICK=31,
    OPTIONAL_SEARCH=41,
    LIBRARY_SEARCH=40,
    GROUPED_SEARCH=37,
    OPTIONAL_COUNTER=43,
    REMOVE_COUNTERS=44,
    SACRIFICE=45,
    TRIGGER_ORDER=33,
    DAMAGE=56,
    LEGEND_KEEP=66,
    PLAYER_MAY_WHEEL=76,
    PROLIFERATE=77,
    CHOOSE_TYPE=48,
    OUTSIDE_PAIR=49,
    OUTSIDE_PICK=50,
    CHOOSE_SUBJECT_KEYWORD=51,
    MANA_COLOR=203,
    LIFE_PAYMENT=78,
    LIBRARY_PLACE=42,
    NAMED_GRAVEYARD_COST=204,
)
PHASE = dict(
    FIRST_MAIN=0,
    SECOND_MAIN=1,
    POST_ATTACKERS=2,
    COMBAT_DAMAGE=3,
    BEGIN_COMBAT=4,
    DECLARE_ATTACKERS=5,
    DECLARE_BLOCKERS=6,
    POST_BLOCKERS=7,
    END_COMBAT=8,
    UPKEEP=9,
    END=10,
    CLEANUP=11,
    DRAW=12,
    FIRST_STRIKE_DAMAGE=13,
)

# Per-game payment constructor prefix; no gameplay header or model dimension change.
CAST = fields(
    "frame",
    "source",
    "source_incarnation",
    "targeting",
    "paid",
    "count",
    "dirty",
    "menu_request",
    "menu_steps",
    *("spend" + str(n) for n in range(6)),
    *("mask" + str(n) for n in range(COST_UNITS)),
    "kind",
    "definition",
    "ability",
    "profile",
    "actor",
    "expected_frame",
    "offer_count",
    *("invoice" + str(n) for n in range(9)),
    *("pool" + str(n) for n in range(6)),
    "selected_request",
    "sacrifice_slot",
    "sacrifice_incarnation",
    "discard_slot",
    "discard_incarnation",
    "target_slot",
    "target_incarnation",
    "tap_first_slot",
    "tap_first_incarnation",
    "tap_first_definition",
    "cost_stage",
    "cost_request",
)

# Frozen shared cast/paid-activation proposal domain; never model operands.
ANNOUNCEMENT_BINDING = fields("definition", "profile", "admitted")
ANNOUNCEMENT_LEASE = fields("request", "steps", "actor", "prepared", "count")
PAYMENT_DOMAIN = fields("source", "incarnation", "definition", "ability", "operand")
PARTICIPANT_DOMAIN = fields("accepted", "incarnation", "definition")

# Transient PolicyDamageInfo in policy_damage_info.cuh; not a gameplay layout.
DAMAGE_INFO = fields(
    "source",
    "incarnation",
    "first",
    "first_incarnation",
    "second",
    "second_incarnation",
    "total",
    "request",
    "error",
)

# Conditional atomic surveil prefix, stored in the existing records arena.
LOOK_KIND = 3
LOOK_VARIANTS = 5
LOOK_PREFIX = fields(
    "source",
    "source_incarnation",
    "instance",
    "player",
    "kind",
    "amount",
    "first",
    "first_incarnation",
    "second",
    "second_incarnation",
    "first_destination",
    "second_destination",
)

# Disjoint phase view of existing CAST words, valid only when targeting==1 and
# kind==CAST. Announcement payment preparation overwrites both on native BEGIN.
CAST_TARGET_STATE = dict(role=CAST["count"], frozen_roles=CAST["paid"])

# Retained selected-modal target context in the existing records prefix.
# Valid only for CAST_TARGET; current singleton cursor is printed mode bit+1.
CAST_TARGET_CONTEXT = fields("selected_modes", "cursor")

# Exact current effect-discard request lease, in the existing records arena.
DISCARD_LEASE = fields(
    "request",
    "frame",
    "player",
    "kind",
    "subject",
    "subject_incarnation",
    "pc",
    "source",
    "incarnation",
    "controller",
    "owner",
    "group_first",
    "group_first_incarnation",
    "remaining",
    "prior_count",
    "prior_nonland",
)

# Current as-enters/SBA envelope; native legend options follow this prefix.
# Storage reuses the records arena, and never changes gameplay state layouts.
ENTRY_LEGEND_LEASE = fields(
    "request",
    "frame",
    "player",
    "kind",
    "subject",
    "subject_incarnation",
    "pc",
    "filter",
    "definition",
    "answer",
    "entry_announcement",
    "legend_sba_active",
    "source",
    "incarnation",
    "controller",
)

# Conditional simultaneous damage constructor, private records only. Version 2 is
# explicitly a new projection contract; kind 0/two-recipient output is unchanged.
DAMAGE_KIND = 4
DAMAGE_PROJECTION_VERSION = 2
DAMAGE_SEARCH_QUANTUM = 64
DAMAGE_SEARCH_STATUS = dict(EMPTY=0, PENDING=1, READY=2)
DAMAGE_QUERY_PENDING = -3
DAMAGE_PACKET_FIELDS = (
    "kind",
    "subject",
    "incarnation",
    "recipient",
    "recipient_incarnation",
    "player",
    "amount",
)
DAMAGE_PREFIX = fields(
    "request",
    "actor",
    "source",
    "incarnation",
    "total",
    "packet_count",
    "count",
    "cursor",
    "reserved",
    "steps",
    "turn",
    "step",
    *("packet_" + str(n) for n in range(a.EVENTS)),
    *("amount_" + str(n) for n in range(a.DECLARATIONS)),
    *("envelope_" + str(n) for n in range(a.EVENTS * len(DAMAGE_PACKET_FIELDS))),
    "search_status",
    "search_prefix_cursor",
    "search_amount",
    "search_depth",
    "search_entering",
    *("search_assign_" + str(n) for n in range(a.DECLARATIONS)),
    *("search_next_" + str(n) for n in range(a.DECLARATIONS)),
    *("search_legal_" + str(n) for n in range(8)),
)


def damage_definitions():
    """One named schema consumed by both independently compiled CUDA modules."""
    return (
        "\n".join(
            [
                f"#define DP_{name.upper()} {value}"
                for name, value in DAMAGE_PREFIX.items()
            ]
            + [
                f"#define DP_PACKET_{name.upper()} {value}"
                for value, name in enumerate(DAMAGE_PACKET_FIELDS)
            ]
            + [
                f"#define POLICY_DAMAGE_KIND {DAMAGE_KIND}",
                f"#define POLICY_DAMAGE_VERSION {DAMAGE_PROJECTION_VERSION}",
                f"#define DP_WORDS {len(DAMAGE_PREFIX)}",
                f"#define DP_SEARCH_QUANTUM {DAMAGE_SEARCH_QUANTUM}",
                f"#define DP_QUERY_PENDING {DAMAGE_QUERY_PENDING}",
                *[
                    f"#define DP_SEARCH_{name} {value}"
                    for name, value in DAMAGE_SEARCH_STATUS.items()
                ],
                f"#define DP_META_WORDS {len(META)}",
                f"#define DP_MODE_DAMAGE {MODE['DAMAGE']}",
                *[
                    f"#define DP_META_{name.upper()} {META[name]}"
                    for name in ("mode", "status", "boundary_steps")
                ],
                f"#define DP_PACKET_WORDS {len(DAMAGE_PACKET_FIELDS)}",
                "#define DP_PACKET_FIELDS {"
                + ", ".join("E_" + name.upper() for name in DAMAGE_PACKET_FIELDS)
                + "}",
            ]
        )
        + "\n"
    )


# Exact native OBJECT/MAY envelope. Full retained native frame and then the
# certified object lifetimes follow this prefix in the private records arena.
# No gameplay ABI, model dimension or production state allocation changes.
RESOLUTION_LEASE = fields(
    "request",
    "frame",
    "player",
    "kind",
    "subject",
    "subject_incarnation",
    "pc",
    "filter",
    "definition",
    "answer",
    "slot",
    "incarnation",
    "value",
    "active",
    "stack_count",
    "milled_frame",
    "milled_pc",
    "accept_family",
    "extra12",
    "extra13",
)

# Native single-card searches reuse the OBJECT envelope/frame/options lease. The
# complete own-library domain follows: both eligible and ineligible cards must
# retain their membership and printing throughout one borrowed policy request.
# Keep the existing BASIC_SEARCH_LEASE name/offsets for prior diagnostic readers.
BASIC_SEARCH_LEASE = dict(
    options=len(RESOLUTION_LEASE) + len(a.FRAME),
    library_lifetimes=len(RESOLUTION_LEASE) + len(a.FRAME) + PHYSICAL_CAPACITY,
    library_definitions=len(RESOLUTION_LEASE) + len(a.FRAME) + 2 * PHYSICAL_CAPACITY,
    words=len(RESOLUTION_LEASE) + len(a.FRAME) + 3 * PHYSICAL_CAPACITY,
)

# The native copy service publishes boolean target options and negative stack
# ability instances. Retain both frames, the entire domain and physical leases.
# All offsets use fixed policy capacity, independent of the batch slot count.
COPY_TARGET_LEASE = dict(
    copy_frame=len(RESOLUTION_LEASE) + len(a.FRAME),
    options=len(RESOLUTION_LEASE) + 2 * len(a.FRAME),
    lifetimes=len(RESOLUTION_LEASE) + 2 * len(a.FRAME) + PHYSICAL_CAPACITY,
    stack=len(RESOLUTION_LEASE) + 2 * len(a.FRAME) + 2 * PHYSICAL_CAPACITY,
    words=len(RESOLUTION_LEASE)
    + 2 * len(a.FRAME)
    + 2 * PHYSICAL_CAPACITY
    + 2 * a.QUEUE,
)

# Native query contract for pending scalar answers, six derived words/game.
# The native integration owner supplies rules_policy_scalar_query; only that
# service certifies a mask. No policy-side printed rule/domain inference.
SCALAR_DOMAIN = fields("kind", "error", "mask", "amount", "restriction", "red_bonus")
# Tagged GROUPED_DISCARD view of the same six derived words. The full resolving
# frame is copied after DISCARD_LEASE in records, including its first incarnation.
GROUPED_DISCARD_DOMAIN = dict(
    kind=SCALAR_DOMAIN["kind"],
    error=SCALAR_DOMAIN["error"],
    remaining=SCALAR_DOMAIN["mask"],
    prior_count=SCALAR_DOMAIN["amount"],
    prior_nonland=SCALAR_DOMAIN["restriction"],
    first=SCALAR_DOMAIN["red_bonus"],
)
SCALAR_PROJECTION_VERSION = 2
# Encoding only: the keyword order the model was trained with. Native validators
# certify legality using their own bits; native handles never use these values.
# OPTIONAL_LIFE_PAYMENT uses mask1 as interval tag and amount as inclusive max.
# LIBRARY_PLACEMENT uses mask bits TOP0/BOTTOM1; other domain words remain0.
SCALAR_KEYWORD_OPERANDS = dict(TRAMPLE=512, DEATHTOUCH=1024, HEXPROOF=2048, HASTE=64)
SCALAR_LEASE = fields(
    "request",
    "frame",
    "player",
    "kind",
    "subject",
    "subject_incarnation",
    "pc",
    "filter",
    "definition",
    "answer",
    "slot",
    "incarnation",
    "value",
    "active",
    "stack_count",
    "announcement_frame",
    "mana_ability",
)


# COUNTER_REMOVAL uses words2..5 as an unsigned120-bit candidate membership map.
# A single selected-prefix word follows the existing scalar lease in records;
# it is already covered by checkpoint/reset and adds no allocation.
COUNTER_PREFIX_OFFSET = (
    len(SCALAR_LEASE) + len(a.FRAME) + len(a.FIELDS) + len(SCALAR_DOMAIN)
)


# Tam's repeated subset choice. These words reuse existing records only while
# mode77 owns the row; three slot banks retain option/lifetime/definition facts.
PROLIFERATE_DOMAIN = fields(
    "kind",
    "error",
    "eligible_players",
    "remaining",
    "selected_permanents",
    "selected_players",
)
PROLIFERATE_LEASE = fields(
    "request", "frame", "player", "pc", "source", "incarnation", "initial_total"
)
PROLIFERATE_RECORDS = dict(
    frame=len(PROLIFERATE_LEASE),
    domain=len(PROLIFERATE_LEASE) + len(a.FRAME),
    players=len(PROLIFERATE_LEASE) + len(a.FRAME) + len(SCALAR_DOMAIN),
    options=len(PROLIFERATE_LEASE)
    + len(a.FRAME)
    + len(SCALAR_DOMAIN)
    + len(a.PLAYER_COUNTER) * a.PLAYER_COUNT,
)
PROLIFERATE_RECORDS["lifetimes"] = PROLIFERATE_RECORDS["options"] + PHYSICAL_CAPACITY
PROLIFERATE_RECORDS["definitions"] = (
    PROLIFERATE_RECORDS["lifetimes"] + PHYSICAL_CAPACITY
)
PROLIFERATE_RECORDS["words"] = PROLIFERATE_RECORDS["definitions"] + PHYSICAL_CAPACITY


def scalar_definitions():
    """Named native query output ABI, shared by rule and policy compilation."""
    from mtgai.rules.counter_selection import cuda_removal_codes

    return cuda_removal_codes() + "\n".join(
        [
            f"#define SCALAR_DOMAIN_{name.upper()} {value}"
            for name, value in SCALAR_DOMAIN.items()
        ]
        + [
            f"#define OUTSIDE_DOMAIN_{name.upper()} {value}"
            for name, value in OUTSIDE_DOMAIN.items()
        ]
        + [f"#define SCALAR_DOMAIN_WORDS {len(SCALAR_DOMAIN)}", ""]
    )


# Kindred query scratch is global, derived per request: never a per-thread matrix.
TYPE_QUERY = fields("kind", "error", "count", "quotient")
TYPE_QUERY_BLOCKS = dict(
    representatives=4,
    classes=4 + a.CREATURE_TYPE_ID["COUNT"],
    membership=4 + 2 * a.CREATURE_TYPE_ID["COUNT"],
)
TYPE_QUERY_BLOCKS["words"] = TYPE_QUERY_BLOCKS["membership"] + a.CREATURE_TYPE_ID[
    "COUNT"
] * ((PHYSICAL_CAPACITY + 31) // 32)
TYPE_LEASE = fields(
    "request", "frame", "player", "pc", "quotient", "count", "stage", "bank"
)
TYPE_RECORDS = dict(
    frame=len(TYPE_LEASE), representatives=len(TYPE_LEASE) + len(a.FRAME)
)
TYPE_RECORDS["words"] = TYPE_RECORDS["representatives"] + a.CREATURE_TYPE_ID["COUNT"]


def type_query_definitions():
    return f"#define TYPE_QUERY_SLOTS {PHYSICAL_CAPACITY}\n" + "\n".join(
        [
            f"#define TYPE_QUERY_{name.upper()} {value}"
            for name, value in TYPE_QUERY.items()
        ]
        + [
            f"#define TYPE_QUERY_{name.upper()} {value}"
            for name, value in TYPE_QUERY_BLOCKS.items()
        ]
        + [""]
    )


ENTRY_ANSWER_ROW = 1

# Derived native pre-entry witness domain. Slot0 certifies the decline branch.
ENTRY_DOMAIN = fields(
    "kind", "error", "source_definition", "source_controller", "subtype", "decline"
)
ENTRY_WITNESS = fields("accepted", "incarnation", "definition")
ENTRY_CHOICE_LEASE = fields(
    "request",
    "frame",
    "player",
    "kind",
    "subject",
    "subject_incarnation",
    "pc",
    "filter",
    "definition",
    "answer",
    "slot",
    "incarnation",
    "entry_announcement",
    "stack_count",
    "source_zone",
    "source_controller",
    "source_definition",
    "mode",
)


def entry_definitions():
    return (
        "\n".join(
            [
                f"#define EB_{name.upper()} {value}"
                for name, value in ENTRY_DOMAIN.items()
            ]
            + [
                f"#define EW_{name.upper()} {value}"
                for name, value in ENTRY_WITNESS.items()
            ]
            + [
                f"#define EB_WORDS {len(ENTRY_DOMAIN)}",
                f"#define EW_WORDS {len(ENTRY_WITNESS)}",
                f"#define POLICY_ENTRY_ANSWER_ROW {ENTRY_ANSWER_ROW}",
                "#define EC_CONTEXT (EC_WORDS + FRAME_WORDS + EB_WORDS + POLICY_PHYSICAL_SLOTS * EW_WORDS)",
                "#define EC_OBJECT EC_CONTEXT",
                "#define EC_TURN (EC_OBJECT + OBJECT_WORDS)",
                "#define EC_DURATION (EC_TURN + TURN_OBJECT_WORDS)",
                "#define EC_DURATION_INDEX (EC_DURATION + ZONE_DURATION_WORDS)",
                "#define EC_END (EC_DURATION_INDEX + 1)",
            ]
        )
        + "\n"
    )


# Outside query aliases the existing derived six-word scalar row. MAY mask bits
# encode NO/YES; PAIR/PICK mask carries exact eligible option count.
OUTSIDE_DOMAIN = fields("kind", "error", "mask", "owner", "first", "first_incarnation")
OUTSIDE_RECORDS = dict(
    frame=len(SCALAR_LEASE),
    source=len(SCALAR_LEASE) + len(a.FRAME),
    domain=len(SCALAR_LEASE) + len(a.FRAME) + len(a.FIELDS),
)
OUTSIDE_RECORDS["options"] = OUTSIDE_RECORDS["domain"] + len(OUTSIDE_DOMAIN)
OUTSIDE_RECORDS["lifetimes"] = OUTSIDE_RECORDS["options"] + PHYSICAL_CAPACITY
OUTSIDE_RECORDS["definitions"] = OUTSIDE_RECORDS["lifetimes"] + PHYSICAL_CAPACITY
OUTSIDE_RECORDS["format"] = OUTSIDE_RECORDS["definitions"] + PHYSICAL_CAPACITY
OUTSIDE_RECORDS["complete"] = OUTSIDE_RECORDS["format"] + 1
OUTSIDE_RECORDS["words"] = OUTSIDE_RECORDS["complete"] + 1

# Explicit private CAST source binding, distinct from printed activation rows.
RESOLUTION_CAST_PROFILE = -2
GRAVEYARD_CAST_PROFILE = -3
EXILE_CAST_PROFILE = -4
RESOLUTION_CAST_HEADERS = (
    "choice_request",
    "choice_frame",
    "choice_player",
    "choice_kind",
    "choice_subject",
    "choice_subject_incarnation",
    "choice_answer",
    "choice_slot",
    "choice_incarnation",
    "choice_filter",
    "choice_definition",
    "pc",
    "steps",
    "turn",
    "turn_step",
    "stack_count",
    "value",
    "active",
    "card_copy_frame",
    "card_copy_budget",
    *(
        f"card_copy_{index}_{field}"
        for index in range(8)
        for field in ("slot", "incarnation")
    ),
)
RESOLUTION_CAST_RECORDS = dict(
    base=512,
    headers=len(RESOLUTION_CAST_HEADERS),
    frame=512 + len(RESOLUTION_CAST_HEADERS),
    words=len(RESOLUTION_CAST_HEADERS) + len(a.FRAME),
)
