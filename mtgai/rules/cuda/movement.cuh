// One maintained movement service in both execution backends and build modes.
// Whole-action callers preflight through this API before publishing costs or
// simultaneous groups. Requested and actual destinations remain distinct.
__device__ int zone_movement_destination(
    int *header, const int *object, int destination, const SourceInfoState *world) {
    // CR 702.34a: the paid flashback permission follows this stack lifetime.
    // The reserved negative link tag cannot collide with positive exile links.
    if (object[F_ZONE] == Z_STACK && destination != Z_STACK &&
        object[F_EXILED_LINK] == STACK_LIFETIME_EXIT_EXILE &&
        object[F_EXILED_INCARNATION] == object[F_INCARNATION]) {
        return Z_EXILE;
    }
    // The borrowed world is captured before a whole action commits any member.
    // Null is an explicitly empty foreign-static world for isolated probes only.
    if (destination == Z_GRAVEYARD && world) {
        int replaced = player_graveyard_exiled(*world, object);
        if (replaced < 0) {
            return -1;
        }
        if (replaced) {
            return Z_EXILE;
        }
    }
    // CR 122.1h: any permanent, including a token or noncreature. One or more
    // counters create one replacement. Other origins/destinations are untouched.
    if (object[F_ZONE] == Z_BATTLEFIELD && destination == Z_GRAVEYARD) {
        int finality = object[F_FINALITY_COUNTERS];
        if (finality < 0) {
            fail(header, ERR_UNKNOWN);
            return -1;
        }
        if (finality) {
            return Z_EXILE;
        }
        // CR 614.1a: replace the death itself, before event/LKI publication.
        // The existing world carries effects and the physical target index;
        // neither source identity nor current type/color is part of this grant.
        if (world) {
            int replaced = opponent_creature_death_exiled(*world, object);
            if (replaced < 0) {
                return -1;
            }
            if (replaced) {
                return Z_EXILE;
            }
            int slot = int((object - world->objects) / OBJECT_WORDS);
            for (int index = 0; index < EFFECTS; ++index) {
                const int *effect = world->effects + index * EFFECT_WORDS;
                if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_DIES_EXILE_THIS_TURN &&
                    effect[FX_TARGET] == slot && effect[FX_INCARNATION] == object[F_INCARNATION] &&
                    effect[FX_TURN] == header[H_TURN]) {
                    return Z_EXILE;
                }
            }
        }
        return Z_GRAVEYARD;
    }
    return destination;
}

