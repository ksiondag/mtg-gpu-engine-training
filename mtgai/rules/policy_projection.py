"""Builds the model's observation frames on the GPU; no rules or host readbacks."""

from functools import lru_cache
import os
from pathlib import Path
import time

from mtgai.rules import policy_mana_schema as mana_schema
from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.counter_selection import cuda_removal_codes
from mtgai.rules.policy_activation import coverage_source
from mtgai.rules.policy_activation_ordinals import (
    cuda_source as activation_ordinal_source,
)
from mtgai.rules.policy_casting import paid_coverage_source
from mtgai.rules.policy_creature_types import cuda_operands
from mtgai.rules.policy_entry import cuda_contexts as entry_contexts
from mtgai.rules.policy_granted_activation import (
    cuda_source as granted_activation_source,
)
from mtgai.rules.policy_mana_roles import cuda_source as mana_role_source
from mtgai.rules.policy_mana_schema import cuda_definitions as mana_definitions
from mtgai.rules.policy_resolution import cuda_contexts
from mtgai.rules.policy_resolution_payments import (
    definitions as resolution_payment_definitions,
)
from mtgai.rules.policy_spell_x import coverage_source as spell_x_coverage_source


def source():
    return (
        a.cuda_definitions()
        + p.damage_definitions()
        + p.entry_definitions()
        + "\n"
        + "\n".join(
            [f"#define PM_{name.upper()} {value}" for name, value in p.META.items()]
            + [f"#define CP_{name.upper()} {value}" for name, value in p.CAST.items()]
            + [
                f"#define AB_{name.upper()} {value}"
                for name, value in p.ANNOUNCEMENT_BINDING.items()
            ]
            + [
                f"#define AL_{name.upper()} {value}"
                for name, value in p.ANNOUNCEMENT_LEASE.items()
            ]
            + [
                f"#define PY_{name.upper()} {value}"
                for name, value in p.PAYMENT_DOMAIN.items()
            ]
            + [
                f"#define PD_COST_{name.upper()} {value}"
                for name, value in p.PARTICIPANT_DOMAIN.items()
            ]
            + [
                f"#define CP_TARGET_{name.upper()} {value}"
                for name, value in p.CAST_TARGET_STATE.items()
            ]
            + [
                f"#define PCT_{name.upper()} {value}"
                for name, value in p.CAST_TARGET_CONTEXT.items()
            ]
            + [
                f"#define LP_{name.upper()} {value}"
                for name, value in p.LOOK_PREFIX.items()
            ]
            + [
                f"#define PD_{name.upper()} {value}"
                for name, value in p.DISCARD_LEASE.items()
            ]
            + [
                f"#define PE_{name.upper()} {value}"
                for name, value in p.ENTRY_LEGEND_LEASE.items()
            ]
            + [
                f"#define PR_{name.upper()} {value}"
                for name, value in p.RESOLUTION_LEASE.items()
            ]
            + [
                f"#define CR_{name.upper()} {value}"
                for name, value in p.COPY_TARGET_LEASE.items()
            ]
            + [
                f"#define BS_{name.upper()} {value}"
                for name, value in p.BASIC_SEARCH_LEASE.items()
            ]
            + [
                f"#define PS_{name.upper()} {value}"
                for name, value in p.SCALAR_LEASE.items()
            ]
            + [
                f"#define SQ_{name.upper()} {value}"
                for name, value in p.SCALAR_DOMAIN.items()
            ]
            + [
                f"#define PQ_{name.upper()} {value}"
                for name, value in p.PROLIFERATE_DOMAIN.items()
            ]
            + [
                f"#define PL_{name.upper()} {value}"
                for name, value in p.PROLIFERATE_LEASE.items()
            ]
            + [
                f"#define PPR_{name.upper()} {value}"
                for name, value in p.PROLIFERATE_RECORDS.items()
            ]
            + [
                f"#define PT_{name.upper()} {value}"
                for name, value in p.TYPE_LEASE.items()
            ]
            + [
                f"#define PTR_{name.upper()} {value}"
                for name, value in p.TYPE_RECORDS.items()
            ]
            + [
                f"#define EC_{name.upper()} {value}"
                for name, value in p.ENTRY_CHOICE_LEASE.items()
            ]
            + [f"#define EC_WORDS {len(p.ENTRY_CHOICE_LEASE)}"]
            + [
                f"#define PO_{name.upper()} {value}"
                for name, value in p.OUTSIDE_DOMAIN.items()
            ]
            + [
                f"#define POR_{name.upper()} {value}"
                for name, value in p.OUTSIDE_RECORDS.items()
            ]
            + [
                f"#define RC_{name.upper()} {value}"
                for name, value in p.RESOLUTION_CAST_RECORDS.items()
            ]
            + [
                f"#define POLICY_RESOLUTION_CAST_PROFILE {p.RESOLUTION_CAST_PROFILE}",
                f"#define POLICY_GRAVEYARD_CAST_PROFILE {p.GRAVEYARD_CAST_PROFILE}",
                f"#define POLICY_EXILE_CAST_PROFILE {p.EXILE_CAST_PROFILE}",
            ]
            + [
                "#define RC_HEADER_FIELDS {"
                + ", ".join("H_" + name.upper() for name in p.RESOLUTION_CAST_HEADERS)
                + "}"
            ]
            + [f"#define PF_{name} {value}" for name, value in p.FAMILY.items()]
            + [
                f"#define PKW_{name} {value}"
                for name, value in p.SCALAR_KEYWORD_OPERANDS.items()
            ]
            + [f"#define PMODE_{name} {value}" for name, value in p.MODE.items()]
            + [
                f"#define PM_WORDS {len(p.META)}",
                f"#define PE_WORDS {len(p.ENTRY_LEGEND_LEASE)}",
                f"#define PR_WORDS {len(p.RESOLUTION_LEASE)}",
                f"#define PS_WORDS {len(p.SCALAR_LEASE)}",
                f"#define SQ_WORDS {len(p.SCALAR_DOMAIN)}",
                f"#define POLICY_SCALAR_VERSION {p.SCALAR_PROJECTION_VERSION}",
                f"#define POLICY_LOOK_KIND {p.LOOK_KIND}",
                f"#define POLICY_LOOK_VARIANTS {p.LOOK_VARIANTS}",
                f"#define CP_WORDS {len(p.CAST)}",
                f"#define AB_WORDS {len(p.ANNOUNCEMENT_BINDING)}",
                f"#define AL_WORDS {len(p.ANNOUNCEMENT_LEASE)}",
                f"#define PY_WORDS {len(p.PAYMENT_DOMAIN)}",
                f"#define PD_COST_WORDS {len(p.PARTICIPANT_DOMAIN)}",
                "#define BUNDLE_CONTEXT_WORDS 33",
                f"#define POLICY_COST_UNITS {p.COST_UNITS}",
                f"#define PD_WORDS {len(p.DISCARD_LEASE)}",
                f"#define POLICY_OFFERS {p.OFFERS}",
            ]
        )
        + "\n"
        + mana_definitions()
        + resolution_payment_definitions()
        + mana_role_source()
        + p.type_query_definitions()
        + cuda_operands()
        + cuda_removal_codes()
        + cuda_contexts()
        + entry_contexts()
        + "\n"
        + coverage_source()
        + activation_ordinal_source()
        + granted_activation_source()
        + paid_coverage_source()
        + spell_x_coverage_source()
        + "\n".join(
            f'\n#line 1 "rules/{name}"\n'
            + (Path(__file__).parent / "cuda" / name).read_text()
            for name in (
                "policy_damage_info.cuh",
                "payable_invoice.cuh",
                "policy_device.cuh",
                "policy_mana_provenance.cu",
                "spell_declaration_profiles.cuh",
                "policy_projection.cu",
                "policy_opening.cu",
                "policy_cleanup.cu",
                "policy_effect_discard.cu",
                "policy_entry_legend.cu",
                "policy_entry_choices.cu",
                "policy_resolution.cu",
                "policy_scalar.cu",
                "policy_proliferate.cu",
                "policy_outside.cu",
                "policy_creature_types.cu",
                "policy_damage.cu",
                "policy_target.cu",
                "policy_order.cu",
                "policy_modes.cu",
                "policy_surveil.cu",
                "policy_priority.cu",
                "policy_activation.cu",
                "policy_funding.cu",
                "bundled_funding.cuh",
                "bundled_funding.cu",
                "funding_demand.cuh",
                "policy_mana_admission.cu",
                "policy_resolution_cast.cu",
                "policy_resolution_funding.cu",
                "policy_casting.cu",
                "policy_mana.cu",
                "policy_resolution_payments.cu",
                "policy_resolution_nonmana.cu",
                "policy_spell_costs.cu",
                "policy_spell_cost_options.cu",
                "policy_spell_modes.cu",
                "policy_spell_x.cu",
                "policy_combat.cu",
                "policy_dispatch.cu",
            )
        )
    )


