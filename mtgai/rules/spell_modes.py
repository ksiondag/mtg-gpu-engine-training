"""Rows for modal spells and abilities: one per allowed choice of modes."""

from mtgai.rules import schema as abi
from mtgai.rules.card_specs import SpellModeSpec, SpellModesSpec
from mtgai.rules.target_filters import is_valid
from mtgai.rules.trigger_mode_sets import program_name, selection_handle, selections


def validate_spell_modes(spec, card):
    declaration = spec.spell_modes
    printed = [rule for rule in card["rules"] if rule.get("modal_child_ids")]
    if declaration is None:
        if printed and not spec.trigger_modes:
            raise ValueError("Modal spell requires its typed mode declaration")
        return
    if (
        not isinstance(declaration, SpellModesSpec)
        or spec.kind not in (abi.CARD_KIND["INSTANT"], abi.CARD_KIND["SORCERY"])
        or type(declaration.ability) is not int
        or not 0 < declaration.ability < 2**31
        or not isinstance(declaration.modes, tuple)
        or len(declaration.modes) < 2
        or any(not isinstance(mode, SpellModeSpec) for mode in declaration.modes)
    ):
        raise ValueError("Invalid modal spell declaration")
    children = [mode.ability for mode in declaration.modes]
    if (
        any(type(child) is not int or not 0 < child < 2**31 for child in children)
        or len(set(children)) != len(children)
        or declaration.ability in children
        or any(
            not isinstance(mode.program, str)
            or not mode.program.isidentifier()
            or not is_valid(mode.target_filter)
            for mode in declaration.modes
        )
        or len(printed) != 1
        or printed[0]["ability_id"] != declaration.ability
        or printed[0]["modal_child_ids"] != children
        or printed[0].get("modal_min_selected", 1) != declaration.minimum
        or printed[0].get("modal_max_selected", 1) != declaration.maximum
        or set(children) & {ability.ability for ability in spec.activations}
    ):
        raise ValueError("Spell modes differ from printed ordered modal children")


def load_spell_modes():
    """Link modal children and the reserved ability-zero ordinary target row."""
    from mtgai.cards import load_set
    from mtgai.rules.card_abilities import CARD_MODULES, PROGRAM_STARTS
    from mtgai.rules.card_catalog import SET, card_record

    cards = load_set(SET)
    rows = []
    for spec in CARD_MODULES:
        if (
            spec.spell_modes is None
            and spec.target_roles is None
            and not spec.trigger_modes
        ):
            continue
        card = card_record(cards.cards[spec.definition])
        validate_spell_modes(spec, card)
        modes = (
            spec.spell_modes.modes
            if spec.spell_modes is not None
            else ()
            if spec.trigger_modes and spec.target_roles is None
            else (
                SpellModeSpec(
                    abi.SPELL_DECLARATION["ORDINARY_ABILITY"],
                    spec.program,
                    target_roles=spec.target_roles,
                ),
            )
        )
        if spec.target_roles is not None and spec.kind not in (
            abi.CARD_KIND["INSTANT"],
            abi.CARD_KIND["SORCERY"],
        ):
            raise ValueError("Ordinary target roles require an instant or sorcery")
        declarations = [
            (0, spec.spell_modes if spec.spell_modes is not None else modes)
        ]
        from mtgai.rules.card_specs import TriggerModesSpec

        for declaration in spec.trigger_modes:
            printed = [
                r for r in card["rules"] if r["ability_id"] == declaration.ability
            ]
            if (
                not isinstance(declaration, TriggerModesSpec)
                or len(printed) != 1
                or printed[0].get("modal_child_ids")
                != [m.ability for m in declaration.modes]
                or len(declaration.modes) < 2
                or len({m.ability for m in declaration.modes}) != len(declaration.modes)
                or declaration.ability not in {t.ability for t in spec.triggers}
                or printed[0].get("modal_min_selected", 1) != declaration.minimum
                or printed[0].get("modal_max_selected", 1) != declaration.maximum
                or any(
                    not isinstance(m, SpellModeSpec)
                    or not is_valid(m.target_filter)
                    or m.target_roles is not None
                    for m in declaration.modes
                )
            ):
                raise ValueError("Trigger modes differ from printed ordered children")
            declarations.append((declaration.ability, declaration))
        for parent, modes in declarations:
            is_declaration = isinstance(modes, (SpellModesSpec, TriggerModesSpec))
            selected = (
                selections(modes)
                if is_declaration
                else ((0, (mode,)) for mode in modes)
            )
            for mask, chosen in selected:
                mode = next((mode for mode in chosen if mode.target_filter), chosen[0])
                singleton = len(chosen) == 1
                values = dict(
                    trigger_parent=parent,
                    definition=spec.definition,
                    ability=chosen[0].ability if singleton else modes.ability,
                    selection=selection_handle(mask, chosen),
                    selected_modes=mask,
                    program=PROGRAM_STARTS[
                        chosen[0].program
                        if singleton
                        else program_name(spec.definition, modes.ability, mask)
                    ],
                    target_filter=mode.target_filter
                    if mode.target_roles is None
                    else mode.target_roles.primary,
                    secondary_target_filter=0
                    if mode.target_roles is None
                    else mode.target_roles.secondary,
                    targets_distinct=bool(
                        mode.target_roles is not None and mode.target_roles.distinct
                    ),
                )
                targeted = [m for m in chosen if m.target_filter or m.target_roles]
                profiles = []
                children = []
                for child in targeted:
                    filters = (
                        (child.target_filter,)
                        if child.target_roles is None
                        else (child.target_roles.primary, child.target_roles.secondary)
                    )
                    profiles.extend(filters)
                    children.extend([child.ability] * len(filters))
                if len(profiles) > abi.TARGET_ROLES:
                    raise ValueError(
                        "Modal target union exceeds declared role capacity"
                    )
                profiles += [0] * (abi.TARGET_ROLES - len(profiles))
                children += [0] * (abi.TARGET_ROLES - len(children))
                for role, prefix in enumerate(
                    ("", "secondary_", "third_", "fourth_", "fifth_")
                ):
                    values[prefix + "target_filter"] = profiles[role]
                    values[f"target_child_{role}"] = children[role]
                rows.append([values[field] for field in abi.SPELL_MODE])
    return rows
