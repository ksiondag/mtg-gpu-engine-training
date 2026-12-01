"""Authoritative device-only announcement preflight; no world copies or restores.

Requests are proposals, never claims of legality. A result is accepted/error/mode;
waits and unsupported cases remain visible rather than silently becoming actions.
Zero-kind rows are unused proposal slots and return unaccepted/no error.
"""

from mtgai.rules import schema as a
from mtgai.rules.policy_capacity import CAST_TARGET_CAPACITY

INVOICE = a.fields(
    "generic",
    "white",
    "blue",
    "black",
    "red",
    "green",
    "colorless",
    "hybrid_mask",
    "hybrid_count",
)


ACTIVATION_COMPONENT = a.fields("primary", "secondary", "loyalty_x")
# Two consecutive columns in the caller's private source lease.
ACTIVATION_SELECTOR = a.fields("request", "component")

MANA = a.fields("color", "amount", "restriction", "red_bonus", "sacrifice")

CAST_TARGET_SELECTOR = a.fields("request", "role", "frozen_roles")

CONSUMPTION = a.fields(
    "spell",
    "origin",
    "types",
    "allow_none",
    "allow_not_hand_spell",
    "allow_noncreature_spell",
    "allow_planeswalker_spell",
    *(
        "unrestricted_" + color
        for color in ("white", "blue", "black", "red", "green", "colorless")
    ),
    *(
        f"lot{index}_{field}"
        for index in range(a.RESTRICTED_MANA_LOTS)
        for field in (*a.RESTRICTED_MANA, "allowed_amount")
    ),
)


