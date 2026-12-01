"""Sizes shared by the rules engine and the policy's model inputs."""

MODEL_TOKENS = 160
PHYSICAL_CAPACITY = 384
RECORD_WORDS = 4 * PHYSICAL_CAPACITY
CAST_TARGET_CAPACITY = PHYSICAL_CAPACITY + 2 + 64


def cuda_definitions():
    return "\n".join(
        (
            f"#define POLICY_MODEL_TOKENS {MODEL_TOKENS}",
            f"#define POLICY_PHYSICAL_SLOTS {PHYSICAL_CAPACITY}",
            f"#define POLICY_RECORD_WORDS {RECORD_WORDS}",
            f"#define POLICY_CAST_TARGETS {CAST_TARGET_CAPACITY}",
            "static_assert(POLICY_CAST_TARGETS == POLICY_PHYSICAL_SLOTS + PLAYER_COUNT"
            ' + QUEUE, "Review physical target domain");',
            "",
        )
    )


def contract():
    return dict(
        physical_slots=PHYSICAL_CAPACITY,
        model_tokens=MODEL_TOKENS,
        record_words=RECORD_WORDS,
        cast_target_domain=CAST_TARGET_CAPACITY,
    )
