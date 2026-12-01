"""Shared exact resource banks and native-funded policy admission witnesses."""

from dataclasses import dataclass
from types import SimpleNamespace

from mtgai.rules import policy_mana_schema as m
from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.announcement_query import CONSUMPTION, query
from mtgai.rules.bundled_funding import BundleFunding
from mtgai.rules.convoke_query import query as convoke_query
from mtgai.rules.locked_completion import query as locked_complete
from mtgai.rules.locked_mana_consumption import query as locked_context
from mtgai.rules.locked_route_compatibility import query as locked_routes
from mtgai.rules.mana_resources import emit
from mtgai.rules.spell_costs import (
    FUNDING_DEMAND_HEADER,
    compatible_route_mask,
    compatible_routes,
    funding_route_masks,
)


@dataclass(frozen=True, eq=False)
class FundingContext:
    """Explicit read-only native services for one funding admission window.

    Resource emission has the ``mana_resources.emit`` buffer contract. Route
    compatibility has the ``spell_costs.compatible_routes`` buffer contract;
    ``requested_routes`` declares whether that query accepts the optional
    requested-source tile lease. It is an emission optimization, not a rule.

    Keep one stable context instance per constructor. Identity separates both
    resources and retained witnesses even when two contexts share a name. The
    default context is ordinary priority; a resolution consumer supplies its
    actual native resource/compatibility services without changing game mode.
    Full ordinary announcement certification remains common to every context.
    """

    name: str
    emit_resources: object
    compatible_routes: object
    requested_routes: bool = False
    route_masks: object = None
    funding_masks: object = None

    def __post_init__(self):
        if not isinstance(self.name, str) or not self.name:
            raise ValueError("A named funding context is required")
        if not callable(self.emit_resources) or not callable(self.compatible_routes):
            raise ValueError("Native funding context services must be callable")
        if type(self.requested_routes) is not bool:
            raise ValueError("Funding context route-lease support must be explicit")
        if self.route_masks is not None and not callable(self.route_masks):
            raise ValueError("Funding context compact route service must be callable")
        if self.funding_masks is not None and not callable(self.funding_masks):
            raise ValueError("Funding context private mask service must be callable")


ORDINARY_FUNDING = FundingContext(
    "ordinary-priority",
    emit,
    compatible_routes,
    requested_routes=True,
    route_masks=compatible_route_mask,
    funding_masks=funding_route_masks,
)


