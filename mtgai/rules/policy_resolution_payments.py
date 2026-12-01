"""Generic resolution payment prefixes, backed by the actual native consumer.

Model modes 29/38 and unit PAY/color operands are preserved for pool and
single-profile direct payments. Inline multi-mana plan production is a new
constructor grammar: all native mutation occurs on the final actual command.
"""

from types import SimpleNamespace

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.resolution_payments import (
    NONMANA_PREFIX,
    WORDS,
    nonmana_options,
    preflight,
    query_capacity,
    resources,
)

KIND = 5
NONMANA_CHOICE = dict(family=0, source=1, operand=2, native_option=3)
CHOICE = a.fields(
    "family", "source", "operand", "route", "provider", "color", "bonus", "available"
)
FRAME = WORDS + 4
RELATED = FRAME + len(a.FRAME)
UNITS = RELATED + len(a.FRAME)
SOURCES = UNITS + p.COST_UNITS * 4
END = SOURCES + p.COST_UNITS * len(a.PAYMENT_SOURCE)

RECORDS = dict(
    paid=WORDS,
    pending=WORDS + 1,
    initialized=WORDS + 2,
    ledger_generation=WORDS + 3,
    frame=FRAME,
    related=RELATED,
    units=UNITS,
    sources=SOURCES,
)


def definitions():
    return "\n".join(
        (
            f"#define POLICY_PAYMENT_KIND {KIND}",
            f"#define RP_FRAME {FRAME}",
            f"#define RP_RELATED {RELATED}",
            f"#define RP_UNITS {UNITS}",
            f"#define RP_SOURCES {SOURCES}",
            f"#define RP_DOMAIN_WORDS {WORDS}",
            f"#define RP_PAID {WORDS}",
            f"#define RP_PENDING {WORDS + 1}",
            f"#define RP_INITIALIZED {WORDS + 2}",
            f"#define RP_GENERATION {WORDS + 3}",
            f'static_assert({END} <= POLICY_RECORD_WORDS, "Resolution prefix fits existing records");',
            "",
        )
    )


def reserve_payment_inputs(batch):
    """Keep the existing native input table uniform across bridge/bank roots."""
    if batch.payment_capacity < p.COST_UNITS:
        original = batch.payments
        batch.payments = original.new_zeros(
            (batch.games, p.COST_UNITS, len(a.PAYMENT_SOURCE))
        )
        batch.payments[:, : batch.payment_capacity].copy_(original)
        batch.payment_capacity = p.COST_UNITS

    if batch.restricted_spend_capacity < a.RESTRICTED_MANA_LOTS:
        original = batch.restricted_spends
        batch.restricted_spends = original.new_zeros(
            (batch.games, a.RESTRICTED_MANA_LOTS, len(a.RESTRICTED_SPEND))
        )
        batch.restricted_spends[:, : batch.restricted_spend_capacity].copy_(original)
        batch.restricted_spend_capacity = a.RESTRICTED_MANA_LOTS


