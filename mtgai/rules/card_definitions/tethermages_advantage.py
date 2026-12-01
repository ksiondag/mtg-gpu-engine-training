"""A targeted combat trick composes temporary stats, reach and ordinary untap."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106352,
    kind=CARD_KIND["INSTANT"],
    program="tethermages_advantage",
    target_filter=TARGET_FILTER["CREATURE"],
    programs=(
        EffectProgram(
            "tethermages_advantage",
            (
                (OP["MODIFY_TARGET"], 2, 2),
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["REACH"], 0),
                (OP["UNTAP_TARGET"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
