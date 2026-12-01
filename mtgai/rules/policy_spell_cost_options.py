"""Scratch inputs for choosing among a spell's alternative costs.

Native invoices/preflight and bundled funding own legality. These helpers describe
public immutable declarations only; none may use available mana to choose a cost.
"""


class SpellCostOptionsInputs:
    """Reuse consumed X scratch, retaining only this component's funded outcomes.

    X menu consumes its native facts before this phase. X selection reads only
    X.funded, which remains disjoint. Replicate reads its own funded certificate.
    Neither component's temporary proposals or witnesses are checkpoint inputs.
    """

    def __init__(self, casting, tensor):
        self.casting = casting
        self.funded = tensor((257, 3))
        self.requested = tensor((1,), zero=True)

    def prepare(self, meta, offers):
        from mtgai.rules.announcement_query import query

        c = self.casting
        b, module, scratch = c.batch, c.module, c.spell_x
        module.launch(
            "policy_spell_cost_variable_requests",
            [
                b.headers,
                c.requests,
                c.state,
                meta,
                scratch.requests,
                scratch.players,
                self.requested,
                b.games,
            ],
            b.games * 257,
        )
        query(
            b,
            scratch.requests,
            scratch.players,
            scratch.staged,
            out=scratch.native,
            invoices=scratch.invoices,
            scan_targets=True,
            requested_source=(self.requested, 0),
        )
        bank = c.funding.admit(
            scratch.requests,
            scratch.players,
            scratch.staged,
            scratch.native,
            scratch.invoices,
            requested=(self.requested, 0),
            meta=meta,
        )
        self.funded.copy_(bank.retained_outcomes)
        # The bank's admissions are read directly by this immediately following
        # menu; no copy or persistent funding bank is added for this phase.
        module.launch(
            "policy_spell_cost_options_menu",
            [
                b.headers,
                b.objects,
                c.requests,
                c.bindings,
                c.lease,
                c.outcomes,
                c.witness_outcomes,
                c.invoices,
                c.bound_invoices,
                scratch.native,
                self.funded,
                bank.admissions,
                c.state,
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
            for value in (self.funded, self.requested)
        )
