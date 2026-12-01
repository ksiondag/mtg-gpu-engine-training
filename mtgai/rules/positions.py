"""Game positions: what the engine needs to start or resume a game.

A position is a dict. ``objects`` and ``context`` are required; everything
else is optional, and leaving a field out means "the ordinary value" (no
effects, empty mana pools, nothing happened yet this turn) unless noted.

``objects``
    One row per physical card slot, slot 0 unused. Each row is either a full
    list in ``schema.FIELDS`` order or a dict of field names (unnamed fields
    are zero, ``incarnation`` defaults to 1, ``controller`` to ``owner``).
``context``
    ``turn``, ``phase`` (a ``schema.STEP`` code), ``active``, ``priority``,
    optional ``life`` (two totals; default 20 each) and ``creature_deaths``
    this turn (default 0).

Characteristics. Every object starts with its printed characteristics, the
values entering the battlefield writes. ``characteristics`` overrides them
per slot: ``{slot: {"power": 4, "keywords": KEYWORD["FLYING"], ...}}`` with
``schema.STAT`` field names; ``"unknown": True`` marks a slot's current
characteristics as unknown, as a recorded game may need.

Per-object history (each a list of rows, see ``load_turn_objects``):
``entered`` (slot, turn), ``attacked`` (slot, last turn), ``loyalty_used``
(slot, turn), ``exhausted`` (slot, ability mask), ``chosen_colors``
(slot, color), ``prepared`` (source slot, exiled copy slot), ``timestamps``
(slot, timestamp), ``untap_blocked`` (slots), ``library_order`` (two lists
of slots, top first, or None) and ``library_bounds`` (slot, lowest,
highest position).

Turn history: ``this_turn`` maps a history name to two per-player values;
see ``TURN_HISTORY``. Absent means nothing happened yet.

Other state: ``combat`` (slot -> ``schema.COMBAT`` fields), ``effects``
(rows in ``schema.EFFECT`` order), ``mana`` (two six-color pools),
``restricted_mana`` (player, color, restriction, amount), ``player_counters``
(two rows in ``schema.PLAYER_COUNTER`` order), ``hand_limits``,
``land_limits``, ``trigger_uses`` (slot, ability, turn used),
``outside_pool`` ({"format", "complete", "eligible"}), ``shuffle_seed``,
``viewer`` (-1 for full information) and ``opening`` ({"chooser"}) for a
game that has not begun.
"""

from mtgai.rules import schema as abi
from mtgai.rules.card_abilities import subscriptions

PLAYERS = abi.PLAYER_COUNT
STARTING_LIFE = 20
FIELD_DEFAULTS = dict(incarnation=1)

# Names in ``this_turn`` and the header pair each fills. The engine resets
# all of these at the start of each turn. ``noncombat_damage`` and
# ``spell_activity`` are 0/1 (whether it happened at all).
TURN_HISTORY = dict(
    lands_played="lands_played0",
    noncreature_casts="noncreature_casts0",
    spell_activity="spell_activity0",
    cards_drawn="cards_drawn0",
    gameplay_drawn="gameplay_drawn0",
    cards_discarded="cards_discarded0",
    library_to_graveyard="library_graveyard_cards0",
    life_gained="life_gained0",
    noncombat_damage="noncombat_damage_received0",
    noncombat_damage_last_turn="last_noncombat_damage_received0",
    loyalty_activated="loyalty_activated0",
)


class PositionError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise PositionError(message)


def integers(values, count=None):
    values = list(values)
    return all(type(v) is int for v in values) and (
        count is None or len(values) == count
    )


def object_rows(position, cards):
    rows = []
    for slot, row in enumerate(position["objects"]):
        if slot == 0:
            rows.append([0] * len(abi.FIELDS))
            continue
        if isinstance(row, dict):
            unknown = set(row) - set(abi.FIELDS)
            require(
                not unknown, f"Slot {slot}: unknown object fields {sorted(unknown)}"
            )
            values = dict(FIELD_DEFAULTS, **row)
            values.setdefault("controller", values.get("owner", 0))
            values.setdefault("printed_definition", values.get("definition", 0))
            card = cards.get(values.get("definition"))
            creature = int(bool(card and card_types(card) & abi.CARD_TYPE["CREATURE"]))
            values.setdefault("creature", creature)
            values.setdefault("printed_creature", creature)
            row = [values.get(name, 0) for name in abi.FIELDS]
        require(
            integers(row, len(abi.FIELDS)),
            f"Slot {slot}: an object row needs {len(abi.FIELDS)} integers",
        )
        rows.append(list(row))
    return rows


