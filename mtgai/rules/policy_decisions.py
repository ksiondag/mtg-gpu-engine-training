"""Turns engine choices into policy candidates and chosen candidates back into commands.

Covers the opening, priority, casting, activation, combat and resolution
choices; each family has its own module under ``policy_*``.
"""

from mtgai.rules import policy_schema as p
from mtgai.rules.policy_activation import ActivationInputs
from mtgai.rules.policy_casting import CastingInputs
from mtgai.rules.policy_damage import DamageInputs
from mtgai.rules.policy_entry import EntryInputs
from mtgai.rules.policy_mana import ManaInputs
from mtgai.rules.policy_modes import ModeInputs
from mtgai.rules.policy_order import OrderInputs
from mtgai.rules.policy_priority import PriorityInputs
from mtgai.rules.policy_projection import Projection
from mtgai.rules.policy_resolution_payments import (
    ResolutionPayments,
    reserve_payment_inputs,
)
from mtgai.rules.policy_scalar import ScalarInputs
from mtgai.rules.policy_surveil import SurveilInputs


class NativeDecisions:
    def __init__(self, batch, *, formats=None, episodes=None, provenance_seed=None):
        self.batch = batch
        self.projection = Projection(batch)
        self.module = self.projection.module
        torch = batch.torch
        device = batch.objects.device
        self.meta = torch.zeros(
            (batch.games, len(p.META)), dtype=torch.int32, device=device
        )
        self.records = torch.zeros(
            (batch.games, p.RECORD_WORDS // 4, 4), dtype=torch.int32, device=device
        )
        self.offers = torch.zeros(
            (batch.games, p.OFFERS, 3), dtype=torch.int32, device=device
        )
        self.members = torch.empty(
            (batch.games, batch.slots), dtype=torch.int32, device=device
        )
        self.edges = torch.empty(
            (batch.games, batch.slots, batch.slots), dtype=torch.int8, device=device
        )
        self.formats = (
            torch.zeros(batch.games, dtype=torch.float32, device=device)
            if formats is None
            else formats
        )
        self.episodes = (
            torch.zeros(batch.games, dtype=torch.int64, device=device)
            if episodes is None
            else episodes
        )
        for name, tensor, dtype in (
            ("formats", self.formats, torch.float32),
            ("episodes", self.episodes, torch.int64),
        ):
            if (
                tensor.shape != (batch.games,)
                or tensor.dtype != dtype
                or tensor.device != device
            ):
                raise ValueError("Invalid device policy " + name)
        self.priority = PriorityInputs(batch, self.module)
        self.casting = CastingInputs(batch, self.module)
        reserve_payment_inputs(batch)
        self.mana = ManaInputs(self.casting, provenance_seed=provenance_seed)
        self.resolution_payments = ResolutionPayments(batch, self.module, self.mana)
        self.activation = ActivationInputs(batch, self.module)
        self.damage = DamageInputs(batch, self.module, self.projection.damage_info)
        self.order = OrderInputs(batch, self.module)
        self.modes = ModeInputs(batch, self.module)
        self.surveil = SurveilInputs(batch, self.module)
        self.scalar = ScalarInputs(batch, self.module)
        self.entry = EntryInputs(batch, self.module)
        self.frame = None
        self.closed = False
        batch.claim_device_inputs(self)

    def prepare(self):
        """Borrowed GPU frame; clone when retaining beyond the next prepare."""
        if self.closed:
            raise ValueError("Decision transport is closed")
        batch = self.batch
        self.module.launch(
            "policy_frontier",
            [
                batch.headers,
                batch.objects,
                self.meta,
                self.offers,
                batch.commands,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        batch.module.launch(
            "rules_policy_combat",
            [
                batch.headers,
                batch.objects,
                batch.stats,
                batch.combat,
                batch.effects,
                batch.subscriptions,
                batch.look_history,
                batch.look_known,
                batch.definitions,
                len(batch.definitions),
                self.meta,
                len(p.META),
                p.META["cursor"],
                self.records,
                self.members,
                self.edges,
                batch.games,
                batch.slots,
            ],
            batch.games * 256,
            threads=256,
        )
        batch.module.launch(
            "rules_policy_cleanup_query",
            [
                batch.headers,
                batch.objects,
                batch.effects,
                batch.subscriptions,
                self.members,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.module.launch(
            "policy_cleanup_prepare",
            [
                batch.headers,
                batch.objects,
                self.members,
                self.meta,
                self.records,
                self.offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.module.launch(
            "policy_entry_legend_menu",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                batch.target_options,
                self.meta,
                self.records,
                self.offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.module.launch(
            "policy_resolution_menu",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                batch.target_options,
                self.meta,
                self.records,
                self.offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.module.launch(
            "policy_resolution_cast_prepare",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                self.meta,
                self.records,
                self.offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.entry.prepare(self.meta, self.records, self.offers)
        self.priority.prepare(self.meta, self.offers)
        self.activation.prepare(self.meta, self.offers)
        self.casting.prepare(self.meta, self.offers)
        self.mana.prepare(self.meta, self.offers)
        self.damage.prepare(self.meta, self.records, self.offers)
        self.order.prepare(self.meta, self.offers)
        self.modes.prepare(self.meta, self.records, self.offers)
        self.surveil.prepare(self.meta, self.records, self.offers)
        self.module.launch(
            "policy_target_menu",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                batch.target_options,
                self.meta,
                self.records,
                self.offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.scalar.prepare(self.meta, self.records, self.offers)
        self.module.launch(
            "policy_effect_discard_menu",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                batch.target_options,
                self.scalar.domain,
                self.meta,
                self.records,
                self.offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.resolution_payments.prepare(self.meta, self.records, self.offers)
        self.projection.tokenize(self.meta, self.records)
        self.module.launch(
            "policy_combat_menu",
            [
                batch.objects,
                batch.stats,
                self.members,
                self.edges,
                self.projection.indices,
                self.meta,
                self.records,
                self.offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.frame = self.projection.finish(
            self.meta,
            self.records,
            self.offers,
            self.formats,
            self.episodes,
            mana_chunks=self.mana.chunks,
            mana_control=self.mana.control,
            mana_reservations=self.mana.reservations,
        )
        return self.frame

    def select(self, selected, active=None, *, observed=None):
        if self.closed:
            raise ValueError("Decision transport is closed")
        batch = self.batch
        torch = batch.torch
        if (
            selected.shape != (batch.games,)
            or selected.dtype != torch.int64
            or selected.device != batch.objects.device
        ):
            raise ValueError("One CUDA int64 candidate index per game required")
        frame = self.frame if observed is None else observed
        if frame is None:
            raise ValueError("Observe before selecting")
        for name, shape, dtype in (
            ("handles", (batch.games, p.OFFERS, 5), torch.int32),
            ("candidate_mask", (batch.games, p.OFFERS), torch.bool),
            ("status", (batch.games,), torch.int64),
        ):
            tensor = frame.get(name)
            if (
                tensor is None
                or tensor.shape != shape
                or tensor.dtype != dtype
                or tensor.device != batch.objects.device
            ):
                raise ValueError("Invalid observed policy " + name)
        if active is None:
            active = frame["status"] == 1
        if (
            active.shape != (batch.games,)
            or active.dtype != torch.bool
            or active.device != batch.objects.device
        ):
            raise ValueError("One CUDA bool per game required")
        self.scalar.query()
        self.entry.query()
        self.activation.refresh_targets(self.meta, self.offers)
        self.casting.prepare(self.meta, self.offers, selecting=True)
        self.mana.prepare(self.meta, self.offers, selecting=True)
        ordinary_active = self.resolution_payments.select(
            selected, active, frame, self.meta, self.records
        )
        self.module.launch(
            "policy_select",
            [
                batch.headers,
                batch.objects,
                batch.turn_objects,
                self.meta,
                self.records,
                batch.declarations,
                batch.selections,
                batch.selection_capacity,
                batch.commands,
                self.offers,
                frame["handles"],
                frame["candidate_mask"],
                selected,
                ordinary_active,
                self.priority.requests,
                self.activation.requests,
                self.activation.sources,
                self.activation.lease,
                self.activation.domain,
                batch.activations,
                len(batch.activations),
                batch.announcements,
                batch.announcement_capacity,
                self.casting.requests,
                self.casting.targeted,
                self.casting.abilities,
                self.casting.bindings,
                self.casting.lease,
                self.casting.state,
                self.casting.participant_domain,
                self.casting.spell_x.funded,
                self.casting.spell_cost_options.funded,
                self.damage.info,
                self.damage.legal,
                batch.events,
                batch.stack,
                batch.target_options,
                batch.pending,
                self.order.eligible,
                self.modes.eligible,
                batch.spell_modes,
                len(batch.spell_modes),
                batch.look_state,
                self.surveil.outcomes,
                self.scalar.domain,
                self.scalar.types.domain,
                self.entry.domain,
                self.mana.control,
                self.mana.chunks,
                self.mana.reservations,
                self.mana.domain,
                self.casting.funding.resources.source_requests,
                self.casting.funding.resources.capacity,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )

    def close(self):
        if not self.closed:
            self.batch.release_device_inputs(self)
            self.closed = True

    def advance(self, budget=64, *, active=None):
        if self.closed:
            raise ValueError("Decision transport is closed")
        automatic = (self.meta[:, p.META["kind"]] == 0) & (
            self.meta[:, p.META["status"]] == 0
        )
        if active is not None:
            if (
                active.shape != (self.batch.games,)
                or active.dtype != self.batch.torch.bool
                or active.device != self.batch.objects.device
            ):
                raise ValueError("One CUDA bool advancement mask per game required")
            automatic &= active
        # Other constructors publish native plans into the original input
        # prefix. Preserve the disjoint convoke suffix while refreshing it.
        self.mana.payments[:, : self.batch.payment_capacity].copy_(self.batch.payments)
        self.mana.before_advance(self.meta)
        automatic &= self.meta[:, p.META["error"]] == 0
        self.batch.advance_device(
            automatic,
            budget=budget,
            mana_observations=self.mana.observations,
            restricted_spends=self.mana.restricted_spends,
            payments=self.mana.payments,
        )
        ordinary_active = self.resolution_payments.after_advance(
            automatic, self.records
        )
        self.mana.after_advance(ordinary_active)

    def memory_bytes(self):
        return (
            self.projection.memory_bytes()
            + self.priority.memory_bytes()
            + self.casting.memory_bytes()
            + self.mana.memory_bytes()
            + self.resolution_payments.memory_bytes()
            + self.activation.memory_bytes()
            + self.damage.memory_bytes()
            + self.order.memory_bytes()
            + self.modes.memory_bytes()
            + self.surveil.memory_bytes()
            + self.scalar.memory_bytes()
            + self.entry.memory_bytes()
            + sum(
                value.numel() * value.element_size()
                for value in (
                    self.meta,
                    self.records,
                    self.offers,
                    self.members,
                    self.edges,
                    self.formats,
                    self.episodes,
                )
            )
        )
