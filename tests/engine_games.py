"""Scripted games for engine tests: lands, Campus Criers, attacks, no blocks."""

from collections import Counter

from mtgai.rules import schema as a
from mtgai.rules.announcements import announcement

PLAINS, CRIER = 106527, 106229
DECK = [PLAINS] * 16 + [CRIER] * 24
MODES = {v: k for k, v in a.MODE.items()}


def opening(name, player, first=0):
    return [a.COMMAND["OPENING"], a.OPENING[name], player, first, 0]


def start(batch, seed):
    batch.start_games([seed])
    chooser = batch.header(0)["opening_chooser"]
    deal = [opening("DEAL", p) for p in (chooser, 1 - chooser) for _ in range(7)]
    batch.enqueue(0, [opening("START_PLAYER", chooser, chooser)] + deal)
    batch.advance(512)
    decider = batch.header(0)["opening_decider"]
    batch.enqueue(0, [opening("KEEP", decider), opening("KEEP", 1 - decider)])
    batch.advance(512)
    batch.enqueue(0, [opening("BEGIN", batch.header(0)["active"])])
    batch.advance(512)


def owned(batch, zone, player, card=None):
    objects = batch.objects[0].tolist()
    return [
        (slot, row[a.F["incarnation"]])
        for slot, row in enumerate(objects)
        if slot
        and row[a.F["zone"]] == a.ZONE[zone]
        and row[a.F["controller"]] == player
        and (card is None or row[a.F["definition"]] == card)
    ]


def play(batch, turns):
    """Lands, Campus Criers and attacks with everything able, no blocks."""
    from mtgai.rules.batch import shared_tables

    tap = next(
        r[a.ACTIVATION["ability"]]
        for r in shared_tables()["activations"]
        if r[a.ACTIVATION["definition"]] == PLAINS
    )
    actions = Counter()
    for _ in range(2000):
        h = batch.header(0)
        mode = MODES[h["mode"]]
        if h["error"] or mode == "FINISHED" or h["turn"] > turns:
            break
        player, step = h["priority"], h["turn_step"]
        if mode == "PRIORITY":
            command = [a.COMMAND["PASS"], player, 0, 0, 0]
            kind = "pass"
            main = step in (a.STEP["FIRST_MAIN"], a.STEP["SECOND_MAIN"])
            if main and player == h["active"] and not h["stack_count"]:
                lands = owned(batch, "hand", player, PLAINS)
                untapped = [
                    x
                    for x in owned(batch, "battlefield", player, PLAINS)
                    if not batch.objects[0, x[0], a.F["tapped"]].item()
                ]
                criers = owned(batch, "hand", player, CRIER)
                if lands and not h[f"lands_played{player}"]:
                    row = announcement(a.ANNOUNCE_KIND["PLAY_LAND"], *lands[0])
                    kind = "land"
                elif criers and len(untapped) >= 2:
                    payments = [[s, i, tap, 0] for s, i in untapped[:2]]
                    row = announcement(
                        a.ANNOUNCE_KIND["CAST"],
                        *criers[0],
                        spend=(2, 0, 0, 0, 0, 0),
                        plan_count=2,
                    )
                    kind = "cast"
                if kind != "pass":
                    payments = payments if kind == "cast" else ()
                    index = batch.stage_announcement(0, row, payments=payments)
                    command = [a.COMMAND["ANNOUNCE"], index, player, 0, 0]
            batch.enqueue(0, [command])
        elif step == a.STEP["DECLARE_ATTACKERS"]:
            active = h["active"]
            entry = a.TURN_OBJECT["entry_turn"]
            rows = [
                [s, i, a.DEFENDER["PLAYER"], 1 - active, 0]
                for s, i in owned(batch, "battlefield", active, CRIER)
                if batch.turn_objects[0, s, entry].item() < h["turn"]
            ]
            batch.submit_declaration(0, "DECLARE_ATTACKERS", active, rows)
            kind = "attack"
        elif step == a.STEP["DECLARE_BLOCKERS"]:
            batch.submit_declaration(0, "DECLARE_BLOCKERS", 1 - h["active"], [])
            kind = "block"
        elif step == a.STEP["CLEANUP"]:
            hand = owned(batch, "hand", h["active"])
            excess = [list(x) for x in hand[: max(0, len(hand) - 7)]]
            batch.write_input_rows(0, "selections", excess)
            command = [a.COMMAND["DISCARD_TO_LIMIT"], 0, len(excess), h["active"], 0]
            batch.enqueue(0, [command])
            kind = "discard"
        else:
            raise AssertionError(f"Unexpected wait: {mode} at step {step}")
        batch.advance(512)
        actions[kind] += 1
    return actions