def query(
    batch,
    requests,
    players,
    staged,
    *,
    out=None,
    invoices=None,
    mana=None,
    consumption=None,
    payments=None,
    restricted_spends=None,
    scan_targets=False,
    scan_participants=False,
    selected_source=None,
    selected_participant=None,
    selected_activation=None,
    selected_spell_cost=None,
    choices=None,
    requested_source=None,
    selected_cast=None,
    cast_prefix=None,
):
    """Capture native CAST/nonmana-ACTIVATE invoices; generic=-1 is unavailable.

    Invoices capture the native selected payable cost, including actual any-type
    permission, while native lock headers retain the original selected total.
    Admission validates selected timing/targets/cost, not affordability.
    scan_targets fills an ordinary primary-target admission witness in requests.
    scan_participants finds a native selected-cost proposal and then a complete
    admission witness, including independent primary targets when declared.
    This provisional participant is never the model's actual choice.
    selected_source=(device state, column) queries each possible target for that
    announcement row, without changing either requests or the gameplay world.
    selected_participant=(kind, device state, column) substitutes each physical
    slot into the native movement-union (kind="movement") or explicit hand-card
    (kind="discard") words and runs the complete ordinary or staged preflight.
    kind="tap_first" varies the first member using the certified second as an
    existence witness (borrowing the old first on collision); kind="tap_second"
    fixes the actual first and varies the remaining member. Actual completion
    still revalidates both distinct model choices. Other choices are supplied.
    selected_activation=(device state, first column) reads consecutive request-row
    and ACTIVATION_COMPONENT words. Primary choices prove a complete secondary
    witness, secondary choices freeze the actual first role, and loyalty_x
    choices certify each X0..255 with a native primary-target witness. Results
    have max(256, slots+2) rows. This private component query never mutates requests.
    Staged acceptance certifies the selected cost, never payment affordability.
    requested_source=(device int32 matrix, column) explicitly asks this game's
    rows only when that field is nonzero. Unasked rows return the same neutral
    unaccepted/error0/current-mode result and unavailable captured facts as unused
    zero-kind rows; they are never legality claims. Default callers query all rows.
    consumption captures the selected CAST/nonmana ACTIVATE's exact native
    payment context, named restriction permissions, current unrestricted pool
    and physical lots/allowed amounts. Its shape is (games, request_count,33).
    Unavailable facts are all-1. Atomic admission retains full-payment validation;
    staged admission certifies eligibility without affordability. No allocations,
    prospective source production or locked PAY_COST context are included.
    This capture excludes invoices, mana and all choice-expansion options.
    selected_spell_cost=(device state, column) reads consecutive request-row and
    frozen-target-role-mask words. Row0 is the additional mana branch; rows1..159
    bind physical sacrifice/Behold participants. choices receives independent
    complete native-certified witnesses; rejected rows are zero. Invoices are
    per candidate, never a minimum across branches. Funding must aggregate all
    accepted candidates before source admission. This query neither chooses a
    model target nor discloses an eligible private card. Actual commands retain
    complete native authority. It requires the shared CAST target-prelude service.
    """
    # selected_cast carries a request/role/frozen-prefix triple. CAST choices
    # include live stack-instance operands; ACTIVATE retains its primary query.
    # cast_prefix gives admission the actual already-chosen prefix for its one
    # selected request, so repeated prepare cannot overwrite previous decisions.
    torch = batch.torch
    device = batch.objects.device
    if requests.ndim != 3 or requests.shape[0] != batch.games:
        raise ValueError("One request batch per native game required")
    request_count = requests.shape[1]
    count = request_count
    if selected_source is not None:
        count = batch.slots + 2
    if selected_participant is not None:
        count = batch.slots
    if selected_activation is not None:
        count = max(256, batch.slots + 2)
    if selected_cast is not None:
        count = CAST_TARGET_CAPACITY
        if batch.slots + 2 + a.QUEUE > count:
            raise ValueError("CAST target domain exceeds explicit query capacity")
    if selected_spell_cost is not None:
        count = batch.slots
    if not 1 <= request_count <= max(
        CAST_TARGET_CAPACITY, batch.slots * 6
    ) or requests.shape[2] != len(a.ANNOUNCEMENT):
        raise ValueError("Query exceeds the bounded per-game proposal capacity")
    if out is None:
        out = torch.empty((batch.games, count, 3), dtype=torch.int32, device=device)
    for name, value, shape, dtype in (
        (
            "requests",
            requests,
            (batch.games, request_count, len(a.ANNOUNCEMENT)),
            torch.int32,
        ),
        ("players", players, (batch.games, request_count), torch.int32),
        ("staged", staged, (batch.games, request_count), torch.bool),
        ("outcomes", out, (batch.games, count, 3), torch.int32),
    ):
        if (
            value.shape != shape
            or value.dtype != dtype
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid device query " + name)
    if invoices is not None and (
        invoices.shape != (batch.games, count, len(INVOICE))
        or invoices.dtype != torch.int32
        or invoices.device != device
        or not invoices.is_contiguous()
    ):
        raise ValueError("Invalid device query invoices")
    if mana is not None and (
        invoices is not None
        or mana.shape != (batch.games, count, len(MANA))
        or mana.dtype != torch.int32
        or mana.device != device
        or not mana.is_contiguous()
    ):
        raise ValueError("Invalid or ambiguous device mana query")
    if consumption is not None and (
        selected_spell_cost is not None
        or choices is not None
        or cast_prefix is not None
        or selected_cast is not None
        or invoices is not None
        or mana is not None
        or scan_targets
        or scan_participants
        or selected_source is not None
        or selected_participant is not None
        or selected_activation is not None
        or consumption.shape != (batch.games, request_count, len(CONSUMPTION))
        or consumption.dtype != torch.int32
        or consumption.device != device
        or not consumption.is_contiguous()
    ):
        raise ValueError("Invalid or ambiguous device consumption query")
    if payments is not None and (
        payments.ndim != 3
        or payments.shape[0] != batch.games
        or payments.shape[2] != len(a.PAYMENT_SOURCE)
        or not 0 <= payments.shape[1] <= 2147483647
        or payments.numel() > 2147483647
        or payments.dtype != torch.int32
        or payments.device != device
        or not payments.is_contiguous()
    ):
        raise ValueError("Invalid device query payment proposals")
    if restricted_spends is not None and (
        restricted_spends.ndim != 3
        or restricted_spends.shape[0] != batch.games
        or restricted_spends.shape[2] != len(a.RESTRICTED_SPEND)
        or not 0 <= restricted_spends.shape[1] <= 2147483647
        or restricted_spends.numel() > 2147483647
        or restricted_spends.dtype != torch.int32
        or restricted_spends.device != device
        or not restricted_spends.is_contiguous()
    ):
        raise ValueError("Invalid device query restricted payment proposals")
    target_query = 4 if scan_participants else 1 if scan_targets else 0
    selected, stride, offset = out, 0, 0
    if (scan_targets or scan_participants) and (
        mana is not None
        or selected_source is not None
        or selected_participant is not None
        or selected_activation is not None
    ):
        raise ValueError(
            "Target admission cannot combine mana capture or target selection"
        )
    if selected_source is not None:
        selected, offset = selected_source
        if (
            scan_targets
            or scan_participants
            or selected_participant is not None
            or selected_activation is not None
            or invoices is not None
            or mana is not None
            or selected.ndim != 2
            or selected.shape[0] != batch.games
            or selected.dtype != torch.int32
            or selected.device != device
            or not selected.is_contiguous()
            or type(offset) is not int
            or not 0 <= offset < selected.shape[1]
        ):
            raise ValueError("Invalid target-selection source lease")
        target_query, stride = 2, selected.shape[1]
    if selected_participant is not None:
        if (
            not isinstance(selected_participant, tuple)
            or len(selected_participant) != 3
            or selected_participant[0]
            not in ("movement", "discard", "tap_first", "tap_second")
            or selected_source is not None
            or selected_activation is not None
            or scan_targets
            or scan_participants
            or mana is not None
        ):
            raise ValueError("Invalid selected-participant query contract")
        kind, selected, offset = selected_participant
        if (
            selected.ndim != 2
            or selected.shape[0] != batch.games
            or selected.dtype != torch.int32
            or selected.device != device
            or not selected.is_contiguous()
            or type(offset) is not int
            or not 0 <= offset < selected.shape[1]
        ):
            raise ValueError("Invalid selected-participant source lease")
        target_query = {"movement": 3, "discard": 5, "tap_first": 7, "tap_second": 8}[
            kind
        ]
        stride = selected.shape[1]
    if selected_activation is not None:
        if not isinstance(selected_activation, tuple) or len(selected_activation) != 2:
            raise ValueError("Invalid activation component selector contract")
        selected, offset = selected_activation
        if (
            scan_targets
            or scan_participants
            or selected_source is not None
            or selected_participant is not None
            or invoices is not None
            or mana is not None
            or selected.ndim != 2
            or selected.shape[0] != batch.games
            or selected.dtype != torch.int32
            or selected.device != device
            or not selected.is_contiguous()
            or type(offset) is not int
            or not 0 <= offset < selected.shape[1] - 1
        ):
            raise ValueError("Invalid activation component source lease")
        target_query, stride = 9, selected.shape[1]
    if selected_cast is not None or cast_prefix is not None:
        if (selected_cast is not None and cast_prefix is not None) or any(
            value is not None
            for value in (
                selected_source,
                selected_participant,
                selected_activation,
                mana,
                selected_spell_cost,
                choices,
            )
        ):
            raise ValueError("Ambiguous CAST target query contract")
        if selected_cast is not None and (scan_targets or scan_participants):
            raise ValueError("CAST target selection cannot be admission")
        if cast_prefix is not None and not (scan_targets or scan_participants):
            raise ValueError("CAST prefix requires target admission")
        contract = selected_cast if selected_cast is not None else cast_prefix
        if not isinstance(contract, tuple) or len(contract) != 2:
            raise ValueError("Invalid CAST target selector contract")
        selected, offset = contract
        if (
            selected.ndim != 2
            or selected.shape[0] != batch.games
            or selected.dtype != torch.int32
            or selected.device != device
            or not selected.is_contiguous()
            or type(offset) is not int
            or not 0 <= offset <= selected.shape[1] - len(CAST_TARGET_SELECTOR)
        ):
            raise ValueError("Invalid CAST target prefix lease")
        stride = selected.shape[1]
        if selected_cast is not None:
            target_query = 12
    if selected_spell_cost is not None:
        if not isinstance(selected_spell_cost, tuple) or len(selected_spell_cost) != 2:
            raise ValueError("Invalid spell-cost selector contract")
        selected, offset = selected_spell_cost
        if (
            scan_targets
            or scan_participants
            or selected_source is not None
            or selected_participant is not None
            or selected_activation is not None
            or mana is not None
            or consumption is not None
            or selected_cast is not None
            or cast_prefix is not None
            or selected.ndim != 2
            or selected.shape[0] != batch.games
            or selected.dtype != torch.int32
            or selected.device != device
            or not selected.is_contiguous()
            or type(offset) is not int
            or not 0 <= offset < selected.shape[1] - 1
        ):
            raise ValueError("Invalid spell-cost source lease")
        target_query, stride = 13, selected.shape[1]
    if choices is not None and (
        selected_spell_cost is None
        or choices.shape != (batch.games, count, len(a.ANNOUNCEMENT))
        or choices.dtype != torch.int32
        or choices.device != device
        or not choices.is_contiguous()
    ):
        raise ValueError("Invalid native spell-cost witnesses")
    if selected_spell_cost is not None and choices is None:
        raise ValueError("Spell-cost query requires independent candidate witnesses")
    if choices is not None:
        choice_start = choices.data_ptr()
        choice_end = choice_start + choices.numel() * choices.element_size()
        for value in (
            requests,
            players,
            staged,
            out,
            invoices,
            selected,
            payments,
            restricted_spends,
        ):
            if value is None:
                continue
            start = value.data_ptr()
            end = start + value.numel() * value.element_size()
            if choice_start < end and start < choice_end:
                raise ValueError(
                    "Native spell-cost witnesses must not overlap query inputs"
                )
    requested, requested_stride, requested_offset = out, 0, 0
    if requested_source is not None:
        if not isinstance(requested_source, tuple) or len(requested_source) != 2:
            raise ValueError("Invalid query requested-source contract")
        requested, requested_offset = requested_source
        if (
            requested.ndim != 2
            or requested.shape[0] != batch.games
            or requested.dtype != torch.int32
            or requested.device != device
            or not requested.is_contiguous()
            or type(requested_offset) is not int
            or not 0 <= requested_offset < requested.shape[1]
        ):
            raise ValueError("Invalid query requested-source lease")
        requested_stride = requested.shape[1]
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(
            0,
            payments=payments,
            **(
                {}
                if restricted_spends is None
                else {"restricted_spends": restricted_spends}
            ),
        )
        + [
            requests,
            players,
            staged,
            out,
            out if invoices is None else invoices,
            int(invoices is not None),
            choices
            if choices is not None
            else consumption
            if consumption is not None
            else out
            if mana is None
            else mana,
            2 if consumption is not None else int(mana is not None),
            requested,
            requested_stride,
            requested_offset,
            target_query,
            selected,
            stride,
            offset,
            request_count,
            count,
        ],
        batch.games * count,
    )
    return out
