"""Compile source-property liveness from effect programs; no host rule execution."""

from mtgai.rules import schema as abi


def source_requirements(programs):
    """Two int32 mask words per entry/continuation, including all branch paths."""
    result = []
    for start in range(len(programs)):
        pending, seen, mask = [start], set(), 0
        while pending:
            pc = pending.pop()
            if pc in seen or not 0 <= pc < len(programs):
                continue
            seen.add(pc)
            opcode, first, second = programs[pc]
            if opcode == abi.OP["MODIFY_SOURCE_ENTRY_POWER"]:
                mask |= 1 << abi.SOURCE_PROPERTY["ENTRY_SUBJECT_POWER"]
            if opcode == abi.OP["READ_ENTRY_SUBJECT_MOUNTAIN"]:
                mask |= 1 << abi.SOURCE_PROPERTY["ENTRY_SUBJECT_MOUNTAIN"]
            if opcode in (
                abi.OP["COPY_SOURCE_TOKEN"],
                abi.OP["COPY_SOURCE_TOKEN_DELAYED"],
            ):
                mask |= (1 << abi.F["definition"]) | (1 << abi.F["token"])
                mask |= 1 << abi.SOURCE_PROPERTY["COPY_LAYER"]
            if opcode == abi.OP["COPY_SOURCE_COUNTERS_TARGET"]:
                for field in range(abi.F["counters"], abi.F["finality_counters"] + 1):
                    mask |= 1 << field
            if opcode == abi.OP["SHUFFLE_SOURCE_OWNER_LIBRARY"]:
                mask |= 1 << abi.F["owner"]
            if opcode == abi.OP["READ_COUNTER"] and 0 <= first < len(abi.FIELDS):
                mask |= 1 << first
            if opcode in (
                abi.OP["DAMAGE_OPPONENT"],
                abi.OP["DAMAGE_EACH_PLAYER"],
                abi.OP["DAMAGE_TARGET"],
                abi.OP["DAMAGE_TARGET_CHOSEN_X"],
                abi.OP["DAMAGE_TARGET_RESULT"],
                abi.OP["DAMAGE_OPPOSING_CREATURES_PLANESWALKERS"],
                abi.OP["DAMAGE_CREATURES_EXCEPT_CONTROLLER_TOKENS"],
                abi.OP["DAMAGE_TOP_PLACEMENT_OWNER"],
                abi.OP["DAMAGE_EVENT_SUBJECT_CONTROLLER"],
                abi.OP["GAIN_CONTROLLER"],
            ) and (first > 0 or opcode == abi.OP["DAMAGE_TARGET_CHOSEN_X"]):
                mask |= 1 << abi.F["creature"]
            if opcode in (
                abi.OP["DAMAGE_OPPONENT"],
                abi.OP["DAMAGE_TARGET"],
                abi.OP["DAMAGE_TARGET_CHOSEN_X"],
                abi.OP["DAMAGE_TARGET_RESULT"],
                abi.OP["DAMAGE_OPPOSING_CREATURES_PLANESWALKERS"],
                abi.OP["DAMAGE_CREATURES_EXCEPT_CONTROLLER_TOKENS"],
                abi.OP["DAMAGE_TOP_PLACEMENT_OWNER"],
                abi.OP["DAMAGE_EVENT_SUBJECT_CONTROLLER"],
                abi.OP["DAMAGE_EACH_PLAYER"],
            ) and (first > 0 or opcode == abi.OP["DAMAGE_TARGET_CHOSEN_X"]):
                mask |= (1 << abi.F["controller"]) | (
                    1 << (len(abi.FIELDS) + abi.STAT["keywords"])
                )
            if opcode == abi.OP["DAMAGE_EVENT_SUBJECT_OPPONENTS"] and first > 0:
                mask |= 1 << abi.SOURCE_PROPERTY["EVENT_SUBJECT_DAMAGE"]
            if opcode == abi.OP["DAMAGE_EVENT_SUBJECT_CONTROLLER"]:
                mask |= 1 << abi.SOURCE_PROPERTY["EVENT_SUBJECT_CONTROLLER"]
            if opcode in (abi.OP["QUEUE_REFLEXIVE"], abi.OP["QUEUE_DISCARD_REFLEXIVE"]):
                pending.append(first)
            if (opcode == abi.OP["UNTAP_TARGET"] and first == 2) or (
                opcode == abi.OP["PREPARE_SOURCE"] and first == 1 and second == 2
            ):
                mask |= (1 << abi.F["attached"]) | (1 << abi.F["attached_incarnation"])
            if opcode == abi.OP["END"]:
                continue
            pending.extend((first, second) if opcode == abi.OP["BRANCH"] else (pc + 1,))
        words = [(mask >> shift) & 0xFFFFFFFF for shift in (0, 32)]
        result.append([value if value < 2**31 else value - 2**32 for value in words])
    return result
