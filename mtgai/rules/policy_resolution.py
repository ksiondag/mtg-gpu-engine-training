"""Model contexts for resolution choices and single-card searches.

These are encoder contexts, not new rule semantics. Unmapped producers remain
explicitly unsupported; native commands still own every choice and mutation.
"""

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.card_abilities import PROGRAMS


def may_contexts():
    """Return exact PC -> (model mode, accept family, APNAP order, damage).

    MAY itself has no universal model mode. Recognize only the existing
    optional search shape, source-counter payment, and APNAP wheel producers.
    """
    contexts = {}
    for pc, (op, first, second) in enumerate(PROGRAMS):
        if op == a.OP["MAY_PAY_SOURCE_COUNTER"]:
            if first == a.F["counters"] and second == 1:
                contexts[pc] = (p.MODE["OPTIONAL_COUNTER"], p.FAMILY["CONFIRM"], -1, 0)
        elif op == a.OP["MAY_PLAYER_APNAP"]:
            if first in (0, 1) and second == 0:
                contexts[pc] = (
                    p.MODE["PLAYER_MAY_WHEEL"],
                    p.FAMILY["SELECT"],
                    first,
                    0,
                )
        elif op == a.OP["MAY"] and first == second == 0 and pc + 1 < len(PROGRAMS):
            branch, accepted, declined = PROGRAMS[pc + 1]
            if branch != a.OP["BRANCH"] or not 0 <= accepted < len(PROGRAMS):
                continue
            search, profile, destination = PROGRAMS[accepted]
            if (
                search == a.OP["SEARCH_BASIC_LAND"]
                and destination == a.ZONE["battlefield"]
                and profile in (0, a.LIBRARY_SEARCH["LANDS_EVENT_DAMAGE"])
                and 0 <= declined < len(PROGRAMS)
                and PROGRAMS[declined][0] == a.OP["END"]
            ):
                contexts[pc] = (
                    p.MODE["OPTIONAL_SEARCH"],
                    p.FAMILY["CONFIRM"],
                    -1,
                    int(profile == a.LIBRARY_SEARCH["LANDS_EVENT_DAMAGE"]),
                )
    return contexts


def cuda_contexts():
    """Emit one fixed switch, with no runtime host reads."""
    cases = []
    for pc, (mode, accept, order, damage) in may_contexts().items():
        cases.extend(
            (
                f"case {pc}:",
                f"    mode = {mode};",
                f"    accept = {accept};",
                f"    order = {order};",
                f"    damage = {damage};",
                "    return true;",
            )
        )
    may = "\n".join(
        (
            "__device__ bool policy_may_context(int pc, int &mode, int &accept, "
            "int &order, int &damage) {",
            "    switch (pc) {",
            *("    " + case for case in cases),
            "    default:",
            "        return false;",
            "    }",
            "}",
        )
    )
    search_cases = []
    contexts = {
        pc: (a.CHOICE_KIND["BASIC_LAND_SEARCH"], mode, None)
        for pc, mode in basic_search_contexts().items()
    }
    contexts.update(typed_search_contexts())
    contexts.update(grave_private_search_contexts())
    contexts.update(group_search_contexts())
    contexts.update(distinct_search_contexts())
    contexts.update(creature_search_contexts())
    for pc, (kind, mode, _) in contexts.items():
        search_cases.extend(
            (f"    case {pc}:", f"        return kind == {kind} ? {mode} : 0;")
        )
    return (
        may
        + "\n"
        + cuda_named_cost_contexts()
        + "\n"
        + cuda_copy_target_contexts()
        + "\n"
        + cuda_resolution_cast_contexts()
        + "\n"
        + "\n".join(
            (
                "__device__ bool policy_group_search_kind(int kind) {",
                f"    return kind == {a.CHOICE_KIND['LAND_BATTLEFIELD_GROUP_SEARCH']} || "
                f"kind == {a.CHOICE_KIND['DISTINCT_BASIC_LAND_SEARCH']};",
                "}",
                "__device__ int policy_single_search_mode(int pc, int kind) {",
                "    switch (pc) {",
                *search_cases,
                "    default:",
                "        return 0;",
                "    }",
                "}",
            )
        )
    )


