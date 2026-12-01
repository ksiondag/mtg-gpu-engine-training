"""Typed distinct sets, explicit internal handles and printed-order composition."""

from itertools import combinations

from mtgai.rules.schema import OP


def selections(declaration):
    for count in range(declaration.minimum, declaration.maximum + 1):
        for indices in combinations(range(len(declaration.modes)), count):
            mask = sum(1 << index for index in indices)
            modes = tuple(declaration.modes[index] for index in indices)
            yield mask, modes


def selection_handle(mask, modes):
    """Positive captured child for singleton; negative internal bitset otherwise."""
    return modes[0].ability if len(modes) == 1 else -mask


def program_name(definition, parent, mask):
    return f"trigger_modes_{definition}_{parent}_{mask}"


def link_programs(specs, programs, aliases):
    """Compose linear effect bodies with one END and no intermediate boundary."""
    for spec in specs:
        declarations = (
            *((spec.spell_modes,) if spec.spell_modes is not None else ()),
            *spec.trigger_modes,
        )
        for declaration in declarations:
            for mask, modes in selections(declaration):
                if len(modes) == 1:
                    continue
                instructions = []
                targeted = [m for m in modes if m.target_filter or m.target_roles]
                if len(targeted) > 1 and any(m.target_roles for m in targeted):
                    raise ValueError("Multi-mode unions require singleton child roles")
                role = 0
                for mode in modes:
                    if len(targeted) > 1 and mode.target_filter:
                        instructions.append((OP["SELECT_TARGET_ROLE"], role, 0))
                        role += 1
                    body = programs[aliases.get(mode.program, mode.program)]
                    if (
                        not body
                        or body[-1] != (OP["END"], 0, 0)
                        or any(
                            not isinstance(row, tuple)
                            or row[0] in (OP["END"], OP["BRANCH"])
                            for row in body[:-1]
                        )
                    ):
                        raise ValueError(
                            "Mode-set composition requires linear child programs"
                        )
                    instructions.extend(body[:-1])
                if len(targeted) > 1:
                    instructions.append((OP["SELECT_TARGET_ROLE"], 0, 0))
                name = program_name(spec.definition, declaration.ability, mask)
                if name in programs:
                    raise ValueError("Duplicate mode-set effect program")
                programs[name] = [*instructions, (OP["END"], 0, 0)]
