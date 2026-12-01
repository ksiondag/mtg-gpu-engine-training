"""Printed Equipment grant clauses shared by typed composition validation."""

from dataclasses import dataclass
import re

from mtgai.rules import schema as abi


@dataclass(frozen=True)
class EquippedClause:
    power: int
    toughness: int
    keywords: int
    trigger: str | None


def parse_equipped_clause(text):
    head = re.match(r"Equipped creature gets ([+-]\d+)/([+-]\d+)", text)
    if head is None:
        raise ValueError("Unsupported equipped-characteristic clause")
    rest = text[head.end() :]
    trigger = None
    keywords = 0
    if rest != ".":
        if not rest.startswith(" and has "):
            raise ValueError("Unsupported equipped ability clause")
        body = rest[len(" and has ") :]
        if '"' in body:
            words, _, quoted = body.partition('"')
            if not quoted.endswith('"') or '"' in quoted[:-1]:
                raise ValueError("Unsupported quoted equipped ability")
            trigger = quoted[:-1]
            words = words.removesuffix(" and ").strip()
        else:
            if not body.endswith("."):
                raise ValueError("Missing equipped clause punctuation")
            words = body[:-1]
        if words:
            for word in re.split(r",? and |, ", words):
                key = word.upper().replace(" ", "_")
                if key not in abi.KEYWORD:
                    raise ValueError("Unrepresented equipped keyword")
                keywords |= abi.KEYWORD[key]
    return EquippedClause(int(head[1]), int(head[2]), keywords, trigger)


def validate_granted_trigger(trigger, clause):
    """First represented granted-event consumer; extend with real new cards."""
    from mtgai.rules.card_abilities import PROGRAM_STARTS, PROGRAMS

    programs = {
        "Whenever this creature attacks, you gain 1 life.": (
            (abi.OP["GAIN_CONTROLLER"], 1, 0),
            (abi.OP["END"], 0, 0),
        ),
        "Whenever this creature attacks, it gains your choice of trample or deathtouch until end of turn.": (
            (
                abi.OP["CHOOSE_SOURCE_KEYWORD"],
                abi.KEYWORD["TRAMPLE"] | abi.KEYWORD["DEATHTOUCH"],
                0,
            ),
            (abi.OP["END"], 0, 0),
        ),
    }
    expected = programs.get(clause.trigger)
    entry = PROGRAM_STARTS[trigger.program]
    if (
        expected is None
        or trigger.source_binding != abi.SOURCE_BINDING["EQUIPPED_CREATURE"]
        or trigger.event != abi.EVENT["ATTACK_DECLARED"]
        or trigger.predicate != abi.PREDICATE["SOURCE_SUBJECT"]
        or trigger.relation != abi.RELATION["ANY"]
        or tuple(PROGRAMS[entry : entry + 2]) != expected
    ):
        raise ValueError("Granted trigger differs from printed equipped ability")