def check_slot(rows, slot, *, zone=None):
    require(type(slot) is int and 0 < slot < len(rows), f"Unknown slot {slot}")
    if zone is not None:
        require(
            rows[slot][abi.F["zone"]] == abi.ZONE[zone],
            f"Slot {slot} is not on the {zone}",
        )


def card_types(card):
    return card[abi.CARD["types"]]


def printed_stats(row, card):
    """The STAT row entering the battlefield writes (initialize_prepared_permanent)."""
    stats = [0] * len(abi.STAT)
    if row[abi.F["zone"]] == abi.ZONE["void"] or card is None:
        return stats
    s, c = abi.STAT, abi.CARD

    def copy(stat, field):
        stats[s[stat]] = card[c[field]]

    stats[s["known"]] = int(bool(card_types(card) & abi.CARD_TYPE["CREATURE"]))
    stats[s["incarnation"]] = row[abi.F["incarnation"]]
    for stat in ("underlying_power", "power"):
        copy(stat, "power")
    for stat in ("underlying_toughness", "toughness"):
        copy(stat, "toughness")
    for stat in ("underlying_keywords", "keywords"):
        copy(stat, "keywords")
    stats[s["keywords_known"]] = 1
    for stat in (
        "types",
        "subtypes",
        "mountain",
        "plains",
        "island",
        "basic_land_types",
        "mana_value",
        "legendary",
    ):
        copy(stat, stat)
    stats[s["aura"]] = int(bool(card[c["subtypes"]] & abi.SUBTYPE["AURA"]))
    stats[s["creature_types_known"]] = 1
    stats[s["planeswalker_types_known"]] = 1
    for word in range(abi.CREATURE_TYPE_WORDS):
        copy(f"creature_types_{word}", f"creature_types_{word}")
    for word in range(abi.PLANESWALKER_TYPE_WORDS):
        copy(f"planeswalker_types_{word}", f"planeswalker_types_{word}")
    # -2: no observed current color; the engine derives it from the card.
    stats[s["current_colors"]] = -2
    return stats


UNKNOWN_STATS = dict(
    known=0,
    keywords_known=0,
    types=-1,
    subtypes=-1,
    current_colors=-2,
    legendary=-1,
    mana_value=-1,
    mountain=-1,
    plains=-1,
    island=-1,
    basic_land_types=-1,
    aura=-1,
    creature_types_known=0,
    planeswalker_types_known=0,
    lifetime_combat_damage=-1,
)


# Zones where an object's current characteristics are known from its card.
# Elsewhere the engine treats them as unknown and works them out when needed
# (for example card types in a graveyard).
PRINTED_ZONES = frozenset(abi.ZONE[z] for z in ("battlefield", "stack", "command"))


def unknown_stats():
    stats = [0] * len(abi.STAT)
    for name, value in UNKNOWN_STATS.items():
        stats[abi.STAT[name]] = value
    return stats


def load_stats(position, rows, cards):
    stats = [
        printed_stats(row, cards.get(row[abi.F["definition"]]))
        if row[abi.F["zone"]] in PRINTED_ZONES
        else unknown_stats()
        for row in rows
    ]
    for slot, values in position.get("characteristics", {}).items():
        slot = int(slot)
        check_slot(rows, slot)
        values = dict(values)
        if values.pop("unknown", False):
            values = dict(UNKNOWN_STATS, **values)
        unknown = set(values) - set(abi.STAT)
        require(not unknown, f"Slot {slot}: unknown characteristics {sorted(unknown)}")
        require(integers(values.values()), f"Slot {slot}: characteristics are integers")
        stats[slot][abi.STAT["incarnation"]] = rows[slot][abi.F["incarnation"]]
        for name, value in values.items():
            stats[slot][abi.STAT[name]] = value
    return stats