class ResolutionPayments:
    def __init__(self, batch, module, mana):
        self.batch, self.module, self.mana = batch, module, mana
        reserve_payment_inputs(batch)
        torch, device = batch.torch, batch.objects.device

        def tensor(*shape, dtype=torch.int32):
            return torch.empty((batch.games, *shape), dtype=dtype, device=device)

        # Only this typed consumer's derived views are allocated. Matching and
        # assignment materialization remain the maintained shared device bodies.
        capacity = batch.slots * 6
        query_rows = query_capacity(batch.slots)
        self.bank = SimpleNamespace(
            capacity=capacity,
            query_rows=query_rows,
            source_requests=tensor(capacity, len(a.ANNOUNCEMENT)),
            source_players=tensor(capacity),
            source_outcomes=tensor(capacity, 3),
            source_facts=tensor(capacity, 5),
            witnesses=tensor(query_rows, len(a.ANNOUNCEMENT)),
            payments=tensor(query_rows * p.COST_UNITS, len(a.PAYMENT_SOURCE)),
            restricted_spends=tensor(
                query_rows * a.RESTRICTED_MANA_LOTS, len(a.RESTRICTED_SPEND)
            ),
            native_outcomes=tensor(query_rows, 3),
        )
        self.prefix = tensor(len(NONMANA_PREFIX))
        self.guard = SimpleNamespace(
            requests=tensor(1, len(a.ANNOUNCEMENT)),
            players=tensor(1),
            commands=tensor(1, a.COMMAND_WORDS),
            outcomes=tensor(1, 3),
            payments=tensor(31, len(a.PAYMENT_SOURCE)),
        )
        self.domain = tensor(WORDS)
        self.commands = tensor(query_rows, a.COMMAND_WORDS)
        self.players = tensor(query_rows)
        self.choices = tensor(p.OFFERS, 8)
        self.counts = tensor(1)
        self.allowed = tensor(self.bank.capacity, dtype=torch.int8)
        self.ordinary_active = tensor(dtype=torch.bool)

    def prepare(self, meta, records, offers):
        b, r = self.batch, self.bank
        resources(
            b,
            r.source_requests,
            r.source_players,
            r.source_outcomes,
            r.source_facts,
            self.domain,
        )
        self.module.launch(
            "policy_resolution_payment_candidates",
            [
                b.headers,
                b.objects,
                b.stack,
                self.domain,
                r.source_requests,
                r.source_outcomes,
                r.source_facts,
                r.capacity,
                self.mana.control,
                self.mana.chunks,
                self.mana.reservations,
                records,
                meta,
                r.witnesses,
                r.payments,
                r.restricted_spends,
                self.commands,
                self.players,
                self.choices,
                self.counts,
                self.allowed,
                b.games,
                b.slots,
                32768,
                r.query_rows,
            ],
            b.games,
        )
        self.refresh()
        self.module.launch(
            "policy_resolution_nonmana_prepare",
            [b.headers, b.stack, self.domain, records, meta, self.prefix, b.games],
            b.games,
        )
        nonmana_options(
            b,
            r.witnesses,
            self.players,
            self.commands,
            r.native_outcomes,
            r.payments,
            self.prefix,
        )
        self.module.launch(
            "policy_resolution_nonmana_menu",
            [
                b.headers,
                b.objects,
                records,
                meta,
                offers,
                self.choices,
                self.counts,
                r.native_outcomes,
                b.games,
                b.slots,
                r.query_rows,
            ],
            b.games,
        )
        self.module.launch(
            "policy_resolution_payment_menu",
            [
                b.headers,
                records,
                meta,
                offers,
                self.choices,
                self.counts,
                r.native_outcomes,
                b.games,
                r.query_rows,
            ],
            b.games,
        )

    def refresh(self):
        preflight(
            self.batch,
            self.bank.witnesses,
            self.players,
            self.commands,
            self.bank.native_outcomes,
            self.bank.payments,
            restricted_spends=self.bank.restricted_spends,
        )

    def select(self, selected, active, frame, meta, records):
        g = self.guard
        nonmana_options(
            self.batch,
            g.requests,
            g.players,
            g.commands,
            g.outcomes,
            g.payments,
            self.prefix,
        )
        self.module.launch(
            "policy_resolution_nonmana_guard",
            [self.batch.headers, g.outcomes, active, meta, self.batch.games],
            self.batch.games,
        )
        self.refresh()
        b, r = self.batch, self.bank
        self.module.launch(
            "policy_resolution_payment_select",
            [
                b.headers,
                b.objects,
                b.stack,
                records,
                meta,
                frame["handles"],
                frame["candidate_mask"],
                selected,
                active,
                self.choices,
                self.counts,
                r.native_outcomes,
                r.witnesses,
                r.payments,
                r.restricted_spends,
                self.commands,
                r.source_requests,
                r.source_facts,
                r.capacity,
                self.mana.control,
                self.mana.chunks,
                self.mana.reservations,
                b.announcements,
                b.announcement_capacity,
                b.payments,
                b.payment_capacity,
                b.restricted_spends,
                b.restricted_spend_capacity,
                b.commands,
                self.ordinary_active,
                b.games,
                b.slots,
                r.query_rows,
            ],
            b.games,
        )
        return self.ordinary_active

    def after_advance(self, active, records):
        b = self.batch
        self.module.launch(
            "policy_resolution_payment_observe",
            [
                b.headers,
                records,
                self.mana.observations,
                self.mana.control,
                self.mana.chunks,
                self.mana.reservations,
                active,
                self.ordinary_active,
                b.games,
                self.mana.observation_capacity,
            ],
            b.games,
        )
        return self.ordinary_active

    def memory_bytes(self):
        return sum(
            value.numel() * value.element_size()
            for owner in (self, self.bank, self.guard)
            for value in vars(owner).values()
            if isinstance(value, self.batch.torch.Tensor)
        )