class PolicyFunding:
    """Keep full native bundles alive across all component witness consumers."""

    def __init__(self, batch, module):
        self.batch, self.module = batch, module
        self.banks = {}
        self.context_resources = {}
        self.resources = self.bank(p.OFFERS)

    @staticmethod
    def _context(context):
        if context is None:
            return ORDINARY_FUNDING
        if not isinstance(context, FundingContext):
            raise ValueError("An explicit FundingContext is required")
        return context

    def resources_for(self, context=None):
        """Return the context's independently owned native resource buffers.

        Ordinary resources retain their existing owner. Other windows allocate
        only resource buffers here, rather than an unused full witness bank.
        No state is queried and no simulator transition is performed.
        """
        context = self._context(context)
        if context is ORDINARY_FUNDING:
            return self.resources
        if context not in self.context_resources:
            ordinary = self.resources
            bank = SimpleNamespace(capacity=ordinary.capacity)
            for name in (
                "source_requests",
                "source_players",
                "source_outcomes",
                "source_facts",
                "source_summary",
            ):
                setattr(
                    bank, name, self.batch.torch.empty_like(getattr(ordinary, name))
                )
            self.context_resources[context] = bank
        return self.context_resources[context]

    def bank(self, count, *, key=None, context=None):
        context = self._context(context)
        identity = (count, key, context)
        if identity not in self.banks:
            b = self.batch
            bank = BundleFunding(b, count, funding_module=self.module)
            torch, device = b.torch, b.objects.device

            def tensor(*shape):
                return torch.empty((b.games, *shape), dtype=torch.int32, device=device)

            if context.route_masks is None and context.funding_masks is None:
                bank.compatibility_tile = min(8, count)
                bank.selected_costs = tensor(
                    bank.compatibility_tile, len(a.ANNOUNCEMENT)
                )
                bank.selected_players = tensor(bank.compatibility_tile)
                bank.compatibility_requested = tensor(1)
                bank.compatibility_outcomes = tensor(
                    bank.compatibility_tile, bank.capacity, 3
                )
                bank.compatibility_errors = tensor(count)
            if context.funding_masks is not None:
                bank.compatibility_demand = tensor(count + FUNDING_DEMAND_HEADER)
            bank.compatibility = torch.empty(
                (b.games, count, bank.capacity), dtype=torch.int8, device=device
            )
            bank.retry_routes = tensor(count, p.COST_UNITS)
            bank.excluded = tensor(count)
            bank.retained = tensor(count, len(a.ANNOUNCEMENT))
            bank.retained_payments = tensor(count * p.COST_UNITS, len(a.PAYMENT_SOURCE))
            bank.retained_rms = tensor(
                count * a.RESTRICTED_MANA_LOTS, len(a.RESTRICTED_SPEND)
            )
            bank.retained_outcomes = tensor(count, 3)
            bank.admissions = tensor(count)
            bank.convoke_transactions = torch.zeros(
                (b.games, count), dtype=torch.int32, device=device
            )
            bank.convoke_outcomes = tensor(count, 3)
            bank.convoke_invoices = tensor(count, 9)
            bank.convoke_masks = tensor(count, b.slots)
            if hasattr(self, "resources"):
                resources = self.resources_for(context)
                for name in (
                    "source_requests",
                    "source_players",
                    "source_outcomes",
                    "source_facts",
                    "source_summary",
                ):
                    setattr(bank, name, getattr(resources, name))
            self.banks[identity] = bank
        return self.banks[identity]

    def prepare_resources(self, *, context=None):
        """Emit only the explicitly selected native window's resource facts."""
        context = self._context(context)
        r = self.resources_for(context)
        context.emit_resources(
            self.batch,
            r.source_requests,
            r.source_players,
            outcomes=r.source_outcomes,
            facts=r.source_facts,
            summary=r.source_summary,
        )

    def admit(
        self,
        proposals,
        players,
        staged,
        native_outcomes,
        invoices,
        *,
        requested=None,
        meta=None,
        bank_key=None,
        context=None,
        max_nodes=4096,
        attempts=4,
    ):
        """Fund each complete branch independently; full native proof owns positives.

        Caller supplies native-certified complete proposal/invoice pairs. This
        never chooses an actual model payment. Outputs retain per-branch exact
        witnesses, one-source PAY plans and RMS until this same row-count bank is
        reused. Pass distinct banks where consumers overlap. Bounds/unknowns and
        native-refused candidates remain explicit admissions=-1, never omitted.
        Supply the same explicit context to prepare_resources and admit. Its
        resource/route views are prospective facts; final full native acceptance
        still uses the original game mode, chooser, proposal and payments.
        After a real BEGIN, locked native10/11/15/17 remain authoritative.
        """
        context = self._context(context)
        b, r = self.batch, self.resources_for(context)
        count = proposals.shape[1]
        bank = self.bank(count, key=bank_key, context=context)
        for name, value, shape, dtype in (
            (
                "proposals",
                proposals,
                (b.games, count, len(a.ANNOUNCEMENT)),
                b.torch.int32,
            ),
            ("players", players, (b.games, count), b.torch.int32),
            ("staged", staged, (b.games, count), b.torch.bool),
            ("native_outcomes", native_outcomes, (b.games, count, 3), b.torch.int32),
            ("invoices", invoices, (b.games, count, 9), b.torch.int32),
        ):
            if (
                value.shape != shape
                or value.dtype != dtype
                or value.device != b.objects.device
                or not value.is_contiguous()
            ):
                raise ValueError("Invalid policy funding " + name)
        if type(attempts) is not int or not 1 <= attempts <= p.COST_UNITS + 1:
            raise ValueError("Bounded native funding attempts required")
        if type(max_nodes) is not int or max_nodes < attempts:
            raise ValueError("Funding node budget must cover bounded attempts")
        bank.cost_outcomes.copy_(native_outcomes)
        bank.invoices.copy_(invoices)
        bank.excluded.fill_(-1)
        query(
            b,
            proposals,
            players,
            staged,
            out=bank.context_outcomes,
            consumption=bank.contexts,
            requested_source=requested,
        )
        if context.funding_masks is not None:
            self.module.launch(
                "policy_mana_compatibility_demand",
                [
                    proposals,
                    native_outcomes,
                    bank.context_outcomes,
                    r.source_summary,
                    bank.compatibility_demand,
                    b.games,
                    count,
                    r.capacity,
                ],
                b.games,
            )
            context.funding_masks(
                b,
                proposals,
                players,
                r.source_requests,
                bank.compatibility_demand,
                out=bank.compatibility,
            )
        elif context.route_masks is not None:
            context.route_masks(
                b, proposals, players, r.source_requests, out=bank.compatibility
            )
        else:
            for offset in range(0, count, bank.compatibility_tile):
                self.module.launch(
                    "policy_mana_cost_routes",
                    [
                        proposals,
                        players,
                        bank.selected_costs,
                        bank.selected_players,
                        bank.compatibility_requested,
                        b.games,
                        count,
                        bank.compatibility_tile,
                        offset,
                    ],
                    b.games,
                )
                route_arguments = {"out": bank.compatibility_outcomes}
                if context.requested_routes:
                    route_arguments["requested_source"] = (
                        bank.compatibility_requested,
                        0,
                    )
                context.compatible_routes(
                    b,
                    bank.selected_costs,
                    bank.selected_players,
                    r.source_requests,
                    **route_arguments,
                )
                self.module.launch(
                    "policy_mana_route_mask",
                    [
                        bank.compatibility_outcomes,
                        bank.compatibility,
                        bank.compatibility_errors,
                        b.games,
                        count,
                        bank.compatibility_tile,
                        r.capacity,
                        offset,
                    ],
                    b.games * bank.compatibility_tile,
                )
        convoke_query(
            b,
            proposals,
            players,
            bank.convoke_transactions,
            out=bank.convoke_outcomes,
            invoices=bank.convoke_invoices,
            masks=bank.convoke_masks,
        )
        for attempt in range(attempts):
            self.module.launch(
                "rules_fund_bundles",
                [
                    proposals,
                    bank.cost_outcomes,
                    bank.invoices,
                    bank.context_outcomes,
                    bank.contexts,
                    r.source_requests,
                    r.source_outcomes,
                    r.source_facts,
                    r.source_summary,
                    bank.witnesses,
                    bank.payments,
                    bank.restricted_spends,
                    bank.math,
                    bank.units,
                    b.games,
                    count,
                    r.capacity,
                    b.slots,
                    max_nodes // attempts,
                    bank.compatibility,
                    bank.excluded,
                    1,
                    1,
                    bank.convoke_masks,
                    bank.convoke_outcomes,
                    b.objects,
                    1,
                ],
                b.games * count,
            )
            query(
                b,
                bank.witnesses,
                players,
                bank.ordinary,
                out=bank.native_outcomes,
                payments=bank.payments,
                restricted_spends=bank.restricted_spends,
                requested_source=requested,
            )
            self.module.launch(
                "policy_mana_retain",
                [
                    proposals,
                    native_outcomes,
                    bank.cost_outcomes,
                    bank.math,
                    bank.units,
                    bank.witnesses,
                    bank.payments,
                    bank.restricted_spends,
                    bank.native_outcomes,
                    bank.retained,
                    bank.retained_payments,
                    bank.retained_rms,
                    bank.retained_outcomes,
                    bank.admissions,
                    bank.retry_routes,
                    bank.excluded,
                    b.games * count,
                    count,
                    attempt,
                ],
                b.games * count,
            )
        if meta is not None:
            self.module.launch(
                "policy_mana_admission_guard",
                [
                    b.headers,
                    b.objects,
                    b.stack,
                    proposals,
                    players,
                    native_outcomes,
                    bank.admissions,
                    meta,
                    b.games,
                    count,
                    b.slots,
                ],
                b.games,
            )
        return bank

    def memory_bytes(self):
        storages = {}
        for bank in (*self.banks.values(), *self.context_resources.values()):
            for value in vars(bank).values():
                if isinstance(value, self.batch.torch.Tensor):
                    storage = value.untyped_storage()
                    storages[(value.device, storage.data_ptr())] = storage.nbytes()
        return sum(storages.values())