def basic_search_contexts():
    """Native basic-land PCs, with retained context determined by destination."""
    return {
        pc: p.MODE["LIBRARY_SEARCH"]
        if destination == a.ZONE["battlefield"]
        else p.MODE["BASIC_SEARCH"]
        for pc, (op, profile, destination) in enumerate(PROGRAMS)
        if op == a.OP["SEARCH_BASIC_LAND"]
        and profile == 0
        and destination in (0, a.ZONE["battlefield"])
    }


def typed_search_contexts():
    """Current single-card typed producers -> native kind, mode, old descriptor.

    The descriptor documents the model's choice grammar, not native legality or
    a model operand. Native options remain authoritative for all card qualities.
    Private, grouped, creature-type and graveyard profiles have other contracts.
    """
    profiles = {
        (a.CARD_TYPE["ENCHANTMENT"], 0): (a.CHOICE_KIND["ENCHANTMENT_SEARCH"], 2),
        (a.CARD_TYPE["PLANESWALKER"], a.ZONE["battlefield"]): (
            a.CHOICE_KIND["PLANESWALKER_SEARCH"],
            52,
        ),
        (a.CARD_TYPE["PLANESWALKER"], a.ZONE["library"]): (
            a.CHOICE_KIND["PLANESWALKER_SEARCH"],
            68,
        ),
        (a.LIBRARY_SEARCH["COLORLESS_CREATURE"], a.ZONE["hand"]): (
            a.CHOICE_KIND["COLORLESS_CREATURE_SEARCH"],
            5,
        ),
    }
    contexts = {}
    for pc, (op, profile, destination) in enumerate(PROGRAMS):
        if op != a.OP["SEARCH_BASIC_LAND"] or (profile, destination) not in profiles:
            continue
        kind, descriptor = profiles[profile, destination]
        contexts[pc] = (kind, p.MODE["LIBRARY_SEARCH"], descriptor)
    return contexts


def grave_private_search_contexts():
    """Current graveyard/private searches and their model grammar.

    Private descriptor0 has no fail-to-find; native empty libraries skip its
    menu. The native random-discard continuation is an environment operation.
    """
    profiles = {
        (a.CARD_TYPE["LAND"], a.ZONE["graveyard"]): (
            a.CHOICE_KIND["LAND_GRAVEYARD_SEARCH"],
            17,
        ),
        (0, a.ZONE["hand"]): (a.CHOICE_KIND["PRIVATE_CARD_SEARCH"], 0),
    }
    contexts = {}
    for pc, (op, profile, destination) in enumerate(PROGRAMS):
        if op != a.OP["SEARCH_BASIC_LAND"] or (profile, destination) not in profiles:
            continue
        kind, descriptor = profiles[profile, destination]
        contexts[pc] = (kind, p.MODE["LIBRARY_SEARCH"], descriptor)
    return contexts


def group_search_contexts():
    """Hexhaven's actual atomic staged-land producer and retained descriptor.

    Fblthp's truthful native atomic group has the separate mode37 contract in
    distinct_search_contexts; no intermediate hand movement is projected.
    """
    return {
        pc: (
            a.CHOICE_KIND["LAND_BATTLEFIELD_GROUP_SEARCH"],
            p.MODE["LIBRARY_SEARCH"],
            -208200,
        )
        for pc, (op, profile, destination) in enumerate(PROGRAMS)
        if op == a.OP["SEARCH_BASIC_LAND"]
        and profile == a.LIBRARY_SEARCH["LANDS_EVENT_DAMAGE"]
        and destination == a.ZONE["battlefield"]
    }


