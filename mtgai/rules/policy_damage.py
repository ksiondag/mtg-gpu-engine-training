"""Exact native allocation legality, with checkpointed bounded witness work."""

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a


class DamageInputs:
    def __init__(self, batch, module, info):
        self.batch, self.module, self.info = batch, module, info
        self.legal = batch.torch.zeros(
            (batch.games, 256), dtype=batch.torch.bool, device=batch.objects.device
        )

    def prepare(self, meta, records, offers):
        b = self.batch
        b.module.launch(
            "rules_policy_damage_query",
            [
                b.headers,
                b.objects,
                b.stats,
                b.events,
                meta,
                records,
                self.info,
                self.legal,
                b.games,
                b.slots,
            ],
            b.games,
        )
        self.module.launch(
            "policy_damage_menu",
            [b.headers, self.info, self.legal, meta, records, offers, b.games],
            b.games,
        )

    def pending(self, meta, records):
        """Only a leased damage witness search exempts a nonready frontier."""
        header = self.batch.headers
        record = records.view(self.batch.games, -1)
        return (
            (header[:, a.H["mode"]] == a.MODE["DAMAGE_ASSIGNMENT"])
            & (header[:, a.H["command"]] == header[:, a.H["command_count"]])
            & (meta[:, p.META["mode"]] == p.MODE["DAMAGE"])
            & (meta[:, p.META["kind"]] == p.DAMAGE_KIND)
            & (meta[:, p.META["status"]] == 0)
            & (meta[:, p.META["error"]] == 0)
            & (
                record[:, p.DAMAGE_PREFIX["search_status"]]
                == p.DAMAGE_SEARCH_STATUS["PENDING"]
            )
            & (
                record[:, p.DAMAGE_PREFIX["search_prefix_cursor"]]
                == record[:, p.DAMAGE_PREFIX["cursor"]]
            )
            & (
                record[:, p.DAMAGE_PREFIX["request"]]
                == header[:, a.H["damage_request_id"]]
            )
            & (record[:, p.DAMAGE_PREFIX["actor"]] == header[:, a.H["active"]])
            & (record[:, p.DAMAGE_PREFIX["steps"]] == header[:, a.H["steps"]])
            & (meta[:, p.META["boundary_steps"]] == header[:, a.H["steps"]])
        )

    def memory_bytes(self):
        return self.legal.numel() * self.legal.element_size()
