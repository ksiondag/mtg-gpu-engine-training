"""Printed PAY/FLOAT roles of mana abilities, for the model; not mana rules."""

import json
from pathlib import Path


def cuda_source():
    contract = json.loads(
        Path(__file__).with_name("policy_mana_roles.json").read_text()
    )
    direct = []
    floating = []
    for definition, ability, mode, mask, mana_mode, float_ability in contract["rows"]:
        if ability == 1471:
            continue
        if mode:
            color = "true" if mana_mode == 1 else f"({mask} & (1 << color))"
            context = "true" if mode == 1 else "context[0] && context[1] != Z_HAND"
            direct.append(
                f"    if (definition == {definition} && ability == {ability}) {{\n        return ({color}) && ({context});\n    }}"
            )
        if float_ability:
            floating.append(
                f"    if (definition == {definition} && ability == {ability}) {{\n        return {float_ability};\n    }}"
            )
    return (
        "\n__device__ bool policy_mana_direct_role(int definition, int ability, int color, const int *context) {\n"
        + "\n".join(direct)
        + "\n    return false;\n}\n"
        + "__device__ int policy_mana_float_role(int definition, int ability) {\n"
        + "    if (ability == 1471) {\n        return 20000000;\n    }\n"
        + "\n".join(floating)
        + "\n    return 0;\n}\n"
    )
