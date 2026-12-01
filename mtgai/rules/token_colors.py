"""A named token's colors, checked against the ability that creates it."""

from mtgai.rules import schema as abi
from mtgai.rules.card_specs import TokenColorBasis
from mtgai.rules.card_text import matches_with_self_reference


def token_profile_colors(spec, token, cards):
    basis = spec.token_color_basis
    if basis is None:
        return None
    if (
        not isinstance(basis, TokenColorBasis)
        or type(basis.creator_definition) is not int
        or type(basis.ability) is not int
        or type(basis.colors) is not int
        or not 0 <= basis.colors <= 31
        or type(basis.intrinsic_ability) is not int
        or basis.intrinsic_ability < 0
        or not token.get("token")
        or spec.kind != abi.CARD_KIND["CREATURE"]
        or token["card_type"]
        != ("Token Legendary Creature" if basis.legendary else "Token Creature")
        or not token.get("name")
        or not token.get("subtypes")
    ):
        raise ValueError("Invalid explicit named-token color basis")
    names = [
        name.lower() for name, mask in abi.CARD_COLOR.items() if basis.colors & mask
    ]
    color = "colorless" if not names else " and ".join(names)
    if (
        type(basis.named) is not bool
        or type(basis.enters) is not bool
        or type(basis.legendary) is not bool
        or (basis.legendary and not basis.named)
    ):
        raise ValueError("Token creation shape requires explicit booleans")
    keyword_names = [
        name.lower() for name, mask in abi.KEYWORD.items() if basis.keywords & mask
    ]
    if basis.keywords & ~sum(abi.KEYWORD.values()):
        raise ValueError("Unsupported token creation keywords")
    expected = "When this creature enters, create" if basis.enters else "Create"
    article = "an" if str(token["power"]).startswith("8") else "a"
    expected += f" {article} {token['power']}/{token['toughness']} {color} {token['subtypes']} creature token"
    if basis.legendary:
        expected = expected.replace(
            "create a ", f"create {token['name']}, a legendary "
        )
    elif basis.named:
        expected += f" named {token['name']}"
    if keyword_names:
        expected += " with " + " and ".join(keyword_names)
    if basis.intrinsic_ability:
        intrinsic = [
            r for r in token["rules"] if r["ability_id"] == basis.intrinsic_ability
        ]
        if len(intrinsic) != 1 or keyword_names:
            raise ValueError(
                "Intrinsic named-token ability needs one exact printed rule"
            )
        expected += ' with "' + intrinsic[0]["text"] + '"'
    else:
        expected += "."
    if basis.granted_loyalty_cost is not None:
        if type(basis.granted_loyalty_cost) is not int or basis.enters:
            raise ValueError("Invalid loyalty token creation basis")
        expected = (
            f'Planeswalkers you control have "[{basis.granted_loyalty_cost:+d}]: '
            + expected
            + '"'
        )
    from mtgai.rules.card_catalog import card_record

    creator = card_record(cards.cards[basis.creator_definition])
    rules = [r for r in creator["rules"] if r["ability_id"] == basis.ability]
    if (
        creator["grp"] != basis.creator_definition
        or len(rules) != 1
        or not matches_with_self_reference(rules[0]["text"], expected, creator["name"])
        or dict(grp=basis.creator_definition, ability_id=basis.ability)
        not in token.get("created_by", [])
    ):
        raise ValueError(
            "Named-token colors differ from printed creator and token metadata"
        )
    return basis.colors
