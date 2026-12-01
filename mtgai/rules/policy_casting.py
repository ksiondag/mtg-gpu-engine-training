"""Shared GPU spell/printed activation admission and bounded payment prefixes.

Witnesses certify admission; targets and payments are chosen independently.
Untargeted modal declarations and printed X share the native invoice/payment path;
advanced target/cost/origin profiles remain explicit coverage limits.
"""

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.announcement_query import (
    CAST_TARGET_CAPACITY,
    CAST_TARGET_SELECTOR,
    INVOICE,
    MANA,
    query,
)
from mtgai.rules.policy_activation import DOMAIN
from mtgai.rules.policy_resolution_funding import ResolutionFunding
from mtgai.rules.policy_spell_cost_options import SpellCostOptionsInputs
from mtgai.rules.policy_spell_costs import SpellCostInputs
from mtgai.rules.policy_spell_x import SpellXInputs

FIXED_MANA_FIELDS = ("generic", "white", "blue", "black", "red", "green", "colorless")
PAID_COST_FIELDS = (
    *FIXED_MANA_FIELDS,
    "hybrid_mask",
    "hybrid_count",
    "target_counter_field",
    "target_counter_reduction",
)
PAID_EXTRA_OMISSIONS = ("loyalty",)
SELECTED_COST_FIELDS = (
    "selected_sacrifice_types",
    "selected_sacrifice_other",
    "selected_discard",
    "selected_other_graveyard_creature_exile",
    "selected_tap_types",
    "selected_tap_count",
)


def paid_coverage_source():
    from mtgai.rules.policy_activation import OMITTED_FIELDS

    excluded = tuple(
        name
        for name in OMITTED_FIELDS
        if name not in (*PAID_COST_FIELDS, *SELECTED_COST_FIELDS)
    )
    expression = " || ".join(
        f"(profile)[ACTIVATION_{name.upper()}]"
        for name in (*excluded, *PAID_EXTRA_OMISSIONS)
    )
    positive = " || ".join(
        f"(profile)[ACTIVATION_{name.upper()}] > 0"
        for name in (*FIXED_MANA_FIELDS, "hybrid_count")
    )
    return (
        "\n#define POLICY_PAID_ACTIVATION_EXCLUDED(profile) ("
        + expression
        + ")\n"
        + "#define POLICY_PAID_ACTIVATION_HAS_MANA(profile) ("
        + positive
        + ")\n"
    )


