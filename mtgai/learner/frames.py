"""Checks on engine observations before the policy reads them.

A malformed observation for one game marks that game as failed (status 3)
with an error code, so the others keep playing. Wrong shapes or types are a
bug in the whole batch and raise. Command handles stay with the engine; the
model only sees :data:`MODEL_KEYS`.
"""

import torch

FEATURES = 16
MODEL_KEYS = (
    "cards",
    "features",
    "token_mask",
    "context",
    "candidate_cards",
    "candidate_features",
    "candidate_mask",
)
ROW_ERRORS = {
    -1001: "Hidden/padding tokens must be zero",
    -1002: "Invalid decision seat",
    -1003: "Decision has no legal semantic candidates",
    -1004: "Nonfinite observation",
    -1005: "Unknown row status",
    -1006: "Invalid true terminal rewards",
    -1007: "Terminal seat rewards must be zero-sum",
    -1008: "Card outside the policy vocabulary",
    -1009: "Terminal row retains an engine error",
    -1010: "Invalid semantic decision metadata",
    -1011: "Invalid bounded constructor cursor",
    -1012: "Invalid public partial assignment",
    -1013: "Constructor did not make forward progress",
    -1014: "Invalid public committed combat roles",
    -1015: "Invalid public committed combat relation",
    -1017: "Invalid atomic surveil constructor",
    -1018: "Invalid atomic damage constructor",
    -1019: "Invalid or unsupported atomic payment constructor",
}
SEMANTIC_KEYS = (
    "decision_kind",
    "decision_ids",
    "semantic_decisions",
    "component_counts",
)


def require_semantic_metadata(frame):
    if not all(k in frame for k in SEMANTIC_KEYS):
        raise RuntimeError("Engine observation lacks semantic decision metadata")
    b = frame["cards"].shape[0]
    for key in SEMANTIC_KEYS:
        value = frame[key]
        if (
            value.shape != (b,)
            or value.dtype != torch.int64
            or value.device != frame["cards"].device
        ):
            raise ValueError("Invalid semantic transport " + key)


def validate_frame(frame, *, cuda=True, isolate=False, printing_ids=None):
    b, t = frame["cards"].shape
    a = frame["candidate_cards"].shape[1]
    if min(b, t, a) < 1:
        raise ValueError("Empty batch/token/candidate capacity")
    shapes = dict(
        cards=(b, t),
        features=(b, t, FEATURES),
        token_mask=(b, t),
        context=(b, FEATURES),
        candidate_cards=(b, a),
        candidate_features=(b, a, FEATURES),
        candidate_mask=(b, a),
        families=(b, a),
        sources=(b, a),
        seats=(b,),
        episode_ids=(b,),
        status=(b,),
        rewards=(b, 2),
        errors=(b,),
        engine_steps=(b,),
    )
    for key, shape in shapes.items():
        value = frame[key]
        if tuple(value.shape) != shape or (cuda and not value.is_cuda):
            raise ValueError(f"Invalid {key} tensor: {value.shape}, {value.device}")
    if (
        frame["token_mask"].dtype != torch.bool
        or frame["candidate_mask"].dtype != torch.bool
    ):
        raise ValueError("Masks must be boolean")
    for key in (
        "cards",
        "candidate_cards",
        "families",
        "sources",
        "seats",
        "episode_ids",
        "status",
        "errors",
        "engine_steps",
    ):
        if frame[key].dtype != torch.int64:
            raise ValueError("Expected int64 " + key)
    for key in ("features", "context", "candidate_features", "rewards"):
        if frame[key].dtype != torch.float32:
            raise ValueError("Expected float32 " + key)
    handles = frame["handles"]
    if (
        handles.ndim != 3
        or tuple(handles.shape[:2]) != (b, a)
        or handles.dtype != torch.int32
        or (cuda and not handles.is_cuda)
    ):
        raise ValueError("Invalid opaque command handles")
    if any(key in frame for key in SEMANTIC_KEYS):
        require_semantic_metadata(frame)
    return validate_values(frame, isolate=isolate, printing_ids=printing_ids)


