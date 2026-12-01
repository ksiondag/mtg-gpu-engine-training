"""Typed payment contributions in the dedicated announcement Convoke slice.

Rows borrow PAYMENT_SOURCE storage, but do not activate an ability or produce
mana. The ability word is zero. A choice of -1 pays one generic requirement;
W/U/B/R/G (0..4) pays one matching colored or hybrid requirement.
"""

from mtgai.rules import schema as abi

GENERIC = -1


def contribution(slot, incarnation, *, color=GENERIC):
    if (
        type(slot) is not int
        or not 0 < slot < 2**31
        or type(incarnation) is not int
        or not 0 < incarnation < 2**31
        or type(color) is not int
        or not GENERIC <= color < abi.MANA_TYPE_COUNT - 1
    ):
        raise ValueError("Invalid typed Convoke contribution")
    return [slot, incarnation, 0, color]
