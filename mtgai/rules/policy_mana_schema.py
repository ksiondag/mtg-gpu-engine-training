"""Frozen semantic sidecar layout for native-backed PAY/FLOAT constructors.

These are policy transport fields, never native rules or model dimensions.
Every named semantic tensor is reset and checkpointed together. Derived native
resource/matching scratch is deliberately outside this layout.
"""

from mtgai.rules.schema import fields

VERSION = 2
CHUNKS = 32
RESERVATIONS = 31
OFFERS = 256
CONTROL = fields(
    "frame",
    "actor",
    "source",
    "incarnation",
    "menu_request",
    "menu_steps",
    "menu_turn",
    "menu_step",
    "ledger_generation",
    "event_steps",
    "event_count",
    "event_cursor",
    "pending_kind",
    "pending_slot",
    "pending_incarnation",
    "pending_ability",
    "pending_color",
    "pending_restriction",
    "pending_original_ability",
    "pending_role",
    "pending_unit",
    "pending_amount",
    "pending_bonus",
    "pending_definition",
    "last_turn",
    "last_step",
    "known",
    "error",
    "next_order",
    "completion_request",
    "pending_frame",
    "pending_request",
)
RESERVATION = fields(
    "kind",
    "color",
    "chunk",
    "chunk_generation",
    "lot",
    "restriction",
    "source",
    "incarnation",
    "definition",
)
CHUNK = fields(
    "active",
    "generation",
    "owner",
    "source",
    "incarnation",
    "definition",
    "native_ability",
    "original_ability",
    "color",
    "restriction",
    "amount",
    "reserved",
    "order",
    "role",
    "physical_kind",
    "printed_definition",
)
DOMAIN = fields(
    "family",
    "source",
    "operand",
    "native_ability",
    "source_incarnation",
    "definition",
    "color",
    "unit",
    "chunk",
    "chunk_generation",
    "lot",
    "restriction",
    "ledger_generation",
    "original_ability",
    "role",
    "amount",
    "bonus",
    "route",
)
KIND = dict(NONE=0, ORDINARY=1, TRACKED=2, DIRECT=3, FLOAT=4, COMPLETE=5, CONVOKE=6)
ROLE = dict(UNAVAILABLE=0, DIRECT=1, FLOAT=2, EMRAKUL=3)
ERROR = dict(NONE=0, UNKNOWN=1, CAPACITY=2, STALE=3, EVENT=4, POOL=5)


def semantic_shapes():
    return dict(
        control=(len(CONTROL),),
        reservations=(RESERVATIONS, len(RESERVATION)),
        chunks=(CHUNKS, len(CHUNK)),
        domain=(OFFERS, len(DOMAIN)),
    )


def cuda_definitions():
    groups = (
        ("MC", CONTROL),
        ("MR", RESERVATION),
        ("MK", CHUNK),
        ("MD", DOMAIN),
        ("MANA_KIND", KIND),
        ("MANA_ROLE", ROLE),
        ("MANA_ERROR", ERROR),
    )
    lines = [
        f"#define {prefix}_{name.upper()} {index}"
        for prefix, values in groups
        for name, index in values.items()
    ]
    lines.extend(
        (
            f"#define POLICY_MANA_VERSION {VERSION}",
            f"#define MC_WORDS {len(CONTROL)}",
            f"#define MR_WORDS {len(RESERVATION)}",
            f"#define MK_WORDS {len(CHUNK)}",
            f"#define MD_WORDS {len(DOMAIN)}",
            f"#define POLICY_MANA_CHUNKS {CHUNKS}",
        )
    )
    return "\n".join(lines) + "\n"