def invalid_atomic_surveil_rows(frame):
    """Resolution projection1: only TOP/GRAVE in SURVEIL21, no generic kind3."""
    q = frame["candidate_features"]
    legal = frame["candidate_mask"]
    prefix = q[:, :, 12:16]
    initial = (prefix == 0).all(-1)
    cursor, total = q[:, :, 13], q[:, :, 14]
    partial = (
        (cursor == 1)
        & (total == 2)
        & (q[:, :, 15] == 3)
        & (q[:, :, 12] >= 0)
        & (q[:, :, 12] <= 1)
        & (q[:, :, 12] == q[:, :, 12].round())
    )
    # After both destinations are TOP, native SURVEIL2 offers the retained
    # first-card ordering. A single ordering may be admitted by native outcomes.
    ordering = (
        (q[:, :, 0] == 32)
        & (q[:, :, 12] == 0)
        & (cursor == 2)
        & (total == 2)
        & (q[:, :, 15] == 3)
        & (legal.sum(-1) <= 2)[:, None]
    )
    valid = (
        ((q[:, :, 0] == 32) | (q[:, :, 0] == 33))
        & (q[:, :, 0] == frame["families"])
        & (q[:, :, 3] == 21)
        & (q[:, :, 1] > 0)
        & (q[:, :, 1] <= frame["cards"].shape[1])
        & (initial | partial | ordering)
    )
    # All currently offered destinations belong to the same chosen prefix.
    high = torch.where(legal.unsqueeze(-1), prefix, -torch.inf).amax(1)
    low = torch.where(legal.unsqueeze(-1), prefix, torch.inf).amin(1)
    return (~valid & legal).any(-1) | (high != low).any(-1) | ~legal.any(-1)


def invalid_atomic_damage_rows(frame):
    """Kind4/projection2 structure, including simultaneous damage sources.

    Cursor/count cover the whole native packet sequence, while reserved/total
    describe the current source. Public recipient annotations may aggregate
    several sources; they cannot reconstruct that source's reservation ledger.
    """
    q, legal = frame["candidate_features"], frame["candidate_mask"]
    size, tokens = frame["cards"].shape
    first = legal.long().argmax(-1)
    common = q.gather(1, first[:, None, None].expand(-1, 1, 16)).squeeze(1)
    reserved, cursor, count = common[:, 12], common[:, 13], common[:, 14]
    remaining = common[:, 5] + common[:, 6]
    total = reserved + remaining
    unary = count == 1
    stable = torch.cat((q[:, :, :5], q[:, :, 7:]), -1)
    expected = torch.cat((common[:, :5], common[:, 7:]), -1)
    valid_menu = (
        (stable == expected[:, None]).all(-1)
        & (q == q.round()).all(-1)
        & (q[:, :, 0] == 8)
        & (frame["families"] == 8)
        & (q[:, :, 3] == 56)
        & (q[:, :, 4] == 0)
        & (q[:, :, 11] == 0)
        & (q[:, :, 15] == 2)
        & (q[:, :, 5] >= 0)
        & (q[:, :, 6] >= 0)
        & (q[:, :, 5] + q[:, :, 6] == remaining[:, None])
    )
    amounts = q[:, :, 5].long().clamp(0, 255)
    multiplicity = torch.zeros(size, 256, dtype=torch.int32, device=q.device)
    multiplicity.scatter_add_(1, amounts, legal.to(torch.int32))
    prior_source = frame["sources"].gather(1, first[:, None]).squeeze(1)
    bad = (
        ~legal.any(-1)
        | (~valid_menu & legal).any(-1)
        | ((frame["sources"] != prior_source[:, None]) & legal).any(-1)
        | (multiplicity > 1).any(-1)
        | (total < 1)
        | (total > 255)
        | (reserved < 0)
        | (reserved > total)
        | (count < 1)
        | (count > 32)
        | (cursor < 0)
        | (cursor >= count)
        | (unary & ((legal.sum(-1) != 1) | (common[:, 6] != 0)))
    )

    def token(index):
        slot = (index.long().clamp(1, tokens) - 1)[:, None]
        visible = frame["token_mask"].gather(1, slot).squeeze(1)
        printing = frame["cards"].gather(1, slot).squeeze(1)
        facts = (
            frame["features"].gather(1, slot[:, :, None].expand(-1, 1, 16)).squeeze(1)
        )
        valid = (index > 0) & (index <= tokens) & visible & (printing > 0)
        return valid & (facts[:, 1] == 3), printing, facts

    current_index, next_index, source_index = common[:, 1], common[:, 2], common[:, 10]
    source_valid, _, _ = token(source_index)
    current_valid, current_printing, current = token(current_index)
    next_valid, _, following = token(next_index)
    player_source = (prior_source == -1) | (prior_source == -2)
    current_player = (current_index == 0) & player_source
    current_valid &= prior_source > 0
    printing = torch.where(current_player, 0, current_printing)
    source_relation = torch.where(current_player, 0, current[:, 0])
    target_relation_valid = torch.where(
        next_index > 0,
        common[:, 8] == following[:, 0],
        (common[:, 8] == 0) | (common[:, 8] == 1),
    )
    bad |= (
        ~source_valid
        | ~(current_valid | current_player)
        | (((frame["candidate_cards"] != printing[:, None]) & legal).any(-1))
        | (common[:, 7] != source_relation)
        | ~target_relation_valid
        | ~(
            ((next_index > 0) & next_valid & (common[:, 9] == 1))
            | ((next_index == 0) & (common[:, 9] == 2))
        )
        | (unary & (current_index != next_index))
        | (
            current_player
            & (common[:, 8] != (-prior_source - 1 != frame["seats"]).float())
        )
    )
    extra = frame["features"][:, :, 15]
    selected = extra > 0
    valid_extra = (
        frame["token_mask"]
        & (frame["features"][:, :, 1] == 3)
        & (extra == extra.round())
    )
    bad |= (extra < 0).any(-1) | (selected & ~valid_extra).any(-1)
    return bad


