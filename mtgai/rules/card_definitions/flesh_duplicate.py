"""Optional physical entry copy with a conditional copiable exception."""

from mtgai.rules.card_specs import CardSpec, EntryCopySpec, VanishingSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106568,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    entry_copy=EntryCopySpec(208437, unless_vanishing=VanishingSpec(3303, 3)),
)