def load_combat(position, rows):
    """Combat rows. A permanent can attack or tap once its controller has
    controlled it since that player's most recent turn began; ``entered``
    turns decide that, and anything without one has been there longer."""
    context = position["context"]
    entered = {slot: turn for slot, turn in position.get("entered", [])}
    combat = [[0] * len(abi.COMBAT) for _ in rows]
    for slot, row in enumerate(rows):
        if row[abi.F["zone"]] == abi.ZONE["battlefield"]:
            controller = row[abi.F["controller"]]
            # Turns alternate, so the other player's latest turn was the last one.
            latest = context["turn"] - (controller != context["active"])
            combat[slot][abi.COMBAT["known"]] = 1
            combat[slot][abi.COMBAT["incarnation"]] = row[abi.F["incarnation"]]
            combat[slot][abi.COMBAT["controlled_since_start"]] = int(
                entered.get(slot, -1) < latest
            )
    for slot, values in position.get("combat", {}).items():
        slot = int(slot)
        check_slot(rows, slot, zone="battlefield")
        unknown = set(values) - set(abi.COMBAT)
        require(not unknown, f"Slot {slot}: unknown combat fields {sorted(unknown)}")
        for name, value in values.items():
            combat[slot][abi.COMBAT[name]] = value
    return combat


def load_turn_objects(position, rows, cards, turn):
    t = abi.TURN_OBJECT
    state = []
    for row in rows:
        values = [-1] * len(t)
        for name in (
            "outside_eligibility_lifetime",
            "card_public_lifetime",
            "entry_copy_lifetime",
            "entry_copy_donor",
            "entry_copy_donor_lifetime",
            "library_lower_plus_one",
            "library_upper_plus_one",
        ):
            values[t[name]] = 0
        values[t["loyalty_history_turn"]] = turn
        values[t["untap_allowed"]] = 1
        if row[abi.F["zone"]] == abi.ZONE["battlefield"]:
            # Present since before this turn unless ``entered`` says otherwise.
            values[t["entry_incarnation"]] = row[abi.F["incarnation"]]
            values[t["entry_history_turn"]] = turn
            values[t["attack_incarnation"]] = row[abi.F["incarnation"]]
            values[t["attack_history_turn"]] = turn
        state.append(values)

    def each(name, width):
        for record in position.get(name, []):
            record = list(record)
            require(integers(record, width), f"{name}: rows of {width} integers")
            yield record

    for slot, entered_turn in each("entered", 2):
        check_slot(rows, slot, zone="battlefield")
        require(
            0 <= entered_turn <= turn, f"entered: turn {entered_turn} is in the future"
        )
        state[slot][t["entry_turn"]] = entered_turn
    for slot, last in each("attacked", 2):
        check_slot(rows, slot, zone="battlefield")
        require(-1 <= last <= turn, f"attacked: turn {last} is in the future")
        state[slot][t["last_attack_turn"]] = last
    for slot, used in each("loyalty_used", 2):
        check_slot(rows, slot, zone="battlefield")
        require(-2 <= used <= turn, f"loyalty_used: turn {used} is in the future")
        state[slot][t["loyalty_used_turn"]] = used
    for slot, mask in each("exhausted", 2):
        check_slot(rows, slot, zone="battlefield")
        require(0 <= mask < 2**30, "exhausted: invalid ability mask")
        state[slot][t["exhaust_lifetime"]] = rows[slot][abi.F["incarnation"]]
        state[slot][t["exhaust_used"]] = mask
    for slot, color in each("chosen_colors", 2):
        check_slot(rows, slot, zone="battlefield")
        require(color in range(-2, 5), "chosen_colors: color is a WUBRG index")
        state[slot][t["chosen_color_lifetime"]] = rows[slot][abi.F["incarnation"]]
        state[slot][t["chosen_color"]] = color
    for slot, timestamp in each("timestamps", 2):
        check_slot(rows, slot)
        require(timestamp > 0, "timestamps: timestamps are positive")
        state[slot][t["attachment_timestamp"]] = timestamp
    for slot in position.get("untap_blocked", []):
        check_slot(rows, slot, zone="battlefield")
        state[slot][t["untap_allowed"]] = 0
    for source, copy in each("prepared", 2):
        check_slot(rows, source, zone="battlefield")
        check_slot(rows, copy, zone="exile")
        face = cards[rows[source][abi.F["definition"]]][abi.CARD["prepared_face"]]
        require(
            rows[copy][abi.F["definition"]] == face
            and rows[copy][abi.F["spell_copy"]] == abi.COPY_KIND["CARD"],
            f"prepared: slot {copy} is not a copy of slot {source}'s prepared face",
        )
        for slot, partner in ((source, copy), (copy, source)):
            state[slot][t["preparation_lifetime"]] = rows[slot][abi.F["incarnation"]]
            state[slot][t["preparation_partner"]] = partner
            state[slot][t["preparation_partner_lifetime"]] = rows[partner][
                abi.F["incarnation"]
            ]

    orders = position.get("library_order", [None] * PLAYERS)
    require(len(orders) == PLAYERS, "library_order: one entry per player")
    for player, order in enumerate(orders):
        if order is None:
            continue
        library = {
            slot
            for slot, row in enumerate(rows)
            if slot
            and row[abi.F["zone"]] == abi.ZONE["library"]
            and row[abi.F["owner"]] == player
        }
        require(
            len(order) == len(library) and set(order) == library,
            f"library_order: player {player}'s order must list that library",
        )
        for rank, slot in enumerate(order):
            state[slot][t["library_rank"]] = rank
    for slot, lowest, highest in each("library_bounds", 3):
        check_slot(rows, slot, zone="library")
        require(
            0 <= lowest <= highest < len(rows) and state[slot][t["library_rank"]] < 0,
            f"library_bounds: invalid bounds for slot {slot}",
        )
        state[slot][t["library_lower_plus_one"]] = lowest + 1
        state[slot][t["library_upper_plus_one"]] = highest + 1
    return state