class ManaInputs:
    """Persistent PAY/FLOAT semantics plus borrowed native observation scratch."""

    def __init__(self, casting, *, provenance_seed=None):
        self.casting = casting
        b = self.batch = casting.batch
        self.module = casting.module
        torch, device = b.torch, b.objects.device

        def tensor(*shape, dtype=None, zero=False):
            factory = torch.zeros if zero else torch.empty
            return factory(
                (b.games, *shape),
                dtype=torch.int32 if dtype is None else dtype,
                device=device,
            )

        for name, shape in m.semantic_shapes().items():
            setattr(self, name, tensor(*shape, zero=True))
        self.observation_capacity = 64
        self.observations = tensor(
            3 + self.observation_capacity * len(a.MANA_OBSERVATION), zero=True
        )
        self.requests = tensor(1, len(a.ANNOUNCEMENT), zero=True)
        self.players = tensor(1, zero=True)
        self.transactions = tensor(1, zero=True)
        self.contexts = tensor(1, len(CONSUMPTION))
        self.context_outcomes = tensor(1, 3)
        self.route_outcomes = tensor(casting.funding.resources.capacity, 3)
        self.route_mask = tensor(casting.funding.resources.capacity, dtype=torch.int8)
        self.completions = tensor(1, len(a.ANNOUNCEMENT), zero=True)
        self.completion_outcomes = tensor(1, 3)
        self.convoke_invoices = tensor(1, 9)
        self.convoke_masks = tensor(1, b.slots)
        self.convoke_outcomes = tensor(1, 3)
        self.payment_offset = b.payment_capacity
        self.payment_capacity = b.payment_capacity + p.COST_UNITS
        self.payments = tensor(self.payment_capacity, len(a.PAYMENT_SOURCE), zero=True)
        self.payments[:, : b.payment_capacity].copy_(b.payments)
        self.rms_capacity = max(a.RESTRICTED_MANA_LOTS, b.restricted_spend_capacity)
        self.restricted_spends = tensor(
            self.rms_capacity, len(a.RESTRICTED_SPEND), zero=True
        )
        self.seed_untracked = tensor(2, 6, zero=True)
        self.seed_chunks = tensor(m.CHUNKS, len(m.CHUNK), zero=True)
        if provenance_seed is not None:
            if not isinstance(provenance_seed, dict) or set(provenance_seed) - {
                "untracked",
                "chunks",
            }:
                raise ValueError(
                    "Explicit native policy provenance seed contract required"
                )
            for name, destination in (
                ("untracked", self.seed_untracked),
                ("chunks", self.seed_chunks),
            ):
                if name not in provenance_seed:
                    continue
                value = provenance_seed[name]
                if (
                    value.shape != destination.shape
                    or value.dtype != torch.int32
                    or value.device != device
                    or not value.is_contiguous()
                ):
                    raise ValueError("Invalid explicit policy mana seed " + name)
                destination.copy_(value)
        self._initialize(int(provenance_seed is not None))

    def _initialize(self, seeded=0):
        b = self.batch
        self.module.launch(
            "policy_mana_initialize",
            [
                b.headers,
                b.mana,
                b.restricted_mana,
                self.seed_untracked,
                self.seed_chunks,
                self.control,
                self.chunks,
                b.games,
                seeded,
            ],
            b.games,
        )

    def _convoke_prefix(self, requests, *, final_request):
        b, c = self.batch, self.casting
        r = c.funding.resources
        self.module.launch(
            "policy_mana_convoke_request",
            [
                c.state,
                self.reservations,
                requests,
                self.payments,
                self.route_mask,
                r.source_requests,
                r.capacity,
                b.games,
                int(final_request),
                self.payment_capacity,
                self.payment_offset,
            ],
            b.games,
        )

    def _completion_request(self, meta):
        b, c = self.batch, self.casting
        self.module.launch(
            "policy_mana_completion_request",
            [
                b.headers,
                c.state,
                self.control,
                self.reservations,
                b.restricted_spends,
                b.restricted_spend_capacity,
                self.restricted_spends,
                self.rms_capacity,
                self.completions,
                self.players,
                self.transactions,
                meta,
                b.games,
            ],
            b.games,
        )
        self._convoke_prefix(self.completions, final_request=True)

    def prepare(self, meta, offers, *, selecting=False):
        b, c = self.batch, self.casting
        self._initialize()
        self.module.launch(
            "policy_mana_known",
            [b.headers, c.state, self.control, meta, b.games],
            b.games,
        )
        self.module.launch(
            "policy_mana_locked_request",
            [
                b.headers,
                c.state,
                self.requests,
                self.players,
                self.transactions,
                b.games,
            ],
            b.games,
        )
        locked_context(
            b,
            self.requests,
            self.players,
            self.transactions,
            out=self.context_outcomes,
            facts=self.contexts,
        )
        r = c.funding.resources
        locked_routes(
            b,
            r.source_requests,
            r.source_players,
            self.transactions,
            out=self.route_outcomes,
        )
        self.module.launch(
            "policy_mana_locked_mask",
            [self.route_outcomes, self.route_mask, b.games * r.capacity],
            b.games * r.capacity,
        )
        self._convoke_prefix(self.requests, final_request=False)
        convoke_query(
            b,
            self.requests,
            self.players,
            self.transactions,
            payments=self.payments,
            out=self.convoke_outcomes,
            invoices=self.convoke_invoices,
            masks=self.convoke_masks,
        )
        self.module.launch(
            "policy_mana_menu",
            [
                b.headers,
                b.objects,
                self.contexts,
                self.context_outcomes,
                r.source_requests,
                r.source_outcomes,
                r.source_facts,
                r.source_summary,
                self.route_mask,
                r.capacity,
                self.control,
                self.chunks,
                self.reservations,
                c.state,
                meta,
                offers,
                self.domain,
                b.games,
                b.slots,
                4096,
                self.convoke_masks,
                self.convoke_outcomes,
            ],
            b.games,
        )
        self._completion_request(meta)
        locked_complete(
            b,
            self.completions,
            self.players,
            self.transactions,
            out=self.completion_outcomes,
            payments=self.payments,
            restricted_spends=self.restricted_spends,
        )
        self.module.launch(
            "policy_mana_queue_completion",
            [
                b.headers,
                self.completions,
                self.completion_outcomes,
                self.control,
                c.state,
                meta,
                b.announcements,
                b.announcement_capacity,
                b.commands,
                b.games,
            ],
            b.games,
        )

    def before_advance(self, meta):
        self._completion_request(meta)
        self.module.launch(
            "policy_mana_observer_reset",
            [
                self.observations,
                self.control,
                self.batch.games,
                self.observation_capacity,
            ],
            self.batch.games,
        )

    def after_advance(self, active):
        b = self.batch
        self.module.launch(
            "policy_mana_observe",
            [
                b.headers,
                b.restricted_mana,
                self.observations,
                self.control,
                self.chunks,
                self.reservations,
                self.casting.state,
                active,
                b.games,
                self.observation_capacity,
            ],
            b.games,
        )

    def semantic_tensors(self):
        return {"mana_" + name: getattr(self, name) for name in m.semantic_shapes()}

    def memory_bytes(self):
        return sum(
            value.numel() * value.element_size()
            for value in vars(self).values()
            if isinstance(value, self.batch.torch.Tensor)
        )