def invalid_atomic_mana_payment_rows(frame):
    """Check the declared kind5 mana-plan grammar, not native affordability.

    COUNTER_PAY29/OPTIONAL_PAY38 expose DECLINE6/PAY30 with one shared
    (remaining, cursor, total, version2) prefix. Native unit capacity is31.
    Nonmana ward54/83 prefixes use a separate typed guard below.
    """
    q = frame["candidate_features"]
    legal = frame["candidate_mask"]
    first = legal.long().argmax(-1)
    common = q[torch.arange(len(q), device=q.device), first]
    cursor, total = common[:, 13], common[:, 14]
    mode = common[:, 3]
    family = frame["families"]
    bad = (
        ~((mode == 29) | (mode == 38))
        | (cursor < 0)
        | (total < cursor)
        | (total > 31)
        | (cursor != cursor.round())
        | (total != total.round())
    )
    malformed = (
        ((family != 6) & (family != 30))
        | (q[:, :, 0] != family)
        | (q[:, :, 3] != mode[:, None])
        | (q[:, :, 12] != (total - cursor)[:, None])
        | (q[:, :, 13] != cursor[:, None])
        | (q[:, :, 14] != total[:, None])
        | (q[:, :, 15] != 2)
        | ((family == 30) & (q[:, :, 5] != cursor[:, None]))
        | ((family == 6) & ((q[:, :, 5] != 0) | (q[:, :, 6] != 0)))
    )
    return bad | (malformed & legal).any(-1)