def load_outside_pool(position, rows, state, header):
    pool = position.get("outside_pool")
    if pool is None:
        return
    require(
        set(pool) == {"format", "complete", "eligible"},
        "outside_pool needs format, complete and eligible",
    )
    require(
        pool["format"] in abi.OUTSIDE_FORMAT and pool["format"] != "UNKNOWN",
        "outside_pool: unknown format",
    )
    complete = pool["complete"]
    require(
        len(complete) == PLAYERS and all(type(v) is bool for v in complete),
        "outside_pool: complete is two booleans",
    )
    eligible = set()
    for slot in pool["eligible"]:
        check_slot(rows, slot)
        require(
            rows[slot][abi.F["zone"]] in (abi.ZONE["sideboard"], abi.ZONE["outside"]),
            f"outside_pool: slot {slot} is not outside the game",
        )
        eligible.add(slot)
    for slot, row in enumerate(rows):
        if slot and row[abi.F["zone"]] in (abi.ZONE["sideboard"], abi.ZONE["outside"]):
            incarnation = row[abi.F["incarnation"]]
            state[slot][abi.TURN_OBJECT["outside_eligibility_lifetime"]] = (
                incarnation if slot in eligible else -incarnation
            )
    header[abi.H["outside_format"]] = abi.OUTSIDE_FORMAT[pool["format"]]
    header[abi.H["outside_complete"]] = sum(int(v) << p for p, v in enumerate(complete))


def load_effects(position):
    effects = [list(row) for row in position.get("effects", [])]
    require(len(effects) <= abi.EFFECTS, "Too many continuous effects")
    for row in effects:
        require(integers(row, len(abi.EFFECT)), "An effect row has EFFECT fields")
        require(
            row[abi.EFFECT["kind"]] in abi.EFFECT_KIND.values(),
            "Unknown effect kind",
        )
        require(row[abi.EFFECT["timestamp"]] >= 0, "Effect timestamps are positive")
    return effects