__device__ bool validate_zone_movement(
    int *header, const int *object, int destination, const SourceInfoState *world) {
    if (world && object[F_ZONE] == Z_LIBRARY &&
        !require_single_library_bank(header, object[F_OWNER])) {
        return false;
    }
    destination = zone_movement_destination(header, object, destination, world);
    if (destination < 0) {
        return false;
    }
    int owner = object[F_OWNER];
    if (object[F_ZONE] == Z_LIBRARY && destination == Z_GRAVEYARD && object[F_TOKEN] == 0 &&
        object[F_SPELL_COPY] == COPY_KIND_NONE && owner >= 0 && owner < PLAYER_COUNT &&
        header[H_LIBRARY_GRAVEYARD_CARDS0 + owner] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    return true;
}

// Whole-operation capacity precedes retained facts, library ranks and events.
// The grouped callers pass their already validated physical lifetime selections.
__device__ bool preflight_library_graveyard_history(
    const ActionState &state, const int *selected, int count, int destination) {
    int increments[PLAYER_COUNT] = {0, 0};
    for (int index = 0; index < count; ++index) {
        const int *object = state.objects + selected[index] * OBJECT_WORDS;
        int actual =
            zone_movement_destination(state.header, object, destination, state.source_info);
        if (actual < 0) {
            return false;
        }
        int owner = object[F_OWNER];
        if (object[F_ZONE] == Z_LIBRARY && actual == Z_GRAVEYARD && object[F_TOKEN] == 0 &&
            object[F_SPELL_COPY] == COPY_KIND_NONE && owner >= 0 && owner < PLAYER_COUNT) {
            ++increments[owner];
        }
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        int prior = state.header[H_LIBRARY_GRAVEYARD_CARDS0 + player];
        if (prior >= 0 && increments[player] > 2147483647 - prior) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    return true;
}

// Stage a zone event before any member of a simultaneous action changes.
__device__ bool capture_zone_movement(int *header, int *event, const int *object, int slot,
    int destination, int group, const SourceInfoState *world) {
    destination = zone_movement_destination(header, object, destination, world);
    if (destination < 0) {
        return false;
    }
    for (int word = 0; word < EVENT_WORDS; ++word) {
        event[word] = 0;
    }
    event[E_KIND] = EV_ZONE_CHANGED;
    event[E_SUBJECT] = slot;
    event[E_INCARNATION] = object[F_INCARNATION];
    event[E_CONTROLLER] = object[F_CONTROLLER];
    event[E_FROM_ZONE] = object[F_ZONE];
    event[E_TO_ZONE] = destination;
    event[E_CREATURE] = object[F_CREATURE];
    event[ZONE_EVENT_TOKEN] =
        object[F_TOKEN] == 0 || object[F_TOKEN] == 1 ? object[F_TOKEN] + 1 : 0;
    // Reuse the zone occurrence's type word for departure LKI. Capture before
    // any member moves; absence remains unknown and never falls back to print.
    if (object[F_ZONE] == Z_BATTLEFIELD && world) {
        const int *stats = world->stats + slot * STAT_WORDS;
        if (stats[STAT_INCARNATION] == object[F_INCARNATION] && stats[STAT_TYPES] >= 0 &&
            stats[STAT_TYPES] < 2147483647) {
            event[E_ENTRY_TYPES] = stats[STAT_TYPES] + 1;
        }
    }
    event[E_GROUP] = group;
    return true;
}

// Apply a previously captured move; group callers publish/match only afterwards.
__device__ void commit_zone_movement(
    int *header, int *objects, const int *event, int *logs, bool tracing, int tapped_on_entry) {
    int slot = event[E_SUBJECT];
    int *object = objects + slot * OBJECT_WORDS;
    int destination = event[E_TO_ZONE];
    int group = event[E_GROUP];
    if (object[F_ZONE] == Z_LIBRARY && destination == Z_GRAVEYARD) {
        int owner = object[F_OWNER];
        if (owner >= 0 && owner < PLAYER_COUNT) {
            int &count = header[H_LIBRARY_GRAVEYARD_CARDS0 + owner];
            if (object[F_TOKEN] == 1 || object[F_SPELL_COPY] == COPY_KIND_SPELL ||
                object[F_SPELL_COPY] == COPY_KIND_CARD) {
                // Neither tokens nor either kind of copy are physical cards.
            } else if (object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0) {
                count = -1;
            } else if (object[F_TOKEN] == 0 && object[F_SPELL_COPY] == COPY_KIND_NONE &&
                       count >= 0) {
                if (count == 2147483647) {
                    fail(header, ERR_CAPACITY);
                    return;
                }
                ++count;
            }
        } else {
            header[H_LIBRARY_GRAVEYARD_CARDS0] = header[H_LIBRARY_GRAVEYARD_CARDS1] = -1;
        }
    }
    bool creature_death =
        object[F_ZONE] == Z_BATTLEFIELD && destination == Z_GRAVEYARD && object[F_CREATURE] == 1;
    if (creature_death && header[H_CREATURE_DEATHS] >= 0) {
        ++header[H_CREATURE_DEATHS];
    }
    // CR400.7/707.2: departure facts were captured before this reset. A
    // physical card's new off-battlefield object has its physical printing;
    // tokens and spell/card copies keep their separate existing identities.
    if (object[F_ZONE] == Z_BATTLEFIELD && destination != Z_BATTLEFIELD && object[F_TOKEN] == 0 &&
        object[F_SPELL_COPY] == COPY_KIND_NONE) {
        object[F_DEFINITION] = object[F_PRINTED_DEFINITION];
        object[F_CREATURE] = object[F_PRINTED_CREATURE];
    }
    object[F_ZONE] = destination;
    ++object[F_INCARNATION];
    object[F_CONTROLLER] = object[F_OWNER];
    object[F_TAPPED] = destination == Z_BATTLEFIELD ? tapped_on_entry : 0;
    object[F_DAMAGE] = 0;
    object[F_ATTACHED] = 0;
    object[F_ATTACHED_INCARNATION] = 0;
    object[F_EXILED_LINK] = 0;
    object[F_EXILED_INCARNATION] = 0;
    for (int counter = F_COUNTERS; counter <= F_FINALITY_COUNTERS; ++counter) {
        object[counter] = 0;
    }
    trace(header, logs, T_EVENT, slot, event[E_INCARNATION], 0, EV_ZONE_CHANGED, destination, group,
        tracing);
}

__device__ void move_object(int *header, int *objects, int *events, int slot, int destination,
    int group, int *logs, bool tracing, const SourceInfoState *source_info, bool preserve_captured,
    int tapped_on_entry) {
    const int *object = objects + slot * OBJECT_WORDS;
    if (!validate_zone_movement(header, object, destination, source_info)) {
        return;
    }
    if (source_info) {
        if (!retain_departing_source(*source_info, slot, preserve_captured)) {
            return;
        }
    } else if (object[F_ZONE] == Z_BATTLEFIELD) {
        fail(header, ERR_PROGRAM);
        return;
    }
    int *event = events + header[H_EVENT_COUNT]++ * EVENT_WORDS;
    capture_zone_movement(header, event, object, slot, destination, group, source_info);
    commit_zone_movement(header, objects, event, logs, tracing, tapped_on_entry);
}

// The caller preflights eligibility, replacement/fact/event capacity and owns
// the action boundary/continuation. Costs and effects publish the same action.
__device__ void commit_sacrifice(int *header, int *objects, int *events, int slot, int player,
    int ability, int instance, int *logs, bool tracing, const SourceInfoState *source_info) {
    const int *object = objects + slot * OBJECT_WORDS;
    int incarnation = object[F_INCARNATION];
    turn_event(header, events, EV_SACRIFICED, slot, incarnation, player, object[F_CREATURE]);
    int *event = events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
    event[E_FROM_ZONE] = Z_BATTLEFIELD;
    event[E_TO_ZONE] = zone_movement_destination(header, object, Z_GRAVEYARD, source_info);
    event[E_ABILITY] = ability;
    trace(header, logs, T_SACRIFICE, slot, incarnation, instance, ability, 0,
        header[H_BOUNDARY_GROUP], tracing);
    move_object(header, objects, events, slot, Z_GRAVEYARD, header[H_BOUNDARY_GROUP], logs, tracing,
        source_info);
    event = events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
    event[E_TURN_STEP] = header[H_TURN_STEP];
    event[E_TURN] = header[H_TURN];
}
