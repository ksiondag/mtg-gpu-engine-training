"""Assemble named effect procedures into one table of GPU instructions.

A procedure is a list of ``(opcode, first, second)`` instructions and
``Label`` markers. ``assemble`` lays the procedures out in order and resolves
operands that name a place:

* ``ProgramRef("name")`` becomes the address of another procedure, which may
  appear later in the table;
* a string operand of ``BRANCH`` becomes the address of a ``Label`` in the
  same procedure.

Every other operand is an integer and passes through unchanged.
"""

from dataclasses import dataclass

from mtgai.rules.schema import OP


@dataclass(frozen=True)
class Label:
    name: str


@dataclass(frozen=True)
class ProgramRef:
    name: str


Operand = int | str | ProgramRef
ProgramEntry = Label | tuple[int, Operand, Operand]


def assemble(procedures):
    """Return ``(instructions, starts)``: integer triples and each procedure's address."""
    procedures = {name: tuple(body) for name, body in procedures.items()}
    starts = {}
    address = 0
    for name, body in procedures.items():
        starts[name] = address
        address += sum(not isinstance(entry, Label) for entry in body)
    instructions = []
    for name, body in procedures.items():
        labels = {}
        address = starts[name]
        for entry in body:
            if isinstance(entry, Label):
                if entry.name in labels:
                    raise ValueError(f"Duplicate label {entry.name!r} in {name}")
                labels[entry.name] = address
            else:
                address += 1
        for entry in body:
            if isinstance(entry, Label):
                continue
            opcode, *operands = entry
            resolved = []
            for operand in operands:
                if isinstance(operand, ProgramRef):
                    if operand.name not in starts:
                        raise ValueError("Unknown effect procedure: " + operand.name)
                    resolved.append(starts[operand.name])
                elif opcode == OP["BRANCH"] and isinstance(operand, str):
                    if operand not in labels:
                        raise ValueError(f"Unknown label {operand!r} in {name}")
                    resolved.append(labels[operand])
                else:
                    resolved.append(operand)
            instructions.append((opcode, *resolved))
    return tuple(instructions), starts


def at_most(maximum):
    """A mana-value bound operand: at most ``maximum`` (0 means unbounded)."""
    if type(maximum) is not int or not 0 <= maximum < 2**31 - 1:
        raise ValueError("Invalid mana value maximum")
    return maximum + 1


def at_least(minimum):
    """A mana-value bound operand: at least ``minimum``."""
    if type(minimum) is not int or not 0 <= minimum < 2**31 - 1:
        raise ValueError("Invalid mana value minimum")
    return -(minimum + 1)