def invalid_nonmana_payment_rows(frame):
    """Ward discard54 and sacrifice83, without rechecking native legality.

    Discard has no partial prefix. Sacrifice uses (remaining, total, cursor,
    version1), with at most three visible selected permanents. Only the full
    prefix offers CONFIRM12; its earlier factors offer SELECT5 instead.
    """
    q, legal = frame["candidate_features"], frame["candidate_mask"]
    first = legal.long().argmax(-1)
    common = q[torch.arange(len(q), device=q.device), first]
    mode, total, cursor = common[:, 3], common[:, 13], common[:, 14]
    discard = mode == 54
    family = frame["families"]
    selecting = (discard[:, None] & (family == 28)) | (
        ~discard[:, None] & (family == 5)
    )
    source = q[:, :, 1]
    indices = (source.long() - 1).clamp(0, frame["cards"].shape[1] - 1)
    visible = frame["token_mask"].gather(1, indices)
    printing = frame["cards"].gather(1, indices)
    zone = frame["features"][:, :, 1].gather(1, indices)
    chosen = frame["features"][:, :, 15]
    previously_selected = chosen.gather(1, indices)
    wrong_source = (
        (source < 1)
        | (source > frame["cards"].shape[1])
        | (source != source.round())
        | ~visible
        | (printing != frame["candidate_cards"])
        | (zone != torch.where(discard[:, None], 2, 3))
        | (previously_selected != 0)
    )
    discard_menu = ((family == 28) | (family == 6)) & (q[:, :, 12:16] == 0).all(-1)
    sacrifice_menu = (
        (
            (family == 6)
            | ((family == 5) & (cursor < total)[:, None])
            | ((family == 12) & (cursor == total)[:, None])
        )
        & (q[:, :, 12] == (total - cursor)[:, None])
        & (q[:, :, 13] == total[:, None])
        & (q[:, :, 14] == cursor[:, None])
        & (q[:, :, 15] == 1)
    )
    malformed = (
        (q[:, :, 0] != family)
        | (q[:, :, 3] != mode[:, None])
        | ~torch.where(discard[:, None], discard_menu, sacrifice_menu)
        | (selecting & wrong_source)
    )
    selected = chosen == 1
    bad_sacrifice = (
        (total < 1)
        | (total > 3)
        | (total != total.round())
        | (cursor < 0)
        | (cursor > total)
        | (cursor != cursor.round())
        | ((chosen != 0) & (chosen != 1)).any(-1)
        | (selected.sum(-1) != cursor)
        | (selected & (~frame["token_mask"] | (frame["features"][:, :, 1] != 3))).any(
            -1
        )
    )
    return (
        ~((mode == 54) | (mode == 83))
        | torch.where(discard, (chosen != 0).any(-1), bad_sacrifice)
        | (malformed & legal).any(-1)
    )


def invalid_atomic_payment_rows(frame):
    q, legal = frame["candidate_features"], frame["candidate_mask"]
    first = legal.long().argmax(-1)
    mode = q[torch.arange(len(q), device=q.device), first, 3]
    return torch.where(
        (mode == 54) | (mode == 83),
        invalid_nonmana_payment_rows(frame),
        invalid_atomic_mana_payment_rows(frame),
    )