def distinct_search_contexts():
    """Fblthp's native atomic staged group, using mode 37 actions.

    Picks are not moved to hand: native library zones stay as they are and the
    staged selection is marked. Mode 37's extra candidate features stay zero.
    """
    return {
        pc: (
            a.CHOICE_KIND["DISTINCT_BASIC_LAND_SEARCH"],
            p.MODE["GROUPED_SEARCH"],
            None,
        )
        for pc, (op, profile, destination) in enumerate(PROGRAMS)
        if op == a.OP["SEARCH_BASIC_LAND"]
        and profile == a.LIBRARY_SEARCH["DISTINCT_BASIC_NAMES_X"]
        and destination == a.ZONE["hand"]
    }


def named_cost_contexts():
    """Native named-graveyard producer PCs; a positive mode is unsupported.

    This context binds the native declaration, not another implementation of
    payment legality. Options and staged lifetimes come from the native service.
    """
    return {
        pc: (name, count)
        for pc, (op, name, count) in enumerate(PROGRAMS)
        if op == a.OP["MAY_EXILE_SELF_AND_NAMED_GRAVEYARD"]
    }


def cuda_named_cost_contexts():
    cases = []
    for pc, (name, count) in named_cost_contexts().items():
        cases.extend(
            (
                f"    case {pc}:",
                f"        return name == {name} && count == {count};",
            )
        )
    return "\n".join(
        (
            "__device__ bool policy_named_cost_context(int pc, int name, int count) {",
            "    switch (pc) {",
            *cases,
            "    default:",
            "        return false;",
            "    }",
            "}",
        )
    )


def creature_search_contexts():
    """Actual canonical creature-type library profiles, using typed vocabulary.

    No positive old Sphinx producer existed. None records that there is no
    old-input equality descriptor; current native options own type legality.
    """
    canonical = {
        -identity
        for identity in range(
            a.CREATURE_TYPE_ID["FIRST"],
            a.CREATURE_TYPE_ID["FIRST"] + a.CREATURE_TYPE_ID["COUNT"],
        )
    }
    return {
        pc: (a.CHOICE_KIND["CREATURE_TYPE_SEARCH"], p.MODE["LIBRARY_SEARCH"], None)
        for pc, (op, profile, destination) in enumerate(PROGRAMS)
        if op == a.OP["SEARCH_BASIC_LAND"]
        and profile in canonical
        and destination == a.ZONE["battlefield"]
    }


def copy_target_contexts():
    """Actual native copy effect PCs; no optional/toggle/confirm UI fiction."""
    return tuple(
        pc
        for pc, (op, repeated, unused) in enumerate(PROGRAMS)
        if op == a.OP["COPY_EVENT_SPELL"] and repeated in (0, 1) and unused == 0
    )


def cuda_copy_target_contexts():
    return "\n".join(
        (
            "__device__ bool policy_copy_target_pc(int pc) {",
            "    switch (pc) {",
            *(
                line
                for pc in copy_target_contexts()
                for line in (f"    case {pc}:", "        return true;")
            ),
            "    default:",
            "        return false;",
            "    }",
            "}",
        )
    )


def resolution_cast_contexts():
    return {
        pc: a.CHOICE_KIND[
            "RESOLUTION_COPY_CAST"
            if op == a.OP["CAST_CARD_COPIES_BUDGET"]
            else "RESOLUTION_CAST"
        ]
        for pc, (op, _, unused) in enumerate(PROGRAMS)
        if op in (a.OP["EXILE_TOP_OPTIONAL_CAST"], a.OP["CAST_CARD_COPIES_BUDGET"])
        and unused == 0
    }


def cuda_resolution_cast_contexts():
    return "\n".join(
        (
            "__device__ bool policy_resolution_cast_context(int pc, int kind) {",
            "    switch (pc) {",
            *(
                line
                for pc, kind in resolution_cast_contexts().items()
                for line in (f"    case {pc}:", f"        return kind == {kind};")
            ),
            "    default:",
            "        return false;",
            "    }",
            "}",
        )
    )