def load_restricted_mana(position, mana):
    lots = [list(row) for row in position.get("restricted_mana", [])]
    require(len(lots) <= abi.RESTRICTED_MANA_LOTS, "Too many restricted mana lots")
    tagged = [[0] * abi.MANA_TYPE_COUNT for _ in range(PLAYERS)]
    for player, color, restriction, amount in lots:
        require(
            player in range(PLAYERS)
            and color in range(abi.MANA_TYPE_COUNT)
            and restriction in abi.MANA_RESTRICTION.values()
            and restriction != abi.MANA_RESTRICTION["NONE"]
            and amount > 0,
            "Invalid restricted mana lot",
        )
        tagged[player][color] += amount
        require(
            tagged[player][color] <= mana[player][color],
            "Restricted mana exceeds the mana pool",
        )
    return lots


def per_player(position, name, default):
    values = position.get(name, [default] * PLAYERS)
    require(integers(values, PLAYERS), f"{name}: one integer per player")
    return values


def load_header(position, rows, combat, effects, subs):
    header = [0] * len(abi.H)
    h = abi.H
    context = position["context"]
    for key in ("turn", "phase", "active", "priority"):
        require(type(context.get(key)) is int, f"context.{key} is required")
    require(context["phase"] in abi.STEP.values(), "context.phase is a STEP code")
    turn = context["turn"]
    header[h["mode"]] = abi.MODE["IDLE"]
    header[h["winner"]] = -1
    header[h["priority_return"]] = -1
    header[h["next_instance"]] = 1
    header[h["turn"]] = turn
    header[h["turn_step"]] = context["phase"]
    header[h["active"]] = context["active"]
    header[h["priority"]] = context["priority"]
    header[h["turn_cycle"]] = 1
    header[h["combat_known"]] = 1
    header[h["actions_known"]] = 1
    header[h["life_known"]] = 3
    life = context.get("life", [STARTING_LIFE] * PLAYERS)
    require(integers(life, PLAYERS), "context.life: two integers")
    header[h["life0"]], header[h["life1"]] = life
    header[h["creature_deaths"]] = context.get("creature_deaths", 0)
    if context["phase"] in (
        abi.STEP["DECLARE_ATTACKERS"],
        abi.STEP["DECLARE_BLOCKERS"],
    ):
        header[h["combat_had_attackers"]] = int(
            any(row[abi.COMBAT["attacking"]] for row in combat)
        )
    viewer = position.get("viewer", -1)
    require(viewer in (-1, 0, 1), "viewer is -1, 0 or 1")
    header[h["viewer"]] = viewer
    seed = position.get("shuffle_seed", 1)
    require(type(seed) is int and 0 <= seed < 2**32, "shuffle_seed is a uint32")
    header[h["shuffle_rng"]] = seed if seed < 2**31 else seed - 2**32
    header[h["library_bank_capacity"]] = 1
    for player, limit in enumerate(per_player(position, "hand_limits", 7)):
        header[h["hand_limit0"] + player] = limit
    for player, limit in enumerate(per_player(position, "land_limits", 1)):
        header[h["land_limit0"] + player] = limit
    history = dict(position.get("this_turn", {}))
    unknown = set(history) - set(TURN_HISTORY)
    require(not unknown, f"this_turn: unknown histories {sorted(unknown)}")
    for name, first in TURN_HISTORY.items():
        values = history.get(name, [0] * PLAYERS)
        require(integers(values, PLAYERS), f"this_turn.{name}: two integers")
        for player, value in enumerate(values):
            header[h[first] + player] = value
    header[h["life_gained_known"]] = (1 << PLAYERS) - 1
    counters = position.get(
        "player_counters", [[0] * len(abi.PLAYER_COUNTER)] * PLAYERS
    )
    require(
        len(counters) == PLAYERS
        and all(integers(row, len(abi.PLAYER_COUNTER)) for row in counters),
        "player_counters: two rows in PLAYER_COUNTER order",
    )
    for player, row in enumerate(counters):
        for kind, value in zip(abi.PLAYER_COUNTER, row, strict=True):
            header[h[f"player_counter{player}_{kind.lower()}"]] = value
    header[h["subscription_count"]] = len(subs)
    header[h["effect_timestamp"]] = max(
        [0]
        + [row[abi.EFFECT["timestamp"]] for row in effects]
        + [row[abi.SUB["timestamp"]] for row in subs]
    )
    return header