def validate_values(frame, *, isolate=False, printing_ids=None):
    b = frame["cards"].shape[0]
    # Shape/dtype/device errors affect the whole transport and stay fatal. A
    # malformed individual row can be excluded without fabricating its outcome
    # or preventing independent well-formed rows from collecting decisions.
    faults = torch.zeros(b, device=frame["cards"].device, dtype=torch.int64)

    def fault(code, mask):
        nonlocal faults
        faults = torch.where(mask & (faults == 0), code, faults)

    hidden = ~frame["token_mask"]
    fault(
        -1001,
        ((frame["cards"] != 0) & hidden).any(-1)
        | ((frame["features"] != 0) & hidden.unsqueeze(-1)).any(-1).any(-1),
    )
    deciding = frame["status"] == 1
    fault(-1002, deciding & ((frame["seats"] < 0) | (frame["seats"] > 1)))
    fault(-1003, deciding & ~frame["candidate_mask"].any(-1))
    for key in ("features", "context", "candidate_features", "rewards"):
        fault(-1004, ~torch.isfinite(frame[key]).flatten(1).all(-1))
    fault(-1005, (frame["status"] < 0) | (frame["status"] > 3))
    completed = frame["status"] == 2
    valid_reward = (
        (frame["rewards"] == -1) | (frame["rewards"] == 0) | (frame["rewards"] == 1)
    ).all(-1)
    fault(-1006, completed & ~valid_reward)
    fault(-1007, completed & (frame["rewards"].sum(-1) != 0))
    fault(-1009, completed & (frame["errors"] != 0))
    if all(key in frame for key in SEMANTIC_KEYS):
        kind = frame["decision_kind"]
        construct = deciding & ((kind == 1) | (kind == 2))
        fault(
            -1010,
            (kind < 0)
            | (kind > 5)
            | (frame["semantic_decisions"] < 0)
            | (frame["component_counts"] < 0)
            | (deciding & (frame["decision_ids"] < 0)),
        )
        fault(-1017, deciding & (kind == 3) & invalid_atomic_surveil_rows(frame))
        fault(-1018, deciding & (kind == 4) & invalid_atomic_damage_rows(frame))
        fault(-1019, deciding & (kind == 5) & invalid_atomic_payment_rows(frame))
        cursor = frame["candidate_features"][:, :, 13]
        total = frame["candidate_features"][:, :, 14]
        bad = (
            (cursor < 0)
            | (total < 0)
            | (cursor > total)
            | (total > frame["cards"].shape[1])
            | (cursor != cursor.round())
            | (total != total.round())
        )
        fault(-1011, construct & (bad & frame["candidate_mask"]).any(-1))
        assignment = frame["features"][:, :, 15]
        bad = (
            (assignment < 0)
            | (assignment > frame["cards"].shape[1] + 2)
            | (assignment != assignment.round())
        )
        fault(-1012, construct & (bad & frame["token_mask"]).any(-1))
        role = frame["features"][:, :, 13]
        bad = (
            (role < 0)
            | (role > 15)
            | (role != role.round())
            | ((role != 0) & (role.remainder(2) != 1))
        )
        fault(-1014, (bad & frame["token_mask"]).any(-1))
        relation = frame["features"][:, :, 14]
        bad = (
            (relation < 0)
            | (relation > frame["cards"].shape[1] + 1)
            | (relation != relation.round())
        )
        fault(-1015, (bad & frame["token_mask"]).any(-1))
    if printing_ids is not None:
        for key in ("cards", "candidate_cards"):
            ids = frame[key]
            indices = torch.searchsorted(printing_ids, ids.contiguous())
            unknown = (indices >= len(printing_ids)) | (
                printing_ids[indices.clamp_max(len(printing_ids) - 1)] != ids
            )
            fault(-1008, unknown.any(-1))
    if not isolate:
        if faults.any():
            row = int((faults != 0).nonzero()[0])
            raise ValueError(ROW_ERRORS[int(faults[row])])
        return frame
    invalid = faults != 0
    return dict(
        frame,
        status=torch.where(invalid, 3, frame["status"]),
        errors=torch.where(invalid, faults, frame["errors"]),
        validation_errors=faults,
    )


def model_inputs(frame):
    return {key: frame[key] for key in MODEL_KEYS}


def structured_prior(families, sources, mask):
    """Uniform family -> uniform source within family -> uniform operands.

    Group identities do not enter policy features. Equivalent engine encodings
    must already be collapsed to one semantic candidate by the boundary.
    """
    same_family = families.unsqueeze(2) == families.unsqueeze(1)
    same_source = same_family & (sources.unsqueeze(2) == sources.unsqueeze(1))
    legal = mask.unsqueeze(1) & mask.unsqueeze(2)
    same_family &= legal
    same_source &= legal
    indices = torch.arange(mask.shape[1], device=mask.device)
    earlier = indices[None, :] < indices[:, None]
    first_family = mask & ~(same_family & earlier).any(-1)
    first_source = mask & ~(same_source & earlier).any(-1)
    n_family = first_family.sum(-1, keepdim=True).clamp_min(1)
    n_source = (same_family & first_source.unsqueeze(1)).sum(-1).clamp_min(1)
    n_operand = same_source.sum(-1).clamp_min(1)
    return mask.float() / (n_family * n_source * n_operand)
