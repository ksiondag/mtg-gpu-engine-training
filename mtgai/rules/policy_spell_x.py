"""Spells with one X in their cost; model mode 55/SELECT, native funding.

The four current printings have no X-dependent cast target: the sole primary
filter is PLAYER. Their ordinary base cost increases by one generic per X.
Thus a complete X0 witness proves source existence without selecting actual X
or actual target. This is an assumption about these cards, not inferred from
payment capacity. X0..255 are model candidates; X256 is an overflow probe.
"""

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.announcement_query import INVOICE, query

COHORT = (
    (106302, "Ajani's Anguish"),
    (106503, "Fblthp, Knows the Way"),
    (106236, "Guiding Hydra"),
    (106573, "Mind Twist"),
)
ROWS = p.OFFERS + 1


def coverage_source():
    terms = " ||\n           ".join(f"definition == {entry[0]}" for entry in COHORT)
    return (
        "\n__device__ bool policy_spell_x_definition(int definition) {\n"
        f"    return {terms};\n"
        "}\n"
    )


class SpellXInputs:
    """Derived component arenas; the existing root lease/state is persistent."""

    def __init__(self, casting, tensor):
        self.casting = casting
        torch = casting.batch.torch
        shapes = {
            "requests": (ROWS, len(a.ANNOUNCEMENT)),
            "players": (ROWS,),
            "bindings": (ROWS, len(p.ANNOUNCEMENT_BINDING)),
            "requested": (1,),
            "native": (ROWS, 3),
            "invoices": (ROWS, len(INVOICE)),
            "witnesses": (ROWS, len(a.ANNOUNCEMENT)),
            "payments": (ROWS * p.COST_UNITS, len(a.PAYMENT_SOURCE)),
            "admissions": (ROWS,),
            "funded": (ROWS, 3),
        }
        sizes = {}
        for name, shape in shapes.items():
            words = 1
            for dimension in shape:
                words *= dimension
            sizes[name] = words
        source_names = ("payments", "requests")
        payment_names = tuple(name for name in shapes if name not in source_names)
        games = casting.batch.games
        self.scratch_borrowed = casting.source_requests.numel() >= games * sum(
            sizes[name] for name in source_names
        ) and casting.payments.numel() >= games * sum(
            sizes[name] for name in payment_names
        )
        # Source requests and root payments have been consumed by cast_menu
        # before this component runs. Its own query/funding stream consumes the
        # borrowed ranges before the next source/root preparation overwrites them.
        if self.scratch_borrowed:
            for arena, names in (
                (casting.source_requests, source_names),
                (casting.payments, payment_names),
            ):
                offset = 0
                for name in names:
                    end = offset + games * sizes[name]
                    value = arena.reshape(-1)[offset:end].view(games, *shapes[name])
                    setattr(self, name, value)
                    offset = end
        else:
            for name, shape in shapes.items():
                setattr(self, name, tensor(shape))
        self.staged = tensor((ROWS,), torch.bool, zero=True)
        self.staged.fill_(True)
        self.ordinary = tensor((ROWS,), torch.bool, zero=True)

    def prepare(self, meta, offers):
        c = self.casting
        b, module = c.batch, c.module
        module.launch(
            "policy_spell_x_requests",
            [
                b.headers,
                c.requests,
                c.bindings,
                c.state,
                meta,
                self.requests,
                self.players,
                self.bindings,
                self.requested,
                b.games,
            ],
            b.games * ROWS,
        )
        query(
            b,
            self.requests,
            self.players,
            self.staged,
            out=self.native,
            invoices=self.invoices,
            scan_targets=True,
            requested_source=(self.requested, 0),
        )
        bank = c.funding.admit(
            self.requests,
            self.players,
            self.staged,
            self.native,
            self.invoices,
            requested=(self.requested, 0),
            meta=meta,
        )
        self.witnesses.copy_(bank.retained)
        self.payments.copy_(bank.retained_payments)
        self.admissions.copy_(bank.admissions)
        self.funded.copy_(bank.retained_outcomes)
        module.launch(
            "policy_spell_x_menu",
            [
                b.headers,
                b.objects,
                b.activations,
                len(b.activations),
                b.restricted_mana,
                b.effects,
                c.source_coverage,
                c.requests,
                c.bindings,
                c.lease,
                c.state,
                self.native,
                self.funded,
                self.admissions,
                meta,
                offers,
                b.games,
                b.slots,
            ],
            b.games,
        )

    def memory_bytes(self):
        """Incremental owned allocations, excluding all borrowed parent arenas."""
        donors = {
            value.untyped_storage().data_ptr()
            for value in vars(self.casting).values()
            if isinstance(value, self.casting.batch.torch.Tensor)
        }
        storages = {}
        for value in vars(self).values():
            if isinstance(value, self.casting.batch.torch.Tensor):
                storage = value.untyped_storage()
                if storage.data_ptr() not in donors:
                    storages[storage.data_ptr()] = storage.nbytes()
        return sum(storages.values())
