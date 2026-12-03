"""Resident games: deck banks, row resets, decision history and checkpoints.

``ResidentGames`` sits under :mod:`mtgai.rules.training`. Installing deck
banks and saving state happen on the host between windows; resets, decisions
and history capture run on the GPU.
"""

from copy import deepcopy
import hashlib
from pathlib import Path

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.batch import RulesBatch
from mtgai.rules.chance_seeds import SEED_SCHEMA, native_seed, validate_seeds
from mtgai.rules.policy_capacity import contract as capacity_contract
from mtgai.rules.policy_decisions import NativeDecisions
from mtgai.rules.policy_history import FrameHistory
from mtgai.rules.policy_lifecycle import device_vector, module, pointers, row_bytes
from mtgai.rules.policy_resolution_payments import reserve_payment_inputs
from mtgai.rules.positions import initial_case, normalize_unused_pool_rows

LIFECYCLE_SCHEMA = "rules-resident-lifecycle-v3"


def tensor_bytes(tensor):
    """A tensor's elements as bytes, without NumPy."""
    return bytes(tensor.detach().cpu().clone().untyped_storage())


class ReferencedBankError(ValueError):
    """A valid bank generation cannot be released while it is referenced."""


class ResidentGames:
    def __init__(
        self,
        decks,
        seeds,
        *,
        unused_pools=None,
        native_module=None,
        _initial_reset=True,
        device="cuda",
    ):
        import torch

        if not decks or len(decks) != len(seeds):
            raise ValueError("One initial deck pair and seed per row required")
        seeds = validate_seeds(seeds)
        unused_pools = normalize_unused_pool_rows(unused_pools, len(decks))
        self.batch = RulesBatch(
            self._cases(decks, unused_pools),
            module=native_module,
            slots=p.PHYSICAL_CAPACITY,
            tracing=False,
            device=device,
        )
        self.bridge = NativeDecisions(self.batch)
        self.device = self.batch.objects.device
        self.games = self.batch.games
        self._shared_identity = {
            name: hashlib.sha256(tensor_bytes(getattr(self.batch, name))).hexdigest()
            for name in self.batch.shared_tensor_names()
        }
        self.module = module(self.device.index)
        self.enabled = torch.ones(self.games, dtype=torch.bool, device=self.device)
        self.faults = torch.zeros(self.games, dtype=torch.int32, device=self.device)
        self.bank_ids = torch.zeros(self.games, dtype=torch.int64, device=self.device)
        self.bank_indices = torch.zeros_like(self.bank_ids)
        self.individual_indices = torch.full(
            (self.games, 2), -1, dtype=torch.int64, device=self.device
        )
        self.attempt_individual_indices = self.individual_indices.clone()
        self.seeds = torch.zeros_like(self.bank_ids)
        self.native_seeds = torch.zeros_like(self.bank_ids)
        self.initial_shuffled = torch.zeros_like(self.enabled)
        # Last reset attempt: bank, index, original full seed ID, native fault.
        self.reset_attempts = torch.zeros(
            (self.games, 4), dtype=torch.int64, device=self.device
        )
        self.old_requests = torch.empty(
            self.games, dtype=torch.int32, device=self.device
        )
        self.banks, self.current_bank, self.next_bank = {}, None, 1
        self.history = None
        self.frame = None
        self._zero = pointers(
            [
                [v.data_ptr(), row_bytes(v)]
                for v in (
                    self.bridge.meta,
                    self.bridge.records,
                    self.bridge.offers,
                    self.bridge.members,
                    self.bridge.edges,
                    self.bridge.casting.state,
                    self.bridge.casting.lease,
                    *self.bridge.mana.semantic_tensors().values(),
                    self.bridge.activation.lease,
                    self.bridge.scalar.proliferate_history,
                )
            ],
            self.device,
        )
        identity = self.install_bank(decks, unused_pools=unused_pools)
        # The actual constructor world is this unshuffled template even if the
        # first reset is rejected. Never describe it as a successfully seeded game.
        self.bank_ids.fill_(identity)
        self.bank_indices.copy_(
            torch.arange(self.games, dtype=torch.int64, device=self.device)
        )
        if _initial_reset:
            self.reset_from_bank(
                self.bank_indices.clone(),
                torch.tensor(seeds, dtype=torch.int64, device=self.device),
                self.enabled.clone(),
                bank_id=identity,
            )

    @staticmethod
    def _cases(decks, unused_pools=None):
        unused_pools = normalize_unused_pool_rows(unused_pools, len(decks))
        result = []
        for index, pair in enumerate(decks):
            if any(len(deck) > 64 for deck in pair):
                raise ValueError(
                    "This resident layout admits40 through64 cards per player"
                )
            pools = None if unused_pools is None else unused_pools[index]
            case = initial_case(pair, 0, unused_pools=pools, chooser=0)
            if len(case["objects"]) > p.PHYSICAL_CAPACITY:
                raise ValueError(
                    "Complete deck and unused pool exceed resident physical capacity"
                )
            result.append(case)
        return result

    def _native_rows(self):
        return {
            k: v
            for k, v in self.batch.tensors().items()
            if k not in self.batch.shared_tensor_names()
        }

    def install_bank(self, decks, *, unused_pools=None, replace=False):
        if self.current_bank is not None and not replace:
            raise ValueError("Use replace=True for a new bank generation")
        if not decks:
            raise ValueError("Nonempty deck bank required")
        unused_pools = normalize_unused_pool_rows(unused_pools, len(decks))
        templates = RulesBatch(
            self._cases(decks, unused_pools),
            module=self.batch.module,
            slots=p.PHYSICAL_CAPACITY,
            tracing=False,
            device=self.device,
        )
        reserve_payment_inputs(templates)
        images = {
            k: v
            for k, v in templates.tensors().items()
            if k not in templates.shared_tensor_names()
        }
        for k, target in self._native_rows().items():
            if (
                images[k].shape[1:] != target.shape[1:]
                or images[k].dtype != target.dtype
            ):
                raise ValueError(
                    "Deck bank exceeds fixed lifecycle tensor layout: " + k
                )
        copy = pointers(
            [
                [v.data_ptr(), images[k].data_ptr(), row_bytes(v)]
                for k, v in self._native_rows().items()
            ],
            self.device,
        )
        return self._register_bank(
            dict(
                images=images,
                copy=copy,
                decks=deepcopy(decks),
                unused_pools=deepcopy(unused_pools),
            )
        )

    def _register_bank(self, bank):
        identity = self.next_bank
        self.next_bank += 1
        self.banks[identity] = bank
        self.current_bank = identity
        return identity

    def install_individual_bank(self, decks, *, unused_pools=None, replace=False):
        from mtgai.rules.individual_bank import prepare

        if self.current_bank is not None and not replace:
            raise ValueError("Use replace=True for a new bank generation")
        pools = [None] * len(decks) if unused_pools is None else unused_pools
        return self._register_bank(prepare(self, decks, pools))

    def _vector(self, value, dtype, name):
        return device_vector(
            value, device=self.device, dtype=dtype, size=self.games, name=name
        )

    def reset_from_bank(self, indices, seeds, mask, *, bank_id=None):
        import torch

        self._vector(indices, torch.int64, "bank indices")
        self._vector(seeds, torch.int64, "reset seeds")
        self._vector(mask, torch.bool, "reset mask")
        identity = self.current_bank if bank_id is None else bank_id
        if identity not in self.banks:
            raise ValueError("Unknown bank generation")
        bank = self.banks[identity]
        if bank.get("kind") == "individual-v1":
            raise ValueError("Use the independent per-seat bank reset interface")
        self.old_requests.copy_(self.bridge.meta[:, p.META["request"]])
        self.faults.masked_fill_(mask, 0)
        self.module.launch(
            "lifecycle_reset",
            [
                bank["copy"],
                len(self._native_rows()),
                self._zero,
                self._zero.shape[0],
                indices,
                len(bank["decks"]),
                seeds,
                self.native_seeds,
                self.old_requests,
                self.bridge.episodes,
                mask,
                self.faults,
                self.games,
            ],
            self.games * 128,
            threads=128,
        )
        self._finish_reset(identity, indices, seeds, mask)

    def reset_from_individual_bank(self, indices, seeds, mask, *, bank_id=None):
        import torch

        from mtgai.rules.individual_bank import KIND

        if (
            not isinstance(indices, torch.Tensor)
            or indices.device != self.device
            or indices.dtype != torch.int64
            or indices.shape != (self.games, 2)
            or not indices.is_contiguous()
        ):
            raise ValueError(
                "Individual reset requires contiguous CUDA int64[B,2] indices"
            )
        self._vector(seeds, torch.int64, "reset seeds")
        self._vector(mask, torch.bool, "reset mask")
        identity = self.current_bank if bank_id is None else bank_id
        if type(identity) is not int or identity not in self.banks:
            raise ValueError("Unknown individual bank generation")
        bank = self.banks[identity]
        if bank.get("kind") != KIND:
            raise ValueError("Individual reset requires an individual bank")
        self.old_requests.copy_(self.bridge.meta[:, p.META["request"]])
        self.faults.masked_fill_(mask, 0)
        individual = bank["individual"]
        self.module.launch(
            "lifecycle_individual_reset",
            [
                bank["copy"],
                len(self._native_rows()),
                self._zero,
                self._zero.shape[0],
                bank["object_copy"],
                len(bank["object_copy"]),
                self.batch.headers,
                self.batch.subscriptions,
                individual["subscriptions"],
                individual["counts"],
                len(bank["decks"]),
                individual["objects"].shape[1],
                individual["subscriptions"].shape[1],
                indices,
                seeds,
                self.native_seeds,
                self.old_requests,
                self.bridge.episodes,
                mask,
                self.faults,
                self.games,
                self.batch.slots,
                len(a.H),
                a.H["subscription_count"],
                a.H["outside_format"],
                a.H["outside_complete"],
                a.SUBSCRIPTIONS,
                len(a.SUB),
                a.SUB["source"],
                a.SUB["controller"],
                a.F["owner"],
                a.F["controller"],
                a.OUTSIDE_FORMAT["SANCTIONED_SIDEBOARD"],
            ],
            self.games * 128,
            threads=128,
        )
        paired = torch.full_like(self.bank_indices, -1)
        self._finish_reset(identity, paired, seeds, mask, individual=indices)

    def _finish_reset(self, identity, indices, seeds, mask, *, individual=None):
        import torch

        valid = mask & (self.faults == 0)
        if self.history is not None:
            self.history.errors.masked_fill_(valid, 0)
        self.module.launch(
            "lifecycle_epoch",
            [
                self.bridge.meta,
                len(p.META),
                p.META["request"],
                self.old_requests,
                self.bridge.episodes,
                self.enabled,
                self.faults,
                valid,
                self.games,
            ],
            self.games,
        )
        valid &= self.faults == 0
        self.batch.module.launch(
            "rules_initial_shuffle",
            [
                self.batch.headers,
                self.batch.objects,
                self.batch.turn_objects,
                self.native_seeds,
                valid,
                self.games,
                self.batch.slots,
            ],
            self.games,
        )
        self.bank_ids.copy_(torch.where(valid, identity, self.bank_ids))
        self.bank_indices.copy_(torch.where(valid, indices, self.bank_indices))
        chosen = (
            torch.full_like(self.individual_indices, -1)
            if individual is None
            else individual
        )
        self.individual_indices.copy_(
            torch.where(valid[:, None], chosen, self.individual_indices)
        )
        self.attempt_individual_indices.copy_(
            torch.where(mask[:, None], chosen, self.attempt_individual_indices)
        )
        self.seeds.copy_(torch.where(valid, seeds, self.seeds))
        self.initial_shuffled |= valid
        for column, value in enumerate((identity, indices, seeds, self.faults)):
            self.reset_attempts[:, column].copy_(
                torch.where(mask, value, self.reset_attempts[:, column])
            )
        self.frame = None

    def incident_initialization(self, row):
        identity, index = int(self.bank_ids[row]), int(self.bank_indices[row])
        bank = self.banks[identity]
        if bank.get("kind") == "individual-v1":
            from mtgai.rules.individual_bank import selected_initialization

            selected = selected_initialization(
                bank, self.individual_indices[row].cpu().tolist()
            )
        else:
            selected = dict(
                decks=deepcopy(bank["decks"][index]),
                unused_pools=None
                if bank["unused_pools"] is None
                else deepcopy(bank["unused_pools"][index]),
            )
        shuffled = bool(self.initial_shuffled[row])
        seed = int(self.seeds[row])
        return dict(
            kind="native-shuffle-v1" if shuffled else "resident-template-v1",
            **selected,
            seed=seed if shuffled else None,
            seed_schema=SEED_SCHEMA,
            native_seed=native_seed(seed) if shuffled else None,
        )

    def incident_reset_attempt(self, row):
        identity, index, seed, fault = self.reset_attempts[row].cpu().tolist()
        if not fault:
            return None
        bank = self.banks[identity]
        result = dict(
            bank_id=identity,
            bank_index=index,
            seed=seed,
            fault=fault,
            # This is an explicit simulator-truth export, never policy input.
            bank_decks=deepcopy(bank["decks"]),
            bank_unused_pools=deepcopy(bank["unused_pools"]),
            mutation="rejected-before-copy",
        )
        if bank.get("kind") == "individual-v1":
            result.update(
                bank_kind=bank["kind"],
                bank_indices=self.attempt_individual_indices[row].cpu().tolist(),
            )
            result.pop("bank_index")
        return result

    def pause(self, mask):
        import torch

        self._vector(mask, torch.bool, "pause mask")
        self.enabled &= ~mask
        self.frame = None

    def observe(self):
        if self.frame is None:
            raw = self.bridge.prepare()
            self.frame = dict(raw)
            self._apply_observation_faults()
        return self.frame

    def _apply_observation_faults(self):
        import torch

        if self.history is not None:
            self.faults.copy_(
                torch.where(self.history.errors != 0, self.history.errors, self.faults)
            )
        ready = self.enabled & (self.faults == 0)
        self.frame["status"].copy_(
            torch.where(
                self.faults != 0, 3, torch.where(ready, self.frame["status"], 0)
            )
        )
        self.frame["errors"].copy_(
            torch.where(self.faults != 0, self.faults.long(), self.frame["errors"])
        )
        self.frame["candidate_mask"] &= ready[:, None]
        # A failed attempt must not inherit an old terminal world's reward.
        self.frame["rewards"].masked_fill_((self.faults != 0)[:, None], 0)

    def step_selected(self, indices, mask=None, *, observed=None):
        import torch

        frame = self.observe()
        if mask is None:
            mask = frame["status"] == 1
        self._vector(mask, torch.bool, "selection mask")
        self.bridge.select(
            indices,
            mask & self.enabled & (self.faults == 0),
            observed=frame if observed is None else observed,
        )
        self.frame = None

    def advance(self, budget=64):
        self.observe()
        active = self.enabled & (self.faults == 0)
        self.bridge.advance(budget, active=active)
        self.frame = None

    def enable_history(self, capacity):
        if self.history is not None and bool(self.history.leased.any()):
            raise ValueError("Cannot replace leased history")
        old = self.history
        self.history = FrameHistory(self.observe(), capacity)
        if old is not None:
            self.history.next_id.copy_(old.next_id)

    def capture_history_mask(self, mask):
        if self.history is None:
            raise ValueError("Enable history before capture")
        result = self.history.capture(self.observe(), mask)
        self.frame = None
        return result

    def historical_observe_masked(self, ids, mask):
        if self.history is None:
            raise ValueError("Enable history before querying")
        return self.history.observe(ids, mask)

    def release_history_mask(self, ids, mask):
        if self.history is None:
            raise ValueError("Enable history before release")
        return self.history.release(ids, mask)

    def release_bank(self, identity):
        if identity not in self.banks:
            raise ValueError("Unknown bank generation")
        if (
            identity == self.current_bank
            or bool((self.bank_ids == identity).any())
            or bool(
                (
                    (self.reset_attempts[:, 0] == identity)
                    & (self.reset_attempts[:, 3] != 0)
                ).any()
            )
        ):
            raise ReferencedBankError("Bank still owns active rows or is current")
        del self.banks[identity]

    def memory_bytes(self):
        return dict(
            native=self.batch.storage_bytes(),
            policy=self.bridge.memory_bytes(),
            bank_images=sum(
                v.numel() * v.element_size()
                for bank in self.banks.values()
                for v in (
                    *bank["images"].values(),
                    *bank.get("individual", {}).values(),
                )
            ),
            history=0 if self.history is None else self.history.memory_bytes(),
            lifecycle=sum(
                v.numel() * v.element_size()
                for v in [
                    self.enabled,
                    self.faults,
                    self.bank_ids,
                    self.bank_indices,
                    self.individual_indices,
                    self.attempt_individual_indices,
                    self.seeds,
                    self.native_seeds,
                    self.initial_shuffled,
                    self.reset_attempts,
                    self.old_requests,
                    self._zero,
                    *[bank["copy"] for bank in self.banks.values()],
                    *[
                        bank["object_copy"]
                        for bank in self.banks.values()
                        if "object_copy" in bank
                    ],
                ]
            ),
        )

    def source_identity(self):
        names = (
            "policy_resident.py",
            "individual_bank.py",
            "card_abilities.py",
            "policy_history.py",
            "policy_lifecycle.py",
            "policy_decisions.py",
            "policy_projection.py",
            "policy_casting.py",
            "announcement_query.py",
            "policy_mana.py",
            "policy_resolution_funding.py",
            "convoke_query.py",
            "policy_resolution_payments.py",
            "resolution_payments.py",
            "policy_mana_schema.py",
            "policy_mana_roles.py",
            "policy_mana_roles.json",
            "mana_resources.py",
            "bundled_funding.py",
            "locked_mana_consumption.py",
            "locked_completion.py",
            "locked_route_compatibility.py",
            "spell_costs.py",
            "policy_spell_x.py",
            "policy_spell_costs.py",
            "spell_costs.py",
            "policy_spell_cost_options.py",
            "policy_activation.py",
            "live_grants.py",
            "policy_granted_activation.py",
            "policy_resolution.py",
            "resolution_casting.py",
            "policy_entry.py",
            "policy_scalar.py",
            "policy_creature_types.py",
            "announcement_query.py",
            "policy_damage.py",
            "policy_order.py",
            "policy_modes.py",
            "policy_surveil.py",
            "policy_priority.py",
            "policy_schema.py",
            "policy_capacity.py",
            "schema.py",
            "batch.py",
            "positions.py",
            "chance_seeds.py",
        )
        here = Path(__file__).parent
        paths = [
            here / name if (here / name).exists() else here / "cuda" / name
            for name in names
        ]
        return dict(
            native=self.batch.module.source_evidence,
            policy=self.bridge.module.source_evidence,
            lifecycle=self.module.source_evidence,
            shared_tables=dict(self._shared_identity),
            host={
                path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                for path in paths
            },
        )

    def _persistent(self):
        return dict(
            **{
                name: getattr(self.bridge, name)
                for name in (
                    "meta",
                    "records",
                    "offers",
                    "formats",
                    "episodes",
                )
            },
            **self.bridge.mana.semantic_tensors(),
            casting=self.bridge.casting.state,
            casting_requests=self.bridge.casting.requests,
            casting_players=self.bridge.casting.players,
            casting_targeted=self.bridge.casting.targeted,
            casting_bindings=self.bridge.casting.bindings,
            casting_invoices=self.bridge.casting.bound_invoices,
            casting_lease=self.bridge.casting.lease,
            casting_domain=self.bridge.casting.domain,
            casting_target_domain=self.bridge.casting.target_domain,
            casting_target_invoices=self.bridge.casting.target_bound_invoices,
            casting_participant_domain=self.bridge.casting.participant_domain,
            activation_requests=self.bridge.activation.requests,
            activation_players=self.bridge.activation.players,
            activation_sources=self.bridge.activation.sources,
            activation_lease=self.bridge.activation.lease,
            activation_domain=self.bridge.activation.domain,
            scalar_proliferate_history=self.bridge.scalar.proliferate_history,
            enabled=self.enabled,
            faults=self.faults,
            bank_ids=self.bank_ids,
            bank_indices=self.bank_indices,
            individual_indices=self.individual_indices,
            attempt_individual_indices=self.attempt_individual_indices,
            seeds=self.seeds,
            initial_shuffled=self.initial_shuffled,
            reset_attempts=self.reset_attempts,
        )

    def state_dict(self):
        """Explicit checkpoint boundary, not a step-path state readback."""

        def cpu(values):
            return {k: v.detach().cpu().clone() for k, v in values.items()}

        frame = self.observe()
        return dict(
            schema=LIFECYCLE_SCHEMA,
            source=self.source_identity(),
            capacity=capacity_contract(),
            games=self.games,
            native=cpu(self._native_rows()),
            policy=cpu(self._persistent()),
            frame=cpu(frame),
            banks={
                identity: dict(
                    decks=deepcopy(bank["decks"]),
                    unused_pools=deepcopy(bank["unused_pools"]),
                    images=cpu(bank["images"]),
                    **(
                        dict(kind=bank["kind"], individual=cpu(bank["individual"]))
                        if "kind" in bank
                        else {}
                    ),
                )
                for identity, bank in self.banks.items()
            },
            current_bank=self.current_bank,
            next_bank=self.next_bank,
            history=None if self.history is None else self.history.state_dict(),
        )

    def load_state_dict(self, state):
        """Stage/validate layout and leases before committing a complete restore."""
        import torch

        if (
            state.get("schema") != LIFECYCLE_SCHEMA
            or state.get("source") != self.source_identity()
            or state.get("capacity") != capacity_contract()
            or state.get("games") != self.games
        ):
            raise ValueError("Resident checkpoint source or layout changed")

        def stage(values, targets):
            if set(values) != set(targets):
                raise ValueError("Resident checkpoint tensor inventory changed")
            prepared = {}
            for name, target in targets.items():
                value = values[name]
                if (
                    not isinstance(value, torch.Tensor)
                    or value.shape != target.shape
                    or value.dtype != target.dtype
                ):
                    raise ValueError("Resident checkpoint tensor changed: " + name)
                prepared[name] = value.to(self.device).clone()
            return prepared

        native = stage(state["native"], self._native_rows())
        policy = stage(state["policy"], self._persistent())
        frame = stage(state["frame"], self.bridge.projection.outputs)
        banks = {}
        for identity, saved in state["banks"].items():
            if type(identity) is not int or identity < 1 or not saved["decks"]:
                raise ValueError("Invalid saved deck bank identity")
            if saved.get("kind") == "individual-v1":
                from mtgai.rules.individual_bank import attach, prepare

                existing = self.banks.get(identity)
                same = (
                    existing is not None
                    and existing.get("kind") == saved["kind"]
                    and existing["decks"] == saved["decks"]
                    and existing["unused_pools"] == saved.get("unused_pools")
                )
                expected = (
                    existing
                    if same
                    else prepare(self, saved["decks"], saved["unused_pools"])
                )
                images = stage(saved["images"], expected["images"])
                individual = stage(saved["individual"], expected["individual"])
                if any(
                    not torch.equal(v, expected["images"][k]) for k, v in images.items()
                ) or any(
                    not torch.equal(v, expected["individual"][k])
                    for k, v in individual.items()
                ):
                    raise ValueError(
                        "Saved individual bank differs from declared decks and pools"
                    )
                banks[identity] = attach(
                    self, saved["decks"], saved["unused_pools"], images, individual
                )
                continue
            if "kind" in saved:
                raise ValueError("Unknown saved deck bank kind")
            # Reconstruct the declared initial-only images, and compare every
            # saved byte before installing their pointer table. Never replay play.
            existing = self.banks.get(identity)
            if (
                existing is not None
                and existing["decks"] == saved["decks"]
                and existing["unused_pools"] == saved.get("unused_pools")
            ):
                # Reuse the immutable, already admitted constructor image. The
                # saved bytes still receive the exact same full comparison.
                targets = existing["images"]
            else:
                expected = RulesBatch(
                    self._cases(saved["decks"], saved.get("unused_pools")),
                    module=self.batch.module,
                    slots=p.PHYSICAL_CAPACITY,
                    tracing=False,
                    device=self.device,
                )
                reserve_payment_inputs(expected)
                targets = {
                    k: v
                    for k, v in expected.tensors().items()
                    if k not in expected.shared_tensor_names()
                }
            images = stage(saved["images"], targets)
            if any(not torch.equal(v, targets[k]) for k, v in images.items()):
                raise ValueError(
                    "Saved bank differs from its declared initial decks and unused pools"
                )
            banks[identity] = dict(
                decks=deepcopy(saved["decks"]),
                unused_pools=deepcopy(saved.get("unused_pools")),
                images=images,
                copy=pointers(
                    [
                        [v.data_ptr(), images[k].data_ptr(), row_bytes(v)]
                        for k, v in self._native_rows().items()
                    ],
                    self.device,
                ),
            )
        if (
            state["current_bank"] not in banks
            or type(state["next_bank"]) is not int
            or state["next_bank"] <= max(banks)
        ):
            raise ValueError("Invalid deck bank generation sequence")
        for row, identity in enumerate(policy["bank_ids"].cpu().tolist()):
            if identity not in banks:
                raise ValueError("Resident row refers to a missing bank")
            bank = banks[identity]
            if bank.get("kind") == "individual-v1":
                chosen = policy["individual_indices"][row].cpu().tolist()
                if int(policy["bank_indices"][row]) != -1 or any(
                    not 0 <= index < len(bank["decks"]) for index in chosen
                ):
                    raise ValueError("Resident individual ownership indices changed")
            elif bool((policy["individual_indices"][row] != -1).any()):
                raise ValueError("Paired resident row has individual ownership")
        for identity, index, seed, fault in policy["reset_attempts"].cpu().tolist():
            if fault and identity not in banks:
                raise ValueError("Rejected reset refers to a missing bank")
        history = None
        if state["history"] is not None:
            history = FrameHistory(
                self.bridge.projection.outputs, state["history"]["capacity"]
            )
            history.load_state_dict(state["history"])
        for name, value in native.items():
            self._native_rows()[name].copy_(value)
        for name, value in policy.items():
            self._persistent()[name].copy_(value)
        # Projection outputs retain their stable storage addresses after restore.
        for name, value in frame.items():
            self.bridge.projection.outputs[name].copy_(value)
        self.banks, self.current_bank, self.next_bank = (
            banks,
            state["current_bank"],
            state["next_bank"],
        )
        self.history = history
        # Proposer/legality scratch is derived, not part of a checkpoint. Rebuild
        # it before another selection, including source abilities during payment.
        self.frame = None
        self.observe()

    def close(self):
        self.bridge.close()
