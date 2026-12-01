"""Bounded printed zero-mana ordinary activation proposals, admitted natively.

This scratch owns no gameplay state. It neither approximates legality nor admits
unpaid staged announcements. Live granted profiles use native applicability; additional costs remain omitted.
"""

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.announcement_query import query
from mtgai.rules.live_grants import emit as emit_live_grants

# Private transport layout; never a gameplay ABI or model operand.
LEASE = a.fields(
    "request",
    "steps",
    "actor",
    "count",
    "appended",
    "targeting",
    "selected",
    "target_request",
    "component_selected",
    "component_role",
    "admitting",
)
DOMAIN = a.fields("accepted", "incarnation")
SOURCE = a.fields("definition", "profile")
CONTEXT = a.fields("chosen_x", "component", "primary", "shape")
SHAPE = dict(pair=1, variable=2)


# Static proposal coverage, not legality: native preflight owns every restriction.
OMITTED_FIELDS = (
    "mana",
    "generic",
    "white",
    "blue",
    "black",
    "red",
    "green",
    "colorless",
    "hybrid_mask",
    "hybrid_count",
    "two_brid",
    "sacrifice",
    "selected_sacrifice_types",
    "selected_sacrifice_other",
    "selected_discard",
    "selected_tap_types",
    "selected_tap_count",
    "selected_other_graveyard_creature_exile",
    "target_counter_field",
    "target_counter_reduction",
    "granting_ability",
)


# Compact static constructor shape shared by zero and paid proposal pipelines.
# These pairs do not decide current gameplay legality or authorize a movement.
ORIGIN_DESTINATIONS = {
    "battlefield": (None, "graveyard", "exile"),
    "hand": ("graveyard", "exile"),
    "graveyard": (None, "exile"),
}


def origin_supported(row):
    origin = row[a.ACTIVATION["zone"]]
    destination = row[a.ACTIVATION["source_move_to"]]
    return any(
        origin == a.ZONE[zone]
        and any(
            destination < 0 if target is None else destination == a.ZONE[target]
            for target in destinations
        )
        for zone, destinations in ORIGIN_DESTINATIONS.items()
    )


def origin_coverage_source():
    branches = []
    for zone, destinations in ORIGIN_DESTINATIONS.items():
        moves = " || ".join(
            "(profile)[ACTIVATION_SOURCE_MOVE_TO] < 0"
            if target is None
            else f"(profile)[ACTIVATION_SOURCE_MOVE_TO] == Z_{target.upper()}"
            for target in destinations
        )
        branches.append(
            f"((profile)[ACTIVATION_ZONE] == Z_{zone.upper()} && ({moves}))"
        )
    zones = " || ".join(f"(zone) == Z_{zone.upper()}" for zone in ORIGIN_DESTINATIONS)
    return (
        "#define POLICY_ACTIVATION_ORIGIN_SUPPORTED(profile) ("
        + " || ".join(branches)
        + ")\n"
        + "#define POLICY_ACTIVATION_SOURCE_ZONE(zone) ("
        + zones
        + ")\n"
    )


def omitted_reasons(row):
    """CPU inventory of exactly the proposer domain; never used on the step path."""
    reasons = [name for name in OMITTED_FIELDS if row[a.ACTIVATION[name]]]
    if row[a.ACTIVATION["ability"]] <= 0:
        reasons.append("missing_ability")
    if not row[a.ACTIVATION["implemented"]]:
        reasons.append("unimplemented")
    if not origin_supported(row):
        reasons.append("unsupported_origin_shape")
    return reasons