def load_subscriptions(position, rows, state, turn):
    subs = subscriptions(rows, defer_inactive_battlefield=bool(position.get("opening")))
    for row in subs:
        timestamp = state[row[abi.SUB["source"]]][
            abi.TURN_OBJECT["attachment_timestamp"]
        ]
        row[abi.SUB["timestamp"]] = max(0, timestamp)
        if row[abi.SUB["turn_limit"]]:
            row[abi.SUB["history_turn"]] = turn
    for slot, ability, used in position.get("trigger_uses", []):
        matches = [
            row
            for row in subs
            if row[abi.SUB["source"]] == slot
            and row[abi.SUB["ability"]] == ability
            and row[abi.SUB["turn_limit"]] == 1
        ]
        require(
            len(matches) == 1 and -2 <= used <= turn,
            f"trigger_uses: no once-per-turn ability {ability} on slot {slot}",
        )
        matches[0][abi.SUB["used_turn"]] = used
    require(len(subs) <= abi.SUBSCRIPTIONS, "Too many triggered and static abilities")
    return subs


def load_opening(position, rows, header):
    """A game before the first turn: libraries (and sideboards) only."""
    opening = position["opening"]
    chooser = opening.get("chooser")
    require(chooser in (0, 1), "opening.chooser is the player choosing who starts")
    context = position["context"]
    require(
        context["turn"] == 0 and context.get("life", [20, 20]) == [20, 20],
        "An opening is at turn 0 with starting life",
    )
    libraries = [0] * PLAYERS
    for slot, row in enumerate(rows[1:], 1):
        zone = row[abi.F["zone"]]
        require(
            zone in (abi.ZONE["library"], abi.ZONE["sideboard"]),
            f"Slot {slot}: an opening has only libraries and sideboards",
        )
        require(
            row[abi.F["owner"]] in (0, 1)
            and row[abi.F["controller"]] == row[abi.F["owner"]]
            and row[abi.F["incarnation"]] == 1,
            f"Slot {slot}: an opening card needs an owner and incarnation 1",
        )
        libraries[row[abi.F["owner"]]] += zone == abi.ZONE["library"]
    require(min(libraries) >= 7, "Each library needs at least seven cards")
    require(not position.get("effects"), "An opening has no continuous effects")
    for name in (
        "noncreature_casts",
        "spell_activity",
        "cards_drawn",
        "cards_discarded",
        "library_to_graveyard",
        "noncombat_damage",
        "noncombat_damage_last_turn",
        "loyalty_activated",
    ):
        for player in range(PLAYERS):
            header[abi.H[TURN_HISTORY[name]] + player] = -1
    header[abi.H["life_gained_known"]] = 0
    header[abi.H["mode"]] = abi.MODE["OPENING"]
    header[abi.H["opening_chooser"]] = chooser
    header[abi.H["active"]] = -1
    header[abi.H["priority"]] = -1


