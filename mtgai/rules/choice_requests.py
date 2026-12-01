"""Format device-owned choices without interpreting legality on the host."""

from mtgai.rules import schema as abi


def object_choice_request(header, options):
    kind = header[abi.H["choice_kind"]]
    if (
        header[abi.H["mode"]] == abi.MODE["OBJECT_CHOICE"]
        and kind == abi.CHOICE_KIND["RESOLUTION_COPY_CAST"]
    ):
        return dict(
            kind="resolution_copy_cast",
            request_id=header[abi.H["choice_request"]],
            player=header[abi.H["choice_player"]],
            frame=header[abi.H["choice_frame"]],
            remaining_mana_value=header[abi.H["card_copy_budget"]] - 1,
            without_mana_cost=True,
            copies=[
                dict(
                    slot=header[abi.H[f"card_copy_{i}_slot"]],
                    incarnation=header[abi.H[f"card_copy_{i}_incarnation"]],
                )
                for i in range(8)
                if header[abi.H[f"card_copy_{i}_slot"]] > 0
            ],
        )
    if (
        header[abi.H["mode"]] == abi.MODE["OBJECT_CHOICE"]
        and kind == abi.CHOICE_KIND["ENTRY_COPY"]
    ):
        return dict(
            kind="entry_copy",
            request_id=header[abi.H["choice_request"]],
            player=header[abi.H["choice_player"]],
            frame=header[abi.H["choice_frame"]],
            source=header[abi.H["choice_subject"]],
            incarnation=header[abi.H["choice_subject_incarnation"]],
            optional=True,
            untargeted=True,
            options=[dict(slot=0, incarnation=0)]
            + [
                dict(slot=slot, incarnation=value)
                for slot, value in enumerate(options)
                if slot and value > 0
            ],
        )
    if (
        header[abi.H["mode"]] == abi.MODE["OBJECT_CHOICE"]
        and kind == abi.CHOICE_KIND["RESOLUTION_CAST"]
    ):
        return dict(
            kind="resolution_cast",
            request_id=header[abi.H["choice_request"]],
            player=header[abi.H["choice_player"]],
            frame=header[abi.H["choice_frame"]],
            slot=header[abi.H["choice_subject"]],
            incarnation=header[abi.H["choice_subject_incarnation"]],
            paid=True,
        )
    if (
        header[abi.H["mode"]] == abi.MODE["OBJECT_CHOICE"]
        and kind == abi.CHOICE_KIND["OPTIONAL_LIFE_PAYMENT"]
    ):
        return dict(
            kind="optional_life_payment",
            request_id=header[abi.H["choice_request"]],
            player=header[abi.H["choice_player"]],
            frame=header[abi.H["choice_frame"]],
            minimum=header[abi.H["choice_filter"]],
            maximum=header[abi.H["choice_definition"]],
            zero_also_declines=True,
        )
    if (
        header[abi.H["mode"]] == abi.MODE["OBJECT_CHOICE"]
        and kind == abi.CHOICE_KIND["NAMED_GRAVEYARD_EXILE_COST"]
    ):
        return dict(
            kind="named_graveyard_exile_cost",
            request_id=header[abi.H["choice_request"]],
            player=header[abi.H["choice_player"]],
            frame=header[abi.H["choice_frame"]],
            name_key=header[abi.H["choice_definition"]],
            required=header[abi.H["choice_filter"]],
            selected=[
                dict(slot=slot, incarnation=-value)
                for slot, value in enumerate(options)
                if slot and value < 0
            ],
            options=[
                dict(slot=slot, incarnation=value)
                for slot, value in enumerate(options)
                if slot and value > 0
            ],
            zero_declines=True,
        )
    if (
        header[abi.H["mode"]] == abi.MODE["OBJECT_CHOICE"]
        and kind == abi.CHOICE_KIND["OUTSIDE_MAY"]
    ):
        available = header[abi.H["choice_filter"]]
        return dict(
            kind="outside_may",
            player=header[abi.H["choice_player"]],
            request_id=header[abi.H["choice_request"]],
            frame=header[abi.H["choice_frame"]],
            yes_available=None if available < 0 else bool(available),
            options=[0, 1] if available == 1 else [0],
        )
    if header[abi.H["mode"]] == abi.MODE["OBJECT_CHOICE"] and kind in (
        abi.CHOICE_KIND["OUTSIDE_PAIR"],
        abi.CHOICE_KIND["OUTSIDE_PICK"],
    ):
        first = header[abi.H["choice_subject"]]
        return dict(
            kind="outside_pair"
            if kind == abi.CHOICE_KIND["OUTSIDE_PAIR"]
            else "outside_pick",
            player=header[abi.H["choice_player"]],
            request_id=header[abi.H["choice_request"]],
            frame=header[abi.H["choice_frame"]],
            required=2 if kind == abi.CHOICE_KIND["OUTSIDE_PAIR"] else 1,
            selected=[
                dict(
                    slot=first, incarnation=header[abi.H["choice_subject_incarnation"]]
                )
            ]
            if first
            else [],
            options=[
                dict(slot=slot, incarnation=value)
                for slot, value in enumerate(options)
                if slot and value > 0
            ],
        )
    if header[abi.H["mode"]] != abi.MODE["OBJECT_CHOICE"] or kind not in (
        abi.CHOICE_KIND["OBJECT"],
        abi.CHOICE_KIND["LEGEND_KEEP"],
    ):
        return None
    request = dict(
        request_id=header[abi.H["choice_request"]],
        player=header[abi.H["choice_player"]],
        filter=header[abi.H["choice_filter"]],
        definition=header[abi.H["choice_definition"]],
        frame=header[abi.H["choice_frame"]],
        options=[
            dict(slot=slot, incarnation=incarnation)
            for slot, incarnation in enumerate(options)
            if incarnation
        ],
    )
    if kind == abi.CHOICE_KIND["LEGEND_KEEP"]:
        request["kind"] = "legend_keep"
        request["name_key"] = request.pop("definition")
    elif request["filter"] == abi.OBJECT_CHOICE_FILTER["AURA_ENTRY_HOST"]:
        request["kind"] = "aura_entry_host"
        request["aura_slot"] = request.pop("definition")
    return request