@lru_cache(maxsize=4)
def module(device):
    import torch

    from mtgai.cuda.module import KernelModule

    began = time.perf_counter()
    with torch.cuda.device(device):
        built = KernelModule(source())
    if os.environ.get("MTGAI_RULES_PROCESS_STATE"):
        from mtgai.rules.process_profile import record_work

        record_work(
            "policy_build",
            began,
            source_sha256=built.source_evidence["source_sha256"],
            cache_hit=built.timings["cubin_cache_hit"],
            timings=built.timings,
        )
    return built


class Projection:
    def __init__(self, batch):
        if batch.slots > p.PHYSICAL_CAPACITY:
            raise ValueError("Physical policy capacity exceeded")
        self.batch = batch
        self.empty_mana_chunks = batch.torch.zeros(
            (batch.games, mana_schema.CHUNKS, len(mana_schema.CHUNK)),
            dtype=batch.torch.int32,
            device=batch.objects.device,
        )
        self.module = module(batch.objects.device.index)
        self.indices = batch.torch.empty(
            (batch.games, p.PHYSICAL_CAPACITY),
            device=batch.objects.device,
            dtype=batch.torch.int32,
        )
        self.damage_info = batch.torch.zeros(
            (batch.games, len(p.DAMAGE_INFO)),
            dtype=batch.torch.int32,
            device=batch.objects.device,
        )
        shapes = dict(
            cards=((p.MODEL_TOKENS,), batch.torch.int64),
            features=((p.MODEL_TOKENS, 16), batch.torch.float32),
            token_mask=((p.MODEL_TOKENS,), batch.torch.bool),
            context=((16,), batch.torch.float32),
            candidate_cards=((p.OFFERS,), batch.torch.int64),
            candidate_features=((p.OFFERS, 16), batch.torch.float32),
            candidate_mask=((p.OFFERS,), batch.torch.bool),
            families=((p.OFFERS,), batch.torch.int64),
            sources=((p.OFFERS,), batch.torch.int64),
            handles=((p.OFFERS, 5), batch.torch.int32),
            seats=((), batch.torch.int64),
            status=((), batch.torch.int64),
            errors=((), batch.torch.int64),
            engine_steps=((), batch.torch.int64),
            episode_ids=((), batch.torch.int64),
            rewards=((2,), batch.torch.float32),
            decision_kind=((), batch.torch.int64),
            decision_ids=((), batch.torch.int64),
            semantic_decisions=((), batch.torch.int64),
            component_counts=((), batch.torch.int64),
            gameplay_draw_counts=((2,), batch.torch.int64),
        )
        self.outputs = {
            name: batch.torch.empty(
                (batch.games, *shape), device=batch.objects.device, dtype=dtype
            )
            for name, (shape, dtype) in shapes.items()
        }

    def tokenize(self, meta, records):
        batch = self.batch
        out = self.outputs
        self.module.launch(
            "policy_tokens",
            [
                batch.headers,
                batch.objects,
                batch.stats,
                batch.combat,
                batch.look_state,
                batch.stack,
                batch.turn_objects,
                batch.definitions,
                len(batch.definitions),
                meta,
                records,
                out["cards"],
                out["features"],
                out["token_mask"],
                self.indices,
                batch.games,
                batch.slots,
            ],
            batch.games * 512,
            threads=512,
        )

    def finish(
        self,
        meta,
        records,
        offers,
        formats,
        episodes,
        *,
        mana_chunks=None,
        mana_control=None,
        mana_reservations=None,
    ):
        batch = self.batch
        out = self.outputs
        self.module.launch(
            "policy_candidates",
            [
                batch.headers,
                batch.objects,
                batch.mana,
                batch.pending,
                batch.stack,
                batch.activations,
                len(batch.activations),
                records,
                meta,
                offers,
                self.damage_info,
                self.indices,
                formats,
                episodes,
                out["candidate_cards"],
                out["candidate_features"],
                out["candidate_mask"],
                out["families"],
                out["sources"],
                out["handles"],
                out["context"],
                out["seats"],
                out["status"],
                out["errors"],
                out["engine_steps"],
                out["episode_ids"],
                out["rewards"],
                out["decision_kind"],
                out["decision_ids"],
                out["semantic_decisions"],
                out["component_counts"],
                out["gameplay_draw_counts"],
                self.empty_mana_chunks if mana_chunks is None else mana_chunks,
                self.empty_mana_chunks if mana_control is None else mana_control,
                self.empty_mana_chunks
                if mana_reservations is None
                else mana_reservations,
                batch.restricted_mana,
                batch.games,
                batch.slots,
            ],
            batch.games * 256,
            threads=256,
        )
        return out

    def observe(self, meta, offers, records, formats, episodes):
        self.tokenize(meta, records)
        return self.finish(meta, records, offers, formats, episodes)

    def memory_bytes(self):
        return (
            self.empty_mana_chunks.numel() * self.empty_mana_chunks.element_size()
            + self.damage_info.numel() * self.damage_info.element_size()
            + self.indices.numel() * self.indices.element_size()
            + sum(t.numel() * t.element_size() for t in self.outputs.values())
        )
