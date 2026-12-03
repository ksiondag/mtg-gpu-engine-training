"""Linear individual templates and explicit two-seat native composition layout.

Installation and checkpoint validation are host boundaries. Runtime selection
stays on CUDA and never constructs or caches a Cartesian bank of matchups.
"""

from copy import deepcopy

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.batch import RulesBatch
from mtgai.rules.card_abilities import initial_subscription_prefix, subscriptions
from mtgai.rules.card_catalog import load_catalog
from mtgai.rules.policy_lifecycle import pointers, row_bytes
from mtgai.rules.policy_resolution_payments import reserve_payment_inputs
from mtgai.rules.positions import initial_case, object_rows

KIND = "individual-v1"
OBJECT_IMAGES = ("objects", "stats", "combat", "turn_objects")
# Native count packet: main cards, physical cards, subscriptions, prefix, pool known.
COUNT_WORDS = 5


def decode_upload(
    printings, lengths, device, unused_printings=None, unused_lengths=None
):
    """Explicit installation boundary; never used to read runtime choices."""
    import torch

    if (
        not isinstance(printings, torch.Tensor)
        or printings.device != device
        or printings.dtype not in (torch.int32, torch.int64)
        or printings.ndim != 2
        or printings.shape[0] < 1
        or printings.shape[1] != 64
        or not isinstance(lengths, torch.Tensor)
        or lengths.device != device
        or lengths.dtype not in (torch.int32, torch.int64)
        or lengths.shape != printings.shape[:1]
    ):
        raise ValueError(
            "Individual bank requires CUDA integer[K,64] and integer[K] lengths"
        )
    cards, sizes = printings.cpu().tolist(), lengths.cpu().tolist()
    if any(
        not 40 <= n <= 64 or any(row[n:]) for row, n in zip(cards, sizes, strict=True)
    ):
        raise ValueError("Invalid padded individual Limited decks")
    decks = [row[:n] for row, n in zip(cards, sizes, strict=True)]
    if unused_printings is None and unused_lengths is None:
        return decks, [None] * len(decks)
    if (
        not isinstance(unused_printings, torch.Tensor)
        or unused_printings.device != device
        or unused_printings.dtype not in (torch.int32, torch.int64)
        or unused_printings.ndim != 2
        or unused_printings.shape[0] != len(decks)
        or not isinstance(unused_lengths, torch.Tensor)
        or unused_lengths.device != device
        or unused_lengths.dtype not in (torch.int32, torch.int64)
        or unused_lengths.shape != printings.shape[:1]
    ):
        raise ValueError(
            "Individual unused pools require CUDA integer[K,N] and integer[K] lengths"
        )
    cards, sizes = unused_printings.cpu().tolist(), unused_lengths.cpu().tolist()
    if any(
        not -1 <= n <= unused_printings.shape[1] or any(row if n == -1 else row[n:])
        for row, n in zip(cards, sizes, strict=True)
    ):
        raise ValueError("Invalid padded individual unused pools")
    return decks, [
        None if n == -1 else row[:n] for row, n in zip(cards, sizes, strict=True)
    ]


def catalog_cards(catalog):
    return {row[a.CARD["definition"]]: row for row in catalog[0]}


def initial_layout(decks, unused_pools, *, catalog=None):
    """Reuse the ordinary initializer; the bootstrap opponent is never installed."""
    if not decks or len(decks) != len(unused_pools):
        raise ValueError("One pool declaration per individual deck required")
    basic = [106526] * 40
    catalog = load_catalog() if catalog is None else catalog
    cases, slots, bound, counts = [], [], [], []
    for deck, pool in zip(decks, unused_pools, strict=True):
        case = initial_case(
            [deck, basic], 0, unused_pools=[pool, None], chooser=0, catalog=catalog
        )
        if len(case["objects"]) > p.PHYSICAL_CAPACITY:
            raise ValueError("Individual deck and pool cannot fit a legal opponent")
        objects = object_rows(case, catalog_cards(catalog))
        owned = [
            slot for slot, obj in enumerate(objects) if slot and obj[a.F["owner"]] == 0
        ]
        # Select rows from the same binding policy RulesBatch uses below.
        # Fresh library images defer battlefield listeners to native entry.
        defer = bool(case.get("opening"))
        rows = subscriptions(objects, defer_inactive_battlefield=defer)
        selected = [
            index
            for index, row in enumerate(rows)
            if objects[row[a.SUB["source"]]][a.F["owner"]] == 0
        ]
        prefix_end = len(
            initial_subscription_prefix(objects, defer_inactive_battlefield=defer)
        )
        prefix = sum(index < prefix_end for index in selected)
        counts.append(
            [len(deck), len(owned), len(selected), prefix, int(pool is not None)]
        )
        cases.append(case)
        slots.append(owned)
        bound.append(selected)
    return cases, slots, bound, counts