def coverage_source():
    expression = " || ".join(
        f"(profile)[ACTIVATION_{name.upper()}]" for name in OMITTED_FIELDS
    )
    grant_expression = " || ".join(
        f"(profile)[ACTIVATION_{name.upper()}]"
        for name in OMITTED_FIELDS
        if name != "granting_ability"
    )
    fields = "\n".join(
        [f"#define PA_{name.upper()} {word}" for name, word in LEASE.items()]
        + [f"#define PA_SOURCE_{name.upper()} {word}" for name, word in SOURCE.items()]
        + [
            f"#define PA_CONTEXT_{name.upper()} {word}"
            for name, word in CONTEXT.items()
        ]
        + [f"#define PA_SHAPE_{name.upper()} {bit}" for name, bit in SHAPE.items()]
        + [
            f"#define PA_LEASE_WORDS {len(LEASE)}",
            f"#define PA_SOURCE_WORDS {len(SOURCE)}",
            f"#define PA_DOMAIN_WORDS {len(DOMAIN)}",
            *[
                f"#define PA_DOMAIN_{name.upper()} {word}"
                for name, word in DOMAIN.items()
            ],
        ]
    )
    return (
        "\n"
        + origin_coverage_source()
        + "#define POLICY_ACTIVATION_EXCLUDED(profile) ("
        + expression
        + ")\n"
        + "#define POLICY_LIVE_GRANT_EXCLUDED(profile) ("
        + grant_expression
        + ")\n"
        + "#define PA_DOMAIN_ROWS(slots) (((slots) + PLAYER_COUNT > POLICY_OFFERS) ? (slots) + PLAYER_COUNT : POLICY_OFFERS)\n"
        + fields
        + "\n"
    )


class ActivationInputs:
    def __init__(self, batch, module):
        self.batch, self.module = batch, module
        torch, device = batch.torch, batch.objects.device

        def tensor(shape, dtype=torch.int32, *, zero=False):
            factory = torch.zeros if zero else torch.empty
            return factory((batch.games, *shape), dtype=dtype, device=device)

        self.requests = tensor((p.OFFERS, len(a.ANNOUNCEMENT)), zero=True)
        self.players = tensor((p.OFFERS,))
        self.grant_requests = tensor((p.OFFERS, len(a.ANNOUNCEMENT)))
        self.grant_players = tensor((p.OFFERS,))
        self.grant_profiles = tensor((p.OFFERS, 3))
        self.staged = tensor((p.OFFERS,), torch.bool, zero=True)
        self.outcomes = tensor((p.OFFERS, 3))
        self.target_outcomes = tensor((max(p.OFFERS, batch.slots + 2), 3))
        self.domain = tensor((max(p.OFFERS, batch.slots + 2), len(DOMAIN)), zero=True)
        # Source definition and exact immutable catalog row, outside model operands.
        self.sources = tensor((p.OFFERS, len(SOURCE)))
        # Request, native boundary, actor, packed count and menu-added flag.
        self.lease = tensor((len(LEASE),), zero=True)

    def prepare(self, meta, offers):
        b = self.batch
        emit_live_grants(
            b, self.grant_requests, self.grant_players, out=self.grant_profiles
        )
        self.module.launch(
            "policy_activation_requests",
            [
                b.headers,
                b.objects,
                b.activations,
                len(b.activations),
                meta,
                self.requests,
                self.players,
                self.sources,
                self.lease,
                self.grant_requests,
                self.grant_profiles,
                b.games,
                b.slots,
            ],
            b.games,
        )
        query(
            b,
            self.requests,
            self.players,
            self.staged,
            out=self.outcomes,
            scan_targets=True,
            requested_source=(self.lease, LEASE["admitting"]),
        )
        self.refresh_targets(meta, offers)

    def refresh_targets(self, meta, offers):
        """Recheck the frozen native target domain before observing or selecting."""
        b = self.batch
        query(
            b,
            self.requests,
            self.players,
            self.staged,
            out=self.target_outcomes,
            selected_activation=(self.lease, LEASE["component_selected"]),
        )
        self.module.launch(
            "policy_activation_menu",
            [
                b.headers,
                b.objects,
                b.activations,
                len(b.activations),
                self.requests,
                self.sources,
                self.outcomes,
                self.target_outcomes,
                self.domain,
                self.lease,
                meta,
                offers,
                b.games,
                b.slots,
            ],
            b.games,
        )

    def memory_bytes(self):
        return sum(
            value.numel() * value.element_size()
            for value in vars(self).values()
            if isinstance(value, self.batch.torch.Tensor)
        )