def load(position, cards, slots=None):
    """Validate a position; return its per-game state as lists, by tensor name.

    ``cards`` maps an Arena ID to its CARD row. ``slots`` pads the object
    rows to the batch's capacity.
    """
    require(
        "objects" in position and "context" in position,
        "objects and context are required",
    )
    context = position["context"]
    for key in ("turn", "phase", "active", "priority"):
        require(type(context.get(key)) is int, f"context.{key} is required")
    rows = object_rows(position, cards)
    for slot, row in enumerate(rows[1:], 1):
        definition = row[abi.F["definition"]]
        require(
            row[abi.F["zone"]] == abi.ZONE["void"]
            or definition in cards
            or definition < 0,
            f"Slot {slot}: card {definition} is not in the card set",
        )
    turn = position["context"].get("turn", 0)
    stats = load_stats(position, rows, cards)
    combat = load_combat(position, rows)
    state = load_turn_objects(position, rows, cards, turn)
    if slots is not None:
        require(slots >= len(rows), "More objects than the batch has slots")
        # Unused slots; entering the game sets their untap permission.
        spare = load_turn_objects(
            dict(objects=[None]), [[0] * len(abi.FIELDS)], cards, turn
        )[0]
        spare[abi.TURN_OBJECT["untap_allowed"]] = -1
        state += [list(spare) for _ in range(slots - len(rows))]
    effects = load_effects(position)
    subs = load_subscriptions(position, rows, state, turn)
    header = load_header(position, rows, combat, effects, subs)
    load_outside_pool(position, rows, state, header)
    if position.get("opening") is not None:
        load_opening(position, rows, header)
    mana = position.get("mana", [[0] * abi.MANA_TYPE_COUNT for _ in range(PLAYERS)])
    require(
        len(mana) == PLAYERS and all(integers(p, abi.MANA_TYPE_COUNT) for p in mana),
        "mana: two six-color pools",
    )
    return dict(
        headers=header,
        objects=rows,
        stats=stats,
        combat=combat,
        turn_objects=state,
        effects=effects,
        subscriptions=subs,
        mana=[list(pool) for pool in mana],
        restricted_mana=load_restricted_mana(position, mana),
    )


def normalize_unused_pool_pair(pools):
    """Two sideboard card lists, or None for a seat whose pool is unknown.

    Returns None when both seats are unknown.
    """
    if pools is None:
        return None
    require(
        isinstance(pools, (list, tuple))
        and len(pools) == PLAYERS
        and all(
            pool is None
            or (
                isinstance(pool, (list, tuple))
                and all(type(card) is int and card > 0 for card in pool)
            )
            for pool in pools
        ),
        "Sideboard pools are two card lists or None",
    )
    return None if all(pool is None for pool in pools) else pools


def normalize_unused_pool_rows(pools, games):
    if pools is None:
        return None
    require(
        isinstance(pools, (list, tuple)) and len(pools) == games,
        "One sideboard-pool pair per game",
    )
    return type(pools)(normalize_unused_pool_pair(pair) for pair in pools)


def fresh_game(decks, *, chooser=0, shuffle_seed=0, sideboards=None):
    """A position before the first turn.

    ``decks`` are two lists of Arena IDs, each library in that order until
    ``RulesBatch.start_games`` shuffles it on the GPU. ``sideboards`` are two
    card lists, None for a seat whose pool is unknown.
    """
    require(len(decks) == PLAYERS, "Two decks required")
    sideboards = normalize_unused_pool_pair(sideboards)
    objects = [None]
    orders = []
    for player, deck in enumerate(decks):
        require(
            40 <= len(deck) <= abi.LIBRARY_SHUFFLE_CAPACITY,
            "A Limited deck has at least 40 cards",
        )
        orders.append(list(range(len(objects), len(objects) + len(deck))))
        objects.extend(
            dict(definition=card, owner=player, zone=abi.ZONE["library"])
            for card in deck
        )
    eligible = []
    if sideboards is not None:
        for player, pool in enumerate(sideboards):
            for card in pool or ():
                eligible.append(len(objects))
                objects.append(
                    dict(definition=card, owner=player, zone=abi.ZONE["sideboard"])
                )
    position = dict(
        objects=objects,
        context=dict(turn=0, phase=abi.STEP["UPKEEP"], active=-1, priority=-1),
        opening=dict(chooser=chooser),
        shuffle_seed=shuffle_seed,
        library_order=orders,
    )
    if sideboards is not None:
        position["outside_pool"] = dict(
            format="SANCTIONED_SIDEBOARD",
            complete=[pool is not None for pool in sideboards],
            eligible=eligible,
        )
    return position


def initial_case(decks, seed=0, *, unused_pools=None, chooser=0, catalog=None):
    """``fresh_game`` under the name the training layer uses."""
    from mtgai.rules.chance_seeds import native_seed

    return fresh_game(
        decks, chooser=chooser, shuffle_seed=native_seed(seed), sideboards=unused_pools
    )
