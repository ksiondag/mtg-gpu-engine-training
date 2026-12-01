"""Model spell-cost branches; native domains and complete funding own positives."""

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.announcement_query import INVOICE
from mtgai.rules.spell_costs import domain, emit


class SpellCostInputs:
    """Derived proposal banks; existing CP/domain/invoice leases remain persistent."""

    def __init__(self, casting, tensor):
        self.casting = casting
        torch = casting.batch.torch
        self.requested = tensor((1,), zero=True)
        self.masked = tensor((p.OFFERS,), zero=True)
        self.expanded = tensor((p.OFFERS, len(a.ANNOUNCEMENT)), zero=True)
        self.expanded_staged = tensor((p.OFFERS,), torch.bool, zero=True)
        self.expanded_staged.fill_(True)
        self.emission = tensor((p.OFFERS + 1, 3), zero=True)
        self.native = tensor((p.OFFERS, 3), zero=True)
        self.invoices = tensor((p.OFFERS, len(INVOICE)), zero=True)
        self.selector = tensor((2,), zero=True)
        self.single = tensor((1, len(a.ANNOUNCEMENT)), zero=True)
        self.players = tensor((1,), zero=True)
        self.staged = tensor((1,), torch.bool, zero=True)
        self.staged.fill_(True)
        self.candidates = casting.batch.slots
        domain_shape = self.candidates
        self.selected = tensor((domain_shape, len(a.ANNOUNCEMENT)), zero=True)
        self.selected_native = tensor((domain_shape, 3), zero=True)
        self.selected_invoices = tensor((domain_shape, len(INVOICE)), zero=True)
        self.selected_players = tensor((domain_shape,), zero=True)
        self.selected_staged = tensor((domain_shape,), torch.bool, zero=True)
        self.selected_staged.fill_(True)
        self.root_bank = self.choice_bank = None

    def before_root(self, meta):
        c, b = self.casting, self.casting.batch
        c.module.launch(
            "policy_spell_cost_schedule",
            [
                b.headers,
                meta,
                c.state,
                c.requests,
                self.requested,
                self.selector,
                self.single,
                self.players,
                b.games,
            ],
            b.games,
        )
        emit(
            b,
            c.requests,
            c.players,
            proposals=self.expanded,
            outcomes=self.emission,
            invoices=self.invoices,
            requested=(self.requested, 0),
        )
        self.native.copy_(self.emission[:, : p.OFFERS])
        self.root_bank = c.funding.admit(
            self.expanded,
            c.players,
            self.expanded_staged,
            self.native,
            self.invoices,
            requested=(self.requested, 0),
            bank_key="spell-cost-all-sources",
        )
        c.module.launch(
            "policy_spell_cost_mask",
            [meta, c.state, c.requests, c.bindings, self.masked, b.games],
            b.games * p.OFFERS,
        )

    def after_root(self, meta):
        c, b, bank = self.casting, self.casting.batch, self.root_bank
        c.module.launch(
            "policy_spell_cost_restore",
            [
                b.headers,
                self.masked,
                self.expanded,
                self.emission,
                bank.admissions,
                bank.retained_outcomes,
                self.invoices,
                c.requests,
                c.outcomes,
                c.invoices,
                c.witness_outcomes,
                meta,
                b.games,
            ],
            b.games,
        )

    def prepare_choices(self, meta, offers):
        c, b = self.casting, self.casting.batch
        domain(
            b,
            self.single,
            self.players,
            self.staged,
            self.selector,
            out=self.selected_native,
            invoices=self.selected_invoices,
            proposals=self.selected,
        )
        self.selected_players.copy_(self.players.expand(-1, self.candidates))
        self.choice_bank = c.funding.admit(
            self.selected,
            self.selected_players,
            self.selected_staged,
            self.selected_native,
            self.selected_invoices,
            bank_key="spell-cost-selected-source",
        )
        c.module.launch(
            "policy_spell_cost_menu",
            [
                b.headers,
                b.objects,
                c.requests,
                c.bindings,
                c.lease,
                c.state,
                self.selected_native,
                self.choice_bank.admissions,
                self.selected_invoices,
                c.participant_domain,
                c.target_bound_invoices,
                meta,
                offers,
                b.games,
                b.slots,
            ],
            b.games,
        )

    def memory_bytes(self):
        storages = {}
        for value in vars(self).values():
            if isinstance(value, self.casting.batch.torch.Tensor):
                storage = value.untyped_storage()
                storages[(value.device, storage.data_ptr())] = storage.nbytes()
        return sum(storages.values())