class CastingInputs:
    def __init__(self, batch, module):
        self.batch, self.module = batch, module
        self.funding = ResolutionFunding(batch, module)
        torch, device = batch.torch, batch.objects.device

        def tensor(shape, dtype=torch.int32, *, zero=False):
            factory = torch.zeros if zero else torch.empty
            return factory((batch.games, *shape), dtype=dtype, device=device)

        self.requests = tensor((p.OFFERS, len(a.ANNOUNCEMENT)), zero=True)
        self.players = tensor((p.OFFERS,), zero=True)
        self.targeted = tensor((p.OFFERS,), torch.bool, zero=True)
        self.bindings = tensor((p.OFFERS, len(p.ANNOUNCEMENT_BINDING)), zero=True)
        self.bound_invoices = tensor((p.OFFERS, len(INVOICE)), zero=True)
        self.lease = tensor((len(p.ANNOUNCEMENT_LEASE),), zero=True)
        self.domain = tensor((p.OFFERS, len(p.PAYMENT_DOMAIN)), zero=True)
        self.target_outcomes = tensor((CAST_TARGET_CAPACITY, 3))
        self.target_selector = tensor((len(CAST_TARGET_SELECTOR),), zero=True)
        self.target_domain = tensor((batch.slots + 2, len(DOMAIN)), zero=True)
        # Leased target prices must survive checkpoint/restore like target lifetimes.
        self.target_bound_invoices = tensor((batch.slots + 2, len(INVOICE)), zero=True)
        self.participant_outcomes = tensor((batch.slots, 3))
        self.participant_selector = tensor((1,))
        self.discard_requests = tensor((1, len(a.ANNOUNCEMENT)), zero=True)
        self.discard_players = tensor((1,), zero=True)
        self.discard_ordinary = tensor((1,), torch.bool, zero=True)
        self.discard_selector = tensor((1,))
        self.discard_target_selector = tensor((1,))
        self.discard_outcomes = tensor((batch.slots, 3))
        self.discard_target_outcomes = tensor((batch.slots + 2, 3))
        self.tap_first_outcomes = tensor((batch.slots, 3))
        self.tap_second_outcomes = tensor((batch.slots, 3))
        self.participant_domain = tensor(
            (batch.slots, len(p.PARTICIPANT_DOMAIN)), zero=True
        )
        self.staged = torch.ones(
            (batch.games, p.OFFERS), dtype=torch.bool, device=device
        )
        # Root staged flags may vary by compact request (for zero-cost selected
        # costs). Target rows name physical candidates and need their own mask.
        self.target_staged = tensor((CAST_TARGET_CAPACITY,), torch.bool)
        self.target_staged.fill_(True)
        self.target_players = tensor((CAST_TARGET_CAPACITY,), zero=True)
        self.ordinary = tensor((p.OFFERS,), torch.bool, zero=True)
        self.outcomes = tensor((p.OFFERS, 3))
        self.invoices = tensor((p.OFFERS, len(INVOICE)))
        self.source_requests = tensor((batch.slots * 6, len(a.ANNOUNCEMENT)))
        self.source_players = tensor((batch.slots * 6,))
        self.source_staged = tensor((batch.slots * 6,), torch.bool, zero=True)
        self.source_outcomes = tensor((batch.slots * 6, 3))
        self.source_facts = tensor((batch.slots * 6, len(MANA)))
        self._target_scratch(tensor)
        # One derived phase flag per game borrows consumed source outcomes. It is
        # rewritten by the target request kernel before either guarded query.
        self.target_requested = self.source_outcomes.reshape(-1)[: batch.games].view(
            batch.games, 1
        )
        self.sources = tensor((batch.slots,))
        self.abilities = tensor((batch.slots, 6))
        self.source_coverage = tensor((batch.slots,))
        self.witnesses = tensor((p.OFFERS, len(a.ANNOUNCEMENT)))
        self.payments = tensor((p.OFFERS * p.COST_UNITS, len(a.PAYMENT_SOURCE)))
        self.restricted_spends = tensor(
            (p.OFFERS * a.RESTRICTED_MANA_LOTS, len(a.RESTRICTED_SPEND))
        )
        self.admissions = tensor((p.OFFERS,))
        self.witness_outcomes = tensor((p.OFFERS, 3))
        self.state = tensor((len(p.CAST),), zero=True)
        self.spell_x = SpellXInputs(self, tensor)
        self.spell_costs = SpellCostInputs(self, tensor)
        self.spell_cost_options = SpellCostOptionsInputs(self, tensor)

    def _target_scratch(self, tensor):
        """Borrow only fully consumed derived source arenas, or allocate a fallback.

        prepare's single ordered launch stream consumes every source request,
        player and fact in policy_source_masks before producing target scratch.
        Every next source preparation overwrites all source rows before reading
        them, including inactive games. Neither arena is checkpoint-persistent.
        A flat contiguous prefix may cross old per-game source row boundaries;
        its new target shape has its own explicit per-game stride throughout.
        """
        b = self.batch
        shapes = {
            "target_requests": (CAST_TARGET_CAPACITY, len(a.ANNOUNCEMENT)),
            "target_bindings": (CAST_TARGET_CAPACITY, len(p.ANNOUNCEMENT_BINDING)),
            "target_invoices": (CAST_TARGET_CAPACITY, len(INVOICE)),
            "target_native_outcomes": (CAST_TARGET_CAPACITY, 3),
            "target_funded_outcomes": (CAST_TARGET_CAPACITY, 3),
        }
        # Units are int32 words per game. All-or-fallback avoids partial alias
        # layouts and admits the small-slot fixtures without changing queries.
        requests = CAST_TARGET_CAPACITY * len(a.ANNOUNCEMENT)
        bindings = CAST_TARGET_CAPACITY * len(p.ANNOUNCEMENT_BINDING)
        invoice = CAST_TARGET_CAPACITY * len(INVOICE)
        outcomes = CAST_TARGET_CAPACITY * 3
        self.target_scratch_borrowed = (
            self.source_requests.numel() >= b.games * requests
            and self.source_players.numel() >= b.games * bindings
            and self.source_facts.numel() >= b.games * (invoice + 2 * outcomes)
        )
        if not self.target_scratch_borrowed:
            for name, shape in shapes.items():
                setattr(self, name, tensor(shape))
            return

        def borrow(arena, start, words, shape):
            return arena.reshape(-1)[start : start + b.games * words].view(
                b.games, *shape
            )

        self.target_requests = borrow(
            self.source_requests, 0, requests, shapes["target_requests"]
        )
        self.target_bindings = borrow(
            self.source_players, 0, bindings, shapes["target_bindings"]
        )
        self.target_invoices = borrow(
            self.source_facts, 0, invoice, shapes["target_invoices"]
        )
        self.target_native_outcomes = borrow(
            self.source_facts,
            b.games * invoice,
            outcomes,
            shapes["target_native_outcomes"],
        )
        self.target_funded_outcomes = borrow(
            self.source_facts,
            b.games * (invoice + outcomes),
            outcomes,
            shapes["target_funded_outcomes"],
        )

    def prepare(self, meta, offers, *, selecting=False):
        b = self.batch
        self.funding.prepare_resources()
        self.module.launch(
            "policy_source_requests",
            [
                b.headers,
                b.objects,
                b.activations,
                len(b.activations),
                self.source_requests,
                self.source_players,
                b.games,
                b.slots,
            ],
            b.games * b.slots * 6,
        )
        query(
            b,
            self.source_requests,
            self.source_players,
            self.source_staged,
            out=self.source_outcomes,
            mana=self.source_facts,
        )
        self.module.launch(
            "policy_source_masks",
            [
                self.source_requests,
                self.source_outcomes,
                self.source_facts,
                self.sources,
                self.abilities,
                self.source_coverage,
                b.games,
                b.slots,
            ],
            b.games * b.slots,
        )
        self.module.launch(
            "policy_cast_requests",
            [
                b.headers,
                b.objects,
                b.definitions,
                len(b.definitions),
                b.activations,
                len(b.activations),
                b.spell_modes,
                len(b.spell_modes),
                meta,
                self.requests,
                self.players,
                self.targeted,
                self.bindings,
                self.lease,
                self.state,
                self.participant_domain,
                b.games,
                b.slots,
            ],
            b.games,
        )

        self.spell_costs.before_root(meta)
        self.module.launch(
            "policy_cast_staged_flags",
            [
                self.requests,
                self.bindings,
                b.activations,
                len(b.activations),
                self.staged,
                self.state,
                self.participant_selector,
                self.target_selector,
                b.games,
            ],
            b.games * p.OFFERS,
        )
        query(
            b,
            self.requests,
            self.players,
            self.staged,
            out=self.outcomes,
            invoices=self.invoices,
            scan_targets=True,
            scan_participants=True,
            cast_prefix=(self.target_selector, 0),
        )
        self._fund(
            self.requests,
            self.players,
            self.staged,
            self.outcomes,
            self.invoices,
            self.witness_outcomes,
            meta=meta,
        )
        self.spell_costs.after_root(meta)
        self.module.launch(
            "policy_cast_discard_requests",
            [
                b.headers,
                b.activations,
                len(b.activations),
                self.witnesses,
                self.state,
                self.discard_requests,
                self.discard_players,
                self.discard_selector,
                self.discard_target_selector,
                b.games,
            ],
            b.games,
        )
        query(
            b,
            self.discard_requests,
            self.discard_players,
            self.discard_ordinary,
            out=self.discard_target_outcomes,
            payments=self.payments,
            restricted_spends=self.restricted_spends,
            selected_source=(self.discard_target_selector, 0),
        )
        query(
            b,
            self.discard_requests,
            self.discard_players,
            self.discard_ordinary,
            out=self.discard_outcomes,
            payments=self.payments,
            restricted_spends=self.restricted_spends,
            selected_participant=("discard", self.discard_selector, 0),
        )
        # Hand queries have consumed this one-row scratch. Reuse it for the
        # mutually exclusive two-tap constructor before target scratch reuse.
        self.module.launch(
            "policy_cast_tap_requests",
            [
                b.headers,
                b.activations,
                len(b.activations),
                self.witnesses,
                self.state,
                self.discard_requests,
                self.discard_players,
                self.discard_selector,
                self.discard_target_selector,
                b.games,
            ],
            b.games,
        )
        for kind, selector, outcomes in (
            ("tap_first", self.discard_selector, self.tap_first_outcomes),
            ("tap_second", self.discard_target_selector, self.tap_second_outcomes),
        ):
            query(
                b,
                self.discard_requests,
                self.discard_players,
                self.discard_ordinary,
                out=outcomes,
                payments=self.payments,
                restricted_spends=self.restricted_spends,
                selected_participant=(kind, selector, 0),
            )
        query(
            b,
            self.witnesses,
            self.players,
            self.ordinary,
            out=self.participant_outcomes,
            payments=self.payments,
            restricted_spends=self.restricted_spends,
            selected_participant=("movement", self.participant_selector, 0),
        )
        query(
            b,
            self.requests,
            self.players,
            self.staged,
            out=self.target_outcomes,
            selected_cast=(self.target_selector, 0),
            requested_source=(self.state, p.CAST["targeting"]),
        )
        self.module.launch(
            "policy_cost_target_requests",
            [
                b.headers,
                b.objects,
                b.activations,
                len(b.activations),
                self.requests,
                self.players,
                self.bindings,
                self.state,
                self.target_requests,
                self.target_players,
                self.target_bindings,
                self.target_requested,
                b.games,
                b.slots,
            ],
            b.games * CAST_TARGET_CAPACITY,
        )
        query(
            b,
            self.target_requests,
            self.target_players,
            self.target_staged,
            out=self.target_native_outcomes,
            invoices=self.target_invoices,
            requested_source=(self.target_requested, 0),
        )
        self._fund(
            self.target_requests,
            self.target_players,
            self.target_staged,
            self.target_native_outcomes,
            self.target_invoices,
            self.target_funded_outcomes,
            requested=(self.target_requested, 0),
            meta=meta,
            copy_root=False,
        )
        self.module.launch(
            "policy_cast_menu",
            [
                b.headers,
                b.objects,
                b.mana,
                b.restricted_mana,
                b.stack,
                self.requests,
                b.activations,
                len(b.activations),
                self.bindings,
                self.bound_invoices,
                self.lease,
                self.domain,
                self.invoices,
                self.outcomes,
                self.witness_outcomes,
                self.target_outcomes,
                self.target_domain,
                self.target_native_outcomes,
                self.target_funded_outcomes,
                self.target_invoices,
                self.target_bound_invoices,
                self.participant_outcomes,
                self.participant_domain,
                self.discard_outcomes,
                self.discard_target_outcomes,
                self.tap_first_outcomes,
                self.tap_second_outcomes,
                self.sources,
                self.abilities,
                self.state,
                meta,
                offers,
                b.announcements,
                b.announcement_capacity,
                b.commands,
                b.games,
                b.slots,
                int(selecting),
            ],
            b.games,
        )

        self.spell_costs.prepare_choices(meta, offers)
        self.spell_x.prepare(meta, offers)
        self.spell_cost_options.prepare(meta, offers)

        self.module.launch(
            "policy_spell_mode_menu",
            [
                b.headers,
                b.objects,
                b.spell_modes,
                len(b.spell_modes),
                self.requests,
                self.bindings,
                self.lease,
                self.invoices,
                self.bound_invoices,
                self.outcomes,
                self.witness_outcomes,
                self.state,
                meta,
                offers,
                b.games,
                b.slots,
            ],
            b.games,
        )

    def _fund(
        self,
        proposals,
        players,
        staged,
        native,
        invoices,
        outcomes,
        *,
        requested=None,
        meta=None,
        copy_root=True,
    ):
        bank = self.funding.admit(
            proposals, players, staged, native, invoices, requested=requested, meta=meta
        )
        if copy_root:
            self.witnesses.copy_(bank.retained)
            self.payments.copy_(bank.retained_payments)
            self.restricted_spends.copy_(bank.retained_rms)
            self.admissions.copy_(bank.admissions)
        outcomes.copy_(bank.retained_outcomes)
        return bank

    def memory_bytes(self):
        # Count actual owned allocations once; borrowed contiguous views keep
        # their donor storage alive and must not be counted as extra allocation.
        storages = {}
        for value in vars(self).values():
            if isinstance(value, self.batch.torch.Tensor):
                storage = value.untyped_storage()
                storages[(value.device, storage.data_ptr())] = storage.nbytes()
        return (
            sum(storages.values())
            + self.spell_costs.memory_bytes()
            + self.spell_x.memory_bytes()
            + self.spell_cost_options.memory_bytes()
            + self.funding.memory_bytes()
        )