def neutral_case(*, catalog=None):
    """Admit a legal bootstrap before privately clearing its physical images."""
    basic = [106526] * 40
    case = initial_case([basic, basic], 0, chooser=0, catalog=catalog)
    return case


def attach(resident, decks, unused_pools, images, individual):
    native = resident._native_rows()
    if set(images) != set(native) or any(
        images[name].shape[1:] != target.shape[1:]
        or images[name].shape[0] != 1
        or images[name].dtype != target.dtype
        for name, target in native.items()
    ):
        raise ValueError("Individual base differs from native lifecycle layout")
    return dict(
        kind=KIND,
        decks=deepcopy(decks),
        unused_pools=deepcopy(unused_pools),
        images=images,
        individual=individual,
        copy=pointers(
            [
                [target.data_ptr(), images[name].data_ptr(), row_bytes(target)]
                for name, target in native.items()
            ],
            resident.device,
        ),
        object_copy=pointers(
            [
                [
                    native[name].data_ptr(),
                    individual[name].data_ptr(),
                    native[name].shape[2],
                ]
                for name in OBJECT_IMAGES
            ],
            resident.device,
        ),
    )


def prepare(resident, decks, unused_pools):
    import torch

    catalog = load_catalog()
    cases, slots, bound, counts = initial_layout(decks, unused_pools, catalog=catalog)
    templates = RulesBatch(
        cases,
        module=resident.batch.module,
        slots=p.PHYSICAL_CAPACITY,
        tracing=False,
        device=resident.device,
    )
    width = max(map(len, slots))
    subscription_width = max(1, max(map(len, bound)))
    rows = torch.arange(len(decks), dtype=torch.int64, device=resident.device)[:, None]
    selected = torch.tensor(
        [row + [0] * (width - len(row)) for row in slots],
        dtype=torch.int64,
        device=resident.device,
    )
    selected_subscriptions = torch.tensor(
        [row + [0] * (subscription_width - len(row)) for row in bound],
        dtype=torch.int64,
        device=resident.device,
    )
    individual = {
        name: getattr(templates, name)[rows, selected].clone() for name in OBJECT_IMAGES
    }
    individual["subscriptions"] = templates.subscriptions[
        rows, selected_subscriptions
    ].clone()
    individual["counts"] = torch.tensor(
        counts, dtype=torch.int32, device=resident.device
    )
    empty = RulesBatch(
        [neutral_case(catalog=catalog)],
        module=resident.batch.module,
        slots=p.PHYSICAL_CAPACITY,
        tracing=False,
        device=resident.device,
    )
    reserve_payment_inputs(empty)
    images = {
        name: value
        for name, value in empty.tensors().items()
        if name not in empty.shared_tensor_names()
    }
    # Keep all ordinary admission guards. Only this private image is blanked;
    # the reset preflight must succeed before it can enter any actual game.
    for name in ("objects", "stats", "combat"):
        # Slot zero carries ordinary unknown-value sentinels in stats.
        images[name][:, 1:].zero_()
    images["turn_objects"] = (
        empty.turn_objects[:, -1:, :].expand_as(empty.turn_objects).clone()
    )
    images["turn_objects"][:, 0, a.TURN_OBJECT["untap_allowed"]] = 1
    return attach(resident, decks, unused_pools, images, individual)


def selected_initialization(bank, indices):
    """Privileged incident provenance; never called on the per-decision path."""
    pools = [bank["unused_pools"][index] for index in indices]
    return dict(
        decks=[deepcopy(bank["decks"][index]) for index in indices],
        unused_pools=None if all(pool is None for pool in pools) else deepcopy(pools),
    )
