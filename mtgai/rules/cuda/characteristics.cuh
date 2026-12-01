// Three-valued current subtype service (CR 205.3d,g,j,m). Known subtype
// matches/nonmatches require no irrelevant current-type fact.
__device__ int current_subtype_matches(const int *object, const int *stat, int subtype) {
    if (subtype <= 0 ||
        (subtype &
            ~(SUBTYPE_JACE | SUBTYPE_EQUIPMENT | SUBTYPE_THOPTER | SUBTYPE_ANGEL | SUBTYPE_AURA)) ||
        stat[STAT_INCARNATION] != object[F_INCARNATION]) {
        return -1;
    }
    if ((subtype & SUBTYPE_AURA) && stat[STAT_AURA] < 0) {
        return -1;
    }
    if (subtype & SUBTYPE_AURA) {
        if (!stat[STAT_AURA]) {
            return 0;
        }
        subtype &= ~SUBTYPE_AURA;
        if (!subtype) {
            return 1;
        }
    }
    if (stat[STAT_SUBTYPES] >= 0) {
        return (stat[STAT_SUBTYPES] & subtype) == subtype;
    }
    int types = stat[STAT_TYPES];
    if (types < 0) {
        return -1;
    }
    if (((subtype & (SUBTYPE_THOPTER | SUBTYPE_ANGEL)) &&
            !(types & (TYPE_CREATURE | TYPE_KINDRED))) ||
        ((subtype & SUBTYPE_JACE) && !(types & TYPE_PLANESWALKER)) ||
        ((subtype & SUBTYPE_EQUIPMENT) && !(types & TYPE_ARTIFACT))) {
        return 0;
    }
    return -1;
}

// Characteristic evaluation shared by roots, combat, SBA, mana costs and LKI.
// Private implementation helpers stay out of the shared development header.
// Exact set union over physical cards, independent of controller and subtype.
// A missing current face, cardness or type is unavailable knowledge, not zero.
__device__ inline int graveyard_card_type_count(const ContinuousRulesView &view) {
    int types = 0;
    const int mask = TYPE_CREATURE | TYPE_LAND | TYPE_ARTIFACT | TYPE_ENCHANTMENT |
                     TYPE_PLANESWALKER | TYPE_INSTANT | TYPE_SORCERY | TYPE_BATTLE | TYPE_KINDRED;
    for (int slot = 1; slot < view.slots; ++slot) {
        const int *object = view.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_GRAVEYARD || object[F_TOKEN] == 1 || object[F_SPELL_COPY] > 0) {
            continue;
        }
        if (object[F_TOKEN] != 0 || object[F_SPELL_COPY] < 0) {
            return -1;
        }
        int current = current_public_card_types(
            object, view.stats ? view.stats + slot * STAT_WORDS : nullptr, view.definitions);
        if (current < 0 || (current & ~mask)) {
            return -1;
        }
        types |= current;
    }
    return __popc((unsigned int)types);
}

__device__ inline const int *characteristic_pt_definition(
    const int *object, const PublicCardTypesView &definitions) {
    if (object[F_ZONE] == Z_VOID || object[F_DEFINITION] <= 0) {
        return nullptr;
    }
    const int *definition =
        find_card_definition(definitions.rows, definitions.count, object[F_DEFINITION]);
    return definition && definition[CARD_CHARACTERISTIC_PT] ? definition : nullptr;
}

// CR 109.5/305.6: current controlled lands, including typed nonbasics.
__device__ inline int domain_land_type_count(const ContinuousRulesView &view, const int *source) {
    int player = source[F_CONTROLLER];
    if (source[F_ZONE] != Z_BATTLEFIELD && source[F_ZONE] != Z_STACK) {
        player = source[F_OWNER];
    }
    if (player < 0 || player >= PLAYER_COUNT) {
        return -1;
    }
    int types = 0;
    bool unknown = false;
    for (int slot = 1; slot < view.slots; ++slot) {
        const int *object = view.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_BATTLEFIELD ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        const int *stat = view.stats + slot * STAT_WORDS;
        int current = current_public_card_types(object, stat, view.definitions);
        if (current >= 0 && !(current & TYPE_LAND)) {
            continue;
        }
        if (current < 0 || object[F_CONTROLLER] < 0 ||
            stat[STAT_INCARNATION] != object[F_INCARNATION] || stat[STAT_BASIC_LAND_TYPES] < 0) {
            unknown = true;
            continue;
        }
        types |= stat[STAT_BASIC_LAND_TYPES];
    }
    return unknown && types != 31 ? -1 : __popc((unsigned int)types);
}

__device__ inline int characteristic_pt_count(const ContinuousRulesView &view, const int *object) {
    const int *definition = characteristic_pt_definition(object, view.definitions);
    return definition && definition[CARD_CHARACTERISTIC_PT] == 2
               ? domain_land_type_count(view, object)
               : graveyard_card_type_count(view);
}

// Availability is separate from a strict P/T query. An unrelated nonbattlefield
// object can retain unknown characteristics without stopping other rules work.
__device__ inline bool cda_inputs_available(
    const ContinuousRulesView &view, const int *effects, int slot) {
    const int *object = view.objects + slot * OBJECT_WORDS;
    if (object[F_COUNTERS] < 0 || object[F_MINUS_COUNTERS] < 0) {
        return false;
    }
    for (int index = 0; index < EFFECTS; ++index) {
        const int *effect = effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_TARGET] == slot &&
            effect[FX_INCARNATION] == object[F_INCARNATION] &&
            effect[FX_KIND] == FX_KIND_BASE_POWER_TOUGHNESS) {
            return true;
        }
    }
    return ability_loss_timestamp(
               view.effects, view.objects, view.subscriptions, view.count, slot, view.slots) ||
           characteristic_pt_count(view, object) >= 0;
}

// Known noncards never contribute. Missing token/owner facts are errors only
// when known cards have not already proved a threshold; no identity is needed.
__device__ int current_zone_card_threshold(
    const ContinuousRulesView &view, int controller, int zone, int minimum) {
    int count = 0;
    int unknown = 0;
    for (int candidate = 1; candidate < view.slots; ++candidate) {
        const int *object = view.objects + candidate * OBJECT_WORDS;
        if (object[F_ZONE] != zone || object[F_TOKEN] == 1 || object[F_SPELL_COPY] > 0) {
            continue;
        }
        if (object[F_OWNER] >= 0 && object[F_OWNER] < PLAYER_COUNT &&
            object[F_OWNER] != controller) {
            continue;
        }
        if (object[F_TOKEN] != 0 || object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT ||
            object[F_SPELL_COPY] < 0) {
            ++unknown;
            continue;
        }
        count += object[F_OWNER] == controller;
    }
    // Missing cardness is immaterial when even every possible candidate cannot
    // reach the threshold, just as a sufficient known count proves it true.
    if (count >= minimum) {
        return 1;
    }
    return count + unknown < minimum ? 0 : -1;
}

// Threshold payload owns FROM_ZONE/minimum, STATIC_VALUE/power, TO_ZONE/toughness,
// and GRANTED_KEYWORDS. It is evaluated from current facts, never a cached flag.
__device__ inline int current_zone_threshold(const ContinuousRulesView &view, const int *rule) {
    const int *source = view.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
    if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT ||
        rule[SUB_RELATION] != REL_CONTROLLER || rule[SUB_FROM_ZONE] != Z_GRAVEYARD ||
        rule[SUB_CONDITION_MIN] <= 0 || rule[SUB_GRANTED_KEYWORDS] < 0 ||
        (rule[SUB_GRANTED_KEYWORDS] & ~KEYWORD_MASK)) {
        return -1;
    }
    return current_zone_card_threshold(
        view, source[F_CONTROLLER], rule[SUB_FROM_ZONE], rule[SUB_CONDITION_MIN]);
}
// This static tag owns STATIC_VALUE/CONDITION_MIN/GRANTED_KEYWORDS as
// additive P/T/keywords. Recipient membership is live, shared by layers 6/7c.
__device__ inline int controlled_creature_token_recipient(
    const ContinuousRulesView &view, const int *rule, int slot) {
    const int *source = view.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
    const int *recipient = view.objects + slot * OBJECT_WORDS;
    if (recipient[F_ZONE] != Z_BATTLEFIELD || recipient[F_TOKEN] == 0) {
        return 0;
    }
    if (recipient[F_TOKEN] < 0 || source[F_CONTROLLER] < 0 || recipient[F_CONTROLLER] < 0 ||
        !view.stats) {
        return -1;
    }
    if (source[F_CONTROLLER] != recipient[F_CONTROLLER]) {
        return 0;
    }
    const int *stat = view.stats + slot * STAT_WORDS;
    if (stat[STAT_INCARNATION] != recipient[F_INCARNATION] || stat[STAT_TYPES] < 0) {
        return -1;
    }
    return (stat[STAT_TYPES] & TYPE_CREATURE) != 0;
}

__device__ inline int static_keyword_grants(
    const ContinuousRulesView &view, int slot, const int *noncombat_damage_received) {
    const int *recipient = view.objects + slot * OBJECT_WORDS;
    if (recipient[F_ZONE] != Z_BATTLEFIELD) {
        return 0;
    }
    int granted = 0;
    int loss = ability_loss_timestamp(
        view.effects, view.objects, view.subscriptions, view.count, slot, view.slots);
    for (int index = 0; index < view.count; ++index) {
        const int *rule = view.subscriptions + index * SUB_WORDS;
        int kind = rule[SUB_STATIC_RULE];
        if (ability_loss_timestamp(view.effects, view.objects, view.subscriptions, view.count,
                rule[SUB_SOURCE], view.slots) ||
            (loss && rule[SUB_TIMESTAMP] <= loss)) {
            continue;
        }
        if (!rule[SUB_ENABLED] || !rule[SUB_ACTIVE] ||
            (kind != STATIC_CONTROLLER_CREATURE_KEYWORDS &&
                kind != STATIC_CONTROLLER_TYPED_KEYWORDS &&
                kind != STATIC_CONTROLLER_CREATURE_TOKEN_STATS &&
                kind != STATIC_CONTROLLER_LAND_KEYWORDS && kind != STATIC_EQUIPPED_CREATURE_STATS &&
                kind != STATIC_ATTACHED_CREATURE_STATS &&
                kind != STATIC_SELF_CONTROLLED_SUBTYPE_KEYWORDS &&
                kind != STATIC_SELF_CONTROLLER_TURN_KEYWORDS &&
                kind != STATIC_SELF_OPPONENT_NONCOMBAT_DAMAGE_KEYWORDS &&
                kind != STATIC_SELF_NO_LIFETIME_COMBAT_DAMAGE_KEYWORDS &&
                kind != STATIC_SELF_CONTROLLER_ZONE_THRESHOLD) ||
            !live_source(view.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], view.slots)) {
            continue;
        }
        if (kind == STATIC_CONTROLLER_TYPED_KEYWORDS) {
            const int *source = view.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
            if (source[F_DEFINITION] != rule[SUB_DEFINITION]) {
                continue;
            }
            if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT ||
                recipient[F_CONTROLLER] < 0 || recipient[F_CONTROLLER] >= PLAYER_COUNT) {
                return -1;
            }
            if (source[F_CONTROLLER] != recipient[F_CONTROLLER]) {
                continue;
            }
            // CONTROLLER_TYPED_KEYWORDS owns FROM_ZONE as a conjunctive type mask.
            const int required_types = rule[SUB_FROM_ZONE];
            const int type_mask = TYPE_CREATURE | TYPE_LAND | TYPE_ARTIFACT | TYPE_ENCHANTMENT |
                                  TYPE_PLANESWALKER | TYPE_INSTANT | TYPE_SORCERY | TYPE_BATTLE |
                                  TYPE_KINDRED;
            if (!view.stats || required_types <= 0 || (required_types & ~type_mask) ||
                rule[SUB_STATIC_VALUE] <= 0 || (rule[SUB_STATIC_VALUE] & ~KEYWORD_MASK)) {
                return -1;
            }
            const int *stat = view.stats + slot * STAT_WORDS;
            if (stat[STAT_INCARNATION] != recipient[F_INCARNATION] || stat[STAT_TYPES] < 0) {
                return -1;
            }
            if ((stat[STAT_TYPES] & required_types) == required_types) {
                granted |= rule[SUB_STATIC_VALUE];
            }
            continue;
        }
        if (kind == STATIC_CONTROLLER_CREATURE_TOKEN_STATS) {
            const int *source = view.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
            if (source[F_DEFINITION] != rule[SUB_DEFINITION]) {
                continue;
            }
            int match = controlled_creature_token_recipient(view, rule, slot);
            if (match < 0 || rule[SUB_GRANTED_KEYWORDS] < 0 ||
                (rule[SUB_GRANTED_KEYWORDS] & ~KEYWORD_MASK)) {
                return -1;
            }
            if (match) {
                granted |= rule[SUB_GRANTED_KEYWORDS];
            }
            continue;
        }
        bool subtype_recipient =
            kind == STATIC_CONTROLLER_CREATURE_KEYWORDS && rule[SUB_PREDICATE_VALUE] != 0;
        if (kind == STATIC_CONTROLLER_LAND_KEYWORDS) {
            if (!view.stats) {
                return -1;
            }
            const int *types = view.stats + slot * STAT_WORDS;
            if (types[STAT_INCARNATION] != recipient[F_INCARNATION] || types[STAT_TYPES] < 0) {
                return -1;
            }
            if (!(types[STAT_TYPES] & TYPE_LAND)) {
                continue;
            }
        } else if (kind == STATIC_CONTROLLER_CREATURE_KEYWORDS && !subtype_recipient) {
            const int *grant_source = view.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
            if (grant_source[F_DEFINITION] != rule[SUB_DEFINITION] ||
                (grant_source[F_CONTROLLER] >= 0 && recipient[F_CONTROLLER] >= 0 &&
                    grant_source[F_CONTROLLER] != recipient[F_CONTROLLER]) ||
                (rule[SUB_TO_ZONE] == 1 && rule[SUB_SOURCE] == slot)) {
                continue;
            }
            // Layer-6 recipients use current type, not printed/imported cardness.
            // A type-only fact is sufficient; no irrelevant P/T is required.
            if (!view.stats) {
                return -1;
            }
            const int *stat = view.stats + slot * STAT_WORDS;
            if (stat[STAT_INCARNATION] != recipient[F_INCARNATION] || stat[STAT_TYPES] < 0) {
                return -1;
            }
            if (!(stat[STAT_TYPES] & TYPE_CREATURE)) {
                continue;
            }
        } else if (!subtype_recipient && recipient[F_CREATURE] == 0) {
            continue;
        }
        const int *source = view.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (source[F_DEFINITION] != rule[SUB_DEFINITION]) {
            continue;
        }
        if (kind == STATIC_SELF_CONTROLLER_ZONE_THRESHOLD) {
            if (rule[SUB_SOURCE] != slot) {
                continue;
            }
            int active = current_zone_threshold(view, rule);
            if (active < 0) {
                return -1;
            }
            if (active) {
                granted |= rule[SUB_GRANTED_KEYWORDS];
            }
            continue;
        }
        if (kind == STATIC_SELF_NO_LIFETIME_COMBAT_DAMAGE_KEYWORDS) {
            if (rule[SUB_SOURCE] != slot) {
                continue;
            }
            if (!view.stats || rule[SUB_STATIC_VALUE] <= 0 ||
                (rule[SUB_STATIC_VALUE] & ~KEYWORD_MASK)) {
                return -1;
            }
            const int *history = view.stats + slot * STAT_WORDS;
            if (history[STAT_INCARNATION] != recipient[F_INCARNATION] ||
                history[STAT_LIFETIME_COMBAT_DAMAGE] < 0 ||
                history[STAT_LIFETIME_COMBAT_DAMAGE] > 1) {
                return -1;
            }
            if (!history[STAT_LIFETIME_COMBAT_DAMAGE]) {
                granted |= rule[SUB_STATIC_VALUE];
            }
            continue;
        }
        if (kind == STATIC_SELF_OPPONENT_NONCOMBAT_DAMAGE_KEYWORDS) {
            if (rule[SUB_SOURCE] != slot) {
                continue;
            }
            if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT ||
                !noncombat_damage_received || rule[SUB_STATIC_VALUE] <= 0 ||
                (rule[SUB_STATIC_VALUE] & ~KEYWORD_MASK)) {
                return -1;
            }
            int damage = noncombat_damage_received[1 - source[F_CONTROLLER]];
            if (damage < 0 || damage > 1) {
                return -1;
            }
            if (damage) {
                granted |= rule[SUB_STATIC_VALUE];
            }
            continue;
        }
        if (kind == STATIC_SELF_CONTROLLER_TURN_KEYWORDS) {
            if (rule[SUB_SOURCE] != slot) {
                continue;
            }
            if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT ||
                view.active_player < 0 || view.active_player >= PLAYER_COUNT ||
                rule[SUB_STATIC_VALUE] <= 0 || (rule[SUB_STATIC_VALUE] & ~KEYWORD_MASK)) {
                return -1;
            }
            if (source[F_CONTROLLER] == view.active_player) {
                granted |= rule[SUB_STATIC_VALUE];
            }
            continue;
        }
        if (kind == STATIC_SELF_CONTROLLED_SUBTYPE_KEYWORDS) {
            if (rule[SUB_SOURCE] != slot) {
                continue;
            }
            if (!view.stats || rule[SUB_FROM_ZONE] != TYPE_PLANESWALKER ||
                rule[SUB_CONDITION_MIN] <= 0 || rule[SUB_STATIC_VALUE] <= 0 ||
                (rule[SUB_STATIC_VALUE] & ~KEYWORD_MASK) || source[F_CONTROLLER] < 0 ||
                source[F_CONTROLLER] >= PLAYER_COUNT) {
                return -1;
            }
            bool matched = false, unknown = false;
            for (int candidate = 1; candidate < view.slots; ++candidate) {
                const int *object = view.objects + candidate * OBJECT_WORDS;
                if (object[F_ZONE] != Z_BATTLEFIELD) {
                    continue;
                }
                if (object[F_CONTROLLER] < 0 || object[F_CONTROLLER] >= PLAYER_COUNT) {
                    unknown = true;
                    continue;
                }
                if (object[F_CONTROLLER] != source[F_CONTROLLER]) {
                    continue;
                }
                const int *stat = view.stats + candidate * STAT_WORDS;
                if (stat[STAT_INCARNATION] != object[F_INCARNATION] || stat[STAT_TYPES] < 0) {
                    unknown = true;
                    continue;
                }
                if (!(stat[STAT_TYPES] & rule[SUB_FROM_ZONE])) {
                    continue;
                }
                if (stat[STAT_SUBTYPES] < 0) {
                    unknown = true;
                    continue;
                }
                matched |=
                    (stat[STAT_SUBTYPES] & rule[SUB_CONDITION_MIN]) == rule[SUB_CONDITION_MIN];
            }
            if (matched) {
                granted |= rule[SUB_STATIC_VALUE];
            } else if (unknown) {
                return -1;
            }
            continue;
        }
        if (kind == STATIC_EQUIPPED_CREATURE_STATS || kind == STATIC_ATTACHED_CREATURE_STATS) {
            int target = attached_creature_recipient(
                view.objects, view.slots, rule[SUB_SOURCE], rule[SUB_INCARNATION]);
            if (target < 0 || rule[SUB_GRANTED_KEYWORDS] < 0 ||
                (rule[SUB_GRANTED_KEYWORDS] & ~KEYWORD_MASK)) {
                return -1;
            }
            if (target == slot) {
                granted |= rule[SUB_GRANTED_KEYWORDS];
            }
            continue;
        }
        if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT ||
            recipient[F_CONTROLLER] < 0 || recipient[F_CONTROLLER] >= PLAYER_COUNT) {
            return -1;
        }
        if (source[F_CONTROLLER] != recipient[F_CONTROLLER]) {
            continue;
        }
        if ((kind != STATIC_CONTROLLER_LAND_KEYWORDS &&
                kind != STATIC_CONTROLLER_CREATURE_KEYWORDS && !subtype_recipient &&
                recipient[F_CREATURE] != 1) ||
            rule[SUB_STATIC_VALUE] <= 0 || (rule[SUB_STATIC_VALUE] & ~KEYWORD_MASK)) {
            return -1;
        }
        // A subtype replaces the ordinary creature recipient restriction:
        // Kindred Thopter permanents also have the ability (CR 205.3m).
        // PREDICATE_VALUE is otherwise unused by statics; no view width changes.
        if (subtype_recipient) {
            if (rule[SUB_PREDICATE_VALUE] < 0 || !view.stats) {
                return -1;
            }
            const int *stat = view.stats + slot * STAT_WORDS;
            int match = current_subtype_matches(recipient, stat, rule[SUB_PREDICATE_VALUE]);
            if (match < 0) {
                return -1;
            }
            if (!match) {
                continue;
            }
        }
        // This static-rule tag owns FROM_ZONE/CONDITION_MIN as an optional
        // recipient counter field (+1 encoding) and positive live threshold.
        if (rule[SUB_TO_ZONE] < 0 || rule[SUB_TO_ZONE] > 1) {
            return -1;
        }
        if (rule[SUB_TO_ZONE] && rule[SUB_SOURCE] == slot) {
            continue;
        }
        int criterion = rule[SUB_FROM_ZONE];
        int minimum = rule[SUB_CONDITION_MIN];
        int counter_match = recipient_counter_matches(recipient, criterion, minimum);
        if (counter_match < 0) {
            return -1;
        }
        if (!counter_match) {
            continue;
        }
        granted |= rule[SUB_STATIC_VALUE];
    }
    return granted;
}

// Shared current-keyword projection for recalculation and source LKI. A grant
// earlier in the same resolving effect must be visible before the next SBA.
__device__ int current_keyword_mask(const int *stats, const int *effects, int slot, int incarnation,
    const ContinuousRulesView &view, const int *noncombat_damage_received) {
    int granted = static_keyword_grants(view, slot, noncombat_damage_received);
    if (granted < 0) {
        return -1;
    }
    int loss = ability_loss_timestamp(
        view.effects, view.objects, view.subscriptions, view.count, slot, view.slots);
    int keywords = (loss ? 0 : stats[STAT_UNDERLYING_KEYWORDS]) | granted;
    for (int index = 0; index < EFFECTS; ++index) {
        const int *effect = effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_TARGET] == slot &&
            effect[FX_INCARNATION] == incarnation && (!loss || effect[FX_TIMESTAMP] > loss)) {
            keywords |= effect[FX_KEYWORDS];
        }
    }
    return keywords;
}

// Compatibility for consumers without a world-history observation. A relevant
// unknown conditional remains unknown; absence never becomes zero damage.
__device__ int current_keyword_mask(const int *stats, const int *effects, int slot, int incarnation,
    const ContinuousRulesView &view) {
    return current_keyword_mask(stats, effects, slot, incarnation, view, nullptr);
}

// Static payloads are tagged by STATIC_RULE. Counted power uses FROM_ZONE,
// CONDITION_MIN and STATIC_VALUE as zone/divisor/delta; TO_ZONE is its optional
// union-type mask (zero means every card). Equipped stats use
// STATIC_VALUE/CONDITION_MIN as power/toughness. Typed Python declarations own
// serialization; controller keywords use FROM_ZONE/CONDITION_MIN for an optional
// recipient counter criterion. Trigger predicates are never interpreted here.
__device__ inline bool static_characteristic_modifiers(int *header, const ContinuousRulesView &view,
    int slot, long long &power, long long &toughness, bool power_needed, bool toughness_needed) {
    power = toughness = 0;
    const int *recipient = view.objects + slot * OBJECT_WORDS;
    if (recipient[F_ZONE] != Z_BATTLEFIELD || recipient[F_CREATURE] != 1) {
        return true;
    }
    for (int index = 0; index < view.count; ++index) {
        const int *rule = view.subscriptions + index * SUB_WORDS;
        int kind = rule[SUB_STATIC_RULE];
        if (ability_loss_timestamp(view.effects, view.objects, view.subscriptions, view.count,
                rule[SUB_SOURCE], view.slots)) {
            continue;
        }
        if (!rule[SUB_ACTIVE] || !rule[SUB_ENABLED] ||
            (kind != STATIC_SELF_CONTROLLER_ZONE_COUNT_POWER &&
                kind != STATIC_EQUIPPED_CREATURE_STATS && kind != STATIC_ATTACHED_CREATURE_STATS &&
                kind != STATIC_SELF_CONTROLLER_ZONE_THRESHOLD &&
                kind != STATIC_CONTROLLER_CREATURE_STATS &&
                kind != STATIC_CONTROLLER_CREATURE_TOKEN_STATS) ||
            !source_in_zone(view.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], view.slots,
                kind == STATIC_CONTROLLER_CREATURE_STATS ? Z_COMMAND : Z_BATTLEFIELD)) {
            continue;
        }
        const int *source = view.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (source[F_DEFINITION] != rule[SUB_DEFINITION]) {
            continue;
        }
        if ((!power_needed || !rule[SUB_STATIC_VALUE]) &&
            (!toughness_needed || kind == STATIC_SELF_CONTROLLER_ZONE_COUNT_POWER ||
                !(kind == STATIC_SELF_CONTROLLER_ZONE_THRESHOLD ? rule[SUB_TO_ZONE]
                                                                : rule[SUB_CONDITION_MIN]))) {
            continue;
        }
        if (kind == STATIC_EQUIPPED_CREATURE_STATS || kind == STATIC_ATTACHED_CREATURE_STATS) {
            int target = attached_creature_recipient(
                view.objects, view.slots, rule[SUB_SOURCE], rule[SUB_INCARNATION]);
            if (target < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (target == slot) {
                power += rule[SUB_STATIC_VALUE];
                toughness += rule[SUB_CONDITION_MIN];
            }
            continue;
        }
        if (kind == STATIC_CONTROLLER_CREATURE_TOKEN_STATS) {
            int match = controlled_creature_token_recipient(view, rule, slot);
            if (match < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (match) {
                power += rule[SUB_STATIC_VALUE];
                toughness += rule[SUB_CONDITION_MIN];
            }
            continue;
        }
        if (kind == STATIC_CONTROLLER_CREATURE_STATS) {
            if (source[F_CONTROLLER] < 0 || recipient[F_CONTROLLER] < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (source[F_CONTROLLER] == recipient[F_CONTROLLER]) {
                power += rule[SUB_STATIC_VALUE];
                toughness += rule[SUB_CONDITION_MIN];
            }
            continue;
        }
        if (rule[SUB_SOURCE] != slot) {
            continue;
        }
        if (kind == STATIC_SELF_CONTROLLER_ZONE_THRESHOLD) {
            int active = current_zone_threshold(view, rule);
            if (active < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (active) {
                power += rule[SUB_STATIC_VALUE];
                toughness += rule[SUB_TO_ZONE];
            }
            continue;
        }
        if (rule[SUB_CONDITION_MIN] <= 0 || rule[SUB_FROM_ZONE] != Z_GRAVEYARD ||
            rule[SUB_RELATION] != REL_CONTROLLER) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        if (recipient[F_CONTROLLER] < 0 || recipient[F_CONTROLLER] >= PLAYER_COUNT) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        int count = 0;
        for (int candidate = 1; candidate < view.slots; ++candidate) {
            const int *object = view.objects + candidate * OBJECT_WORDS;
            if (object[F_ZONE] != rule[SUB_FROM_ZONE] || object[F_TOKEN] == 1 ||
                object[F_SPELL_COPY] > 0 ||
                (object[F_OWNER] >= 0 && object[F_OWNER] < PLAYER_COUNT &&
                    object[F_OWNER] != recipient[F_CONTROLLER])) {
                continue;
            }
            if (object[F_TOKEN] != 0 || object[F_SPELL_COPY] < 0 || object[F_OWNER] < 0 ||
                object[F_OWNER] >= PLAYER_COUNT) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (rule[SUB_TO_ZONE]) {
                int types = current_public_card_types(object,
                    view.stats ? view.stats + candidate * STAT_WORDS : nullptr, view.definitions);
                if (types < 0) {
                    fail(header, ERR_UNKNOWN);
                    return false;
                }
                if (!(types & rule[SUB_TO_ZONE])) {
                    continue;
                }
            }
            ++count;
        }
        power += (long long)(count / rule[SUB_CONDITION_MIN]) * rule[SUB_STATIC_VALUE];
    }
    return true;
}

// CR611.3/613.6: a live attached rule starts in layer 4. Its later base
// setter continues in 7b even when layer 6 removes abilities from its source.
__device__ inline bool attached_animation_applies(
    const int *rule, const int *objects, int slots, int target) {
    if (rule[SUB_STATIC_RULE] != STATIC_ATTACHED_ANIMATION || !rule[SUB_ENABLED] ||
        !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots) || target <= 0 ||
        target >= slots || objects[target * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD) {
        return false;
    }
    const int *source = objects + rule[SUB_SOURCE] * OBJECT_WORDS;
    return source[F_DEFINITION] == rule[SUB_DEFINITION] && source[F_ATTACHED] == target &&
           source[F_ATTACHED_INCARNATION] == objects[target * OBJECT_WORDS + F_INCARNATION];
}

// Restore exact layer inputs before applying live additive type effects. This
// cache never supplies facts to a new incarnation or invents missing root types.
__device__ bool apply_attached_type_layers(
    int *header, int *objects, int *stats, int slots, const int *subscriptions) {
    for (int slot = 1; slot < slots; ++slot) {
        int *object = objects + slot * OBJECT_WORDS;
        int *current = stats + slot * STAT_WORDS;
        int prior = current[STAT_TYPE_LAYER_INCARNATION];
        if (prior && prior == object[F_INCARNATION] &&
            current[STAT_INCARNATION] == object[F_INCARNATION]) {
            current[STAT_TYPES] = current[STAT_TYPE_LAYER_TYPES];
            object[F_CREATURE] = current[STAT_TYPE_LAYER_CREATURE];
            current[STAT_KNOWN] = current[STAT_TYPE_LAYER_KNOWN];
            current[STAT_CREATURE_TYPES_KNOWN] = current[STAT_TYPE_LAYER_CREATURE_TYPES_KNOWN];
            for (int word = 0; word < CREATURE_TYPE_ID_WORDS; ++word) {
                current[STAT_CREATURE_TYPES_0 + word] =
                    current[STAT_TYPE_LAYER_CREATURE_TYPES_0 + word];
            }
        } else if (prior && object[F_ZONE] != Z_BATTLEFIELD) {
            // CR400.7: the new card is no longer the animated permanent.
            object[F_CREATURE] = object[F_PRINTED_CREATURE];
        }
        current[STAT_TYPE_LAYER_INCARNATION] = 0;
    }
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_ATTACHED_ANIMATION || !rule[SUB_ENABLED] ||
            !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots)) {
            continue;
        }
        int target = objects[rule[SUB_SOURCE] * OBJECT_WORDS + F_ATTACHED];
        if (!attached_animation_applies(rule, objects, slots, target)) {
            continue;
        }
        int *object = objects + target * OBJECT_WORDS;
        int *current = stats + target * STAT_WORDS;
        int identity = rule[SUB_PREDICATE_VALUE] - CREATURE_TYPE_ID_FIRST;
        if (identity < 0 || identity >= CREATURE_TYPE_ID_COUNT || rule[SUB_TIMESTAMP] <= 0) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        if (current[STAT_INCARNATION] != object[F_INCARNATION] || current[STAT_TYPES] < 0 ||
            object[F_CREATURE] < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (!current[STAT_TYPE_LAYER_INCARNATION]) {
            current[STAT_TYPE_LAYER_INCARNATION] = object[F_INCARNATION];
            current[STAT_TYPE_LAYER_TYPES] = current[STAT_TYPES];
            current[STAT_TYPE_LAYER_CREATURE] = object[F_CREATURE];
            current[STAT_TYPE_LAYER_KNOWN] = current[STAT_KNOWN];
            current[STAT_TYPE_LAYER_CREATURE_TYPES_KNOWN] = current[STAT_CREATURE_TYPES_KNOWN];
            for (int word = 0; word < CREATURE_TYPE_ID_WORDS; ++word) {
                current[STAT_TYPE_LAYER_CREATURE_TYPES_0 + word] =
                    current[STAT_CREATURE_TYPES_0 + word];
            }
        }
        current[STAT_TYPES] |= TYPE_CREATURE;
        object[F_CREATURE] = 1;
        current[STAT_KNOWN] = PT_KNOWLEDGE_BOTH;
        current[STAT_CREATURE_TYPES_0 + identity / CREATURE_TYPE_ID_BITS] |=
            1 << (identity % CREATURE_TYPE_ID_BITS);
    }
    return true;
}

// One evaluator for current P/T, root verification, combat/SBA and predeparture
// source information. Cached current values never become extra contributions.
__device__ bool current_power_toughness(int *header, const int *objects, const int *stats,
    const int *effects, int slot, const ContinuousRulesView &view, long long &power,
    long long &toughness) {
    const int *object = objects + slot * OBJECT_WORDS;
    if (object[F_COUNTERS] < 0 || object[F_MINUS_COUNTERS] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    long long base_power = stats[STAT_UNDERLYING_POWER];
    long long base_toughness = stats[STAT_UNDERLYING_TOUGHNESS];
    long long added_power = 0, added_toughness = 0;
    int base_timestamp = 0;
    // CR 613.4b/c: creation order selects a base setter within 7b;
    // counters/additive modifiers then apply in 7c, regardless of slot/order.
    for (int index = 0; index < EFFECTS; ++index) {
        const int *effect = effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_TARGET] == slot &&
            effect[FX_INCARNATION] == object[F_INCARNATION] &&
            (effect[FX_KIND] <= FX_KIND_ABILITY_LOSS ||
                effect[FX_KIND] == FX_KIND_ADDITIVE_UNTIL_NEXT_TURN)) {
            if (effect[FX_KIND] == FX_KIND_BASE_POWER_TOUGHNESS) {
                if (effect[FX_TIMESTAMP] <= 0 || effect[FX_TIMESTAMP] == base_timestamp) {
                    fail(header, ERR_UNSUPPORTED);
                    return false;
                }
                if (effect[FX_TIMESTAMP] > base_timestamp) {
                    base_timestamp = effect[FX_TIMESTAMP];
                    base_power = effect[FX_POWER];
                    base_toughness = effect[FX_TOUGHNESS];
                }
            } else {
                added_power += effect[FX_POWER];
                added_toughness += effect[FX_TOUGHNESS];
            }
        }
    }
    // Persistent attached base setters share the global creation/attachment
    // timestamp with temporary setters. Storage order is never layer order.
    for (int index = 0; index < view.count; ++index) {
        const int *rule = view.subscriptions + index * SUB_WORDS;
        if (attached_animation_applies(rule, objects, view.slots, slot)) {
            if (rule[SUB_TIMESTAMP] <= 0 || rule[SUB_TIMESTAMP] == base_timestamp) {
                fail(header, ERR_UNSUPPORTED);
                return false;
            }
            if (rule[SUB_TIMESTAMP] > base_timestamp) {
                base_timestamp = rule[SUB_TIMESTAMP];
                base_power = rule[SUB_STATIC_VALUE];
                base_toughness = rule[SUB_TO_ZONE];
            }
        }
    }
    // CR 613.4a: a copied CDA follows the current copiable definition in every
    // zone. A layer-7b setter overrides it, so unknown union facts are immaterial
    // in that case. Ability removal in layer 6 leaves the printed 0/1 star base.
    const int *definition = characteristic_pt_definition(object, view.definitions);
    if (definition && !base_timestamp) {
        base_power = definition[CARD_POWER];
        base_toughness = definition[CARD_TOUGHNESS];
        if (!ability_loss_timestamp(
                view.effects, view.objects, view.subscriptions, view.count, slot, view.slots)) {
            int count = characteristic_pt_count(view, object);
            if (count < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            base_power += count;
            if (definition[CARD_CHARACTERISTIC_PT] == 1) {
                base_toughness += count;
            }
        }
    }
    long long static_power = 0, static_toughness = 0;
    if (!static_characteristic_modifiers(header, view, slot, static_power, static_toughness,
            current_power_known(stats), current_toughness_known(stats))) {
        return false;
    }
    added_power += static_power;
    added_toughness += static_toughness;
    long long counters = (long long)object[F_COUNTERS] - object[F_MINUS_COUNTERS];
    power = base_power + counters + added_power;
    toughness = base_toughness + counters + added_toughness;
    if ((current_power_known(stats) && (power < -2147483647LL || power > 2147483647LL)) ||
        (current_toughness_known(stats) &&
            (toughness < -2147483647LL || toughness > 2147483647LL))) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    return true;
}

// A blocking restriction is a rule, not a layer-6 keyword grant. Evaluate
// recipients after all current P/T values have been calculated, and OR with
// independent temporary restrictions. STATIC_VALUE is the inclusive OR bound.
__device__ inline bool apply_static_blocking_restrictions(const int *effects, int *header,
    const int *objects, int *stats, int slots, const int *subscriptions) {
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (!rule[SUB_ENABLED] || !rule[SUB_ACTIVE] ||
            rule[SUB_STATIC_RULE] != STATIC_CONTROLLER_CREATURE_PT_MAX_CANT_BE_BLOCKED ||
            !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots)) {
            continue;
        }
        const int *source = objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (source[F_DEFINITION] != rule[SUB_DEFINITION] ||
            ability_loss_timestamp(effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT],
                rule[SUB_SOURCE], slots)) {
            continue;
        }
        if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT ||
            rule[SUB_STATIC_VALUE] < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        for (int slot = 1; slot < slots; ++slot) {
            const int *object = objects + slot * OBJECT_WORDS;
            if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CREATURE] == 0) {
                continue;
            }
            if (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != source[F_CONTROLLER]) {
                continue;
            }
            int *state = stats + slot * STAT_WORDS;
            if (object[F_CONTROLLER] < 0 || object[F_CREATURE] != 1 ||
                state[STAT_INCARNATION] != object[F_INCARNATION] || !current_pt_known(state)) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (state[STAT_POWER] <= rule[SUB_STATIC_VALUE] ||
                state[STAT_TOUGHNESS] <= rule[SUB_STATIC_VALUE]) {
                state[STAT_CANT_BE_BLOCKED] = 1;
            }
        }
    }
    return true;
}

// Current characteristics for admitted layer-6 grants and layer-7b/7c effects. Underlying
// values are observed characteristics excluding the represented counters/effects,
// not a claim that every continuous-effect layer has been implemented.
__device__ bool recalculate_stats(int *header, int *objects, int *stats, int *effects, int slots,
    const int *subscriptions, bool verify_observed, const PublicCardTypesView &definitions) {
    if (!apply_attached_type_layers(header, objects, stats, slots, subscriptions)) {
        return false;
    }
    // Cache only exact public graveyard lifetimes. Metadata never grants abilities.
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        int *state = stats + slot * STAT_WORDS;
        if (object[F_ZONE] == Z_GRAVEYARD) {
            int types = current_public_card_types(object, state, definitions);
            if (types >= 0) {
                if (state[STAT_INCARNATION] != object[F_INCARNATION]) {
                    // A types-only fact never blesses old battlefield traits.
                    for (int word = 0; word < STAT_WORDS; ++word) {
                        state[word] = 0;
                    }
                    state[STAT_CURRENT_COLORS] = -2;
                    state[STAT_LEGENDARY] = state[STAT_SUBTYPES] = state[STAT_AURA] = -1;
                    state[STAT_PLANESWALKER_TYPES_KNOWN] = 0;
                    state[STAT_CREATURE_TYPES_KNOWN] = 0;
                    state[STAT_MANA_VALUE] = state[STAT_LIFETIME_COMBAT_DAMAGE] = -1;
                    state[STAT_MOUNTAIN] = state[STAT_PLAINS] = state[STAT_ISLAND] = -1;
                    state[STAT_BASIC_LAND_TYPES] = -1;
                }
                state[STAT_TYPES] = types;
                state[STAT_INCARNATION] = object[F_INCARNATION];
            }
        }
    }
    for (int index = 0; index < EFFECTS; ++index) {
        int *effect = effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_COPY_UNTIL_END) {
            if (!live_source(objects, effect[FX_TARGET], effect[FX_INCARNATION], slots)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_EXILE_CAST_PERMISSION) {
            if (effect[FX_TARGET] <= 0 || effect[FX_TARGET] >= slots ||
                effect[FX_INCARNATION] <= 0 || effect[FX_POWER] < 0 ||
                effect[FX_POWER] >= PLAYER_COUNT || effect[FX_TOUGHNESS] || effect[FX_KEYWORDS] ||
                effect[FX_TIMESTAMP]) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if (!source_in_zone(
                    objects, effect[FX_TARGET], effect[FX_INCARNATION], slots, Z_EXILE)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_LINKED_LAND_MANA) {
            if (effect[FX_TARGET] <= 0 || effect[FX_TARGET] >= slots ||
                effect[FX_INCARNATION] <= 0 || effect[FX_POWER] <= 0 || effect[FX_POWER] >= slots ||
                effect[FX_TOUGHNESS] <= 0 || effect[FX_KEYWORDS] <= 0 ||
                effect[FX_TIMESTAMP] <= 0) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if (!live_source(objects, effect[FX_TARGET], effect[FX_INCARNATION], slots)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        // CR607.2a associations survive cleanup and ability loss, but never
        // either physical object's departure. Multiple rows can share a source.
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_LINKED_EXILE_CARD) {
            if (effect[FX_TARGET] <= 0 || effect[FX_TARGET] >= slots ||
                effect[FX_INCARNATION] <= 0 || effect[FX_POWER] <= 0 || effect[FX_POWER] >= slots ||
                effect[FX_TOUGHNESS] <= 0 || effect[FX_KEYWORDS] <= 0 || effect[FX_TIMESTAMP]) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if (!source_in_zone(
                    objects, effect[FX_TARGET], effect[FX_INCARNATION], slots, Z_EXILE) ||
                !live_source(objects, effect[FX_POWER], effect[FX_TOUGHNESS], slots)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_OUTSIDE_REVEALED_PAIR) {
            if (effect[FX_TARGET] <= 0 || effect[FX_TARGET] >= slots || effect[FX_TOUGHNESS] <= 0 ||
                effect[FX_TOUGHNESS] >= slots || effect[FX_TARGET] == effect[FX_TOUGHNESS] ||
                effect[FX_INCARNATION] <= 0 || effect[FX_KEYWORDS] <= 0 || effect[FX_POWER] <= 0 ||
                effect[FX_TIMESTAMP]) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            continue;
        }
        // Player reservations do not have a battlefield source or recipient.
        // Protected spells keep their grant for this exact stack lifetime, even
        // if a later turn is imported. Neither tag participates in P/T or layers.
        // Resolution receipts are inert metadata. Keep departed lifetimes until
        // their owner consumes them; the placement service skips stale objects.
        if (effect[FX_ACTIVE] && (effect[FX_KIND] == FX_KIND_CREATED_TOKEN_COHORT ||
                                     effect[FX_KIND] == FX_KIND_MOVED_CARD ||
                                     effect[FX_KIND] == FX_KIND_PENDING_ATTACK_RECIPIENT)) {
            if (effect[FX_TARGET] <= 0 || effect[FX_TARGET] >= slots ||
                effect[FX_INCARNATION] <= 0 || effect[FX_POWER] <= 0 || effect[FX_TOUGHNESS] ||
                effect[FX_KEYWORDS] || effect[FX_TIMESTAMP]) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            continue;
        }
        if (effect[FX_ACTIVE] && (effect[FX_KIND] == FX_KIND_NEXT_SPELL_UNCOUNTERABLE ||
                                     effect[FX_KIND] == FX_KIND_MOUNTAIN_TAP_RED_MANA ||
                                     effect[FX_KIND] == FX_KIND_PLAYER_LEGEND_EXEMPT)) {
            if (effect[FX_TARGET] > -2 || effect[FX_TARGET] < -(PLAYER_COUNT + 1) ||
                effect[FX_TURN] < 0) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if (effect[FX_KIND] == FX_KIND_MOUNTAIN_TAP_RED_MANA &&
                (effect[FX_POWER] <= 0 || effect[FX_POWER] >= slots ||
                    effect[FX_INCARNATION] <= 0 || effect[FX_TOUGHNESS] ||
                    effect[FX_KEYWORDS] <= 0)) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if (effect[FX_TURN] < header[H_TURN]) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        // Death replacements change no characteristics. Discard stale bindings
        // promptly and let normal cleanup end live grants this turn.
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_DIES_EXILE_THIS_TURN) {
            if (effect[FX_TARGET] <= 0 || effect[FX_TARGET] >= slots ||
                effect[FX_INCARNATION] <= 0 || effect[FX_TURN] < 0 || effect[FX_POWER] ||
                effect[FX_TOUGHNESS] || effect[FX_KEYWORDS]) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if (effect[FX_TURN] < header[H_TURN] ||
                !live_source(objects, effect[FX_TARGET], effect[FX_INCARNATION], slots)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_GRAVEYARD_MANA_COST_FLASHBACK) {
            if (effect[FX_TURN] < header[H_TURN] ||
                !source_in_zone(
                    objects, effect[FX_TARGET], effect[FX_INCARNATION], slots, Z_GRAVEYARD)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_PROTECTED_STACK_SPELL) {
            if (!source_in_zone(
                    objects, effect[FX_TARGET], effect[FX_INCARNATION], slots, Z_STACK)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        // FX.turn packs creation turn and resolving controller. No source binding.
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_ADDITIVE_UNTIL_NEXT_TURN) {
            if (effect[FX_TURN] < 0 || effect[FX_KEYWORDS] || effect[FX_TIMESTAMP] <= 0) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if ((header[H_TURN] > effect[FX_TURN] / PLAYER_COUNT &&
                    header[H_ACTIVE] == effect[FX_TURN] % PLAYER_COUNT) ||
                !live_source(objects, effect[FX_TARGET], effect[FX_INCARNATION], slots)) {
                effect[FX_ACTIVE] = 0;
            }
            continue;
        }
        if (effect[FX_ACTIVE] && effect[FX_KIND] != FX_KIND_ADDITIVE &&
            effect[FX_KIND] != FX_KIND_BASE_POWER_TOUGHNESS &&
            effect[FX_KIND] != FX_KIND_CANT_BE_BLOCKED && effect[FX_KIND] != FX_KIND_ABILITY_LOSS) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        if (effect[FX_ACTIVE] &&
            !live_source(objects, effect[FX_TARGET], effect[FX_INCARNATION], slots)) {
            effect[FX_ACTIVE] = 0;
        }
    }
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        int *state = stats + slot * STAT_WORDS;
        state[STAT_STATE_BASED_DEATH] = 0;
        bool observed_power =
            state[STAT_INCARNATION] == object[F_INCARNATION] && current_power_known(state);
        bool observed_toughness =
            state[STAT_INCARNATION] == object[F_INCARNATION] && current_toughness_known(state);
        const int *cda = characteristic_pt_definition(object, definitions);
        if (cda) {
            if (state[STAT_INCARNATION] != object[F_INCARNATION]) {
                int types = current_public_card_types(object, state, definitions);
                // A fresh zone lifetime cannot retain the departing object's
                // cached continuous effects, current types or keywords.
                for (int word = 0; word < STAT_WORDS; ++word) {
                    state[word] = 0;
                }
                state[STAT_INCARNATION] = object[F_INCARNATION];
                state[STAT_CURRENT_COLORS] = -2;
                // Knowing the CDA never manufactures a copied object's missing
                // current type observation for its own graveyard union input.
                state[STAT_TYPES] = types;
                state[STAT_SUBTYPES] = cda[CARD_SUBTYPES];
                state[STAT_AURA] = int((cda[CARD_SUBTYPES] & SUBTYPE_AURA) != 0);
                state[STAT_PLANESWALKER_TYPES_KNOWN] = 1;
                for (int word = 0; word < PLANESWALKER_TYPE_ID_WORDS; ++word) {
                    state[STAT_PLANESWALKER_TYPES_0 + word] = cda[CARD_PLANESWALKER_TYPES_0 + word];
                }
                state[STAT_CREATURE_TYPES_KNOWN] = 1;
                for (int word = 0; word < CREATURE_TYPE_ID_WORDS; ++word) {
                    state[STAT_CREATURE_TYPES_0 + word] = cda[CARD_CREATURE_TYPES_0 + word];
                }
                state[STAT_MANA_VALUE] = cda[CARD_MANA_VALUE];
                state[STAT_UNDERLYING_KEYWORDS] = cda[CARD_KEYWORDS];
                state[STAT_KEYWORDS_KNOWN] = 1;
                state[STAT_LEGENDARY] = cda[CARD_LEGENDARY];
                state[STAT_MOUNTAIN] = cda[CARD_MOUNTAIN];
                state[STAT_PLAINS] = cda[CARD_PLAINS];
                state[STAT_ISLAND] = cda[CARD_ISLAND];
                state[STAT_BASIC_LAND_TYPES] = cda[CARD_BASIC_LAND_TYPES];
                state[STAT_LIFETIME_COMBAT_DAMAGE] = -1;
            }
            bool required = object[F_ZONE] == Z_BATTLEFIELD ||
                            (verify_observed && (observed_power || observed_toughness));
            bool available =
                required ||
                cda_inputs_available({effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT],
                                         slots, stats, header[H_ACTIVE], definitions},
                    effects, slot);
            // A cached result is not a fresh external observation. Invalidate it
            // if its inputs become unavailable; actual consumers remain strict.
            state[STAT_KNOWN] = available ? PT_KNOWLEDGE_BOTH : 0;
        }
        state[STAT_ABILITY_LOSS_TIMESTAMP] = ability_loss_timestamp(
            effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT], slot, slots);
        state[STAT_CANT_BE_BLOCKED] = 0;
        for (int index = 0; index < EFFECTS; ++index) {
            const int *effect = effects + index * EFFECT_WORDS;
            if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_CANT_BE_BLOCKED &&
                effect[FX_TARGET] == slot && effect[FX_INCARNATION] == object[F_INCARNATION]) {
                state[STAT_CANT_BE_BLOCKED] = 1;
            }
        }
        if (state[STAT_INCARNATION] != object[F_INCARNATION] || object[F_ZONE] == Z_VOID) {
            state[STAT_CURRENT_COLORS] = -2;
        }
        bool battlefield = live_source(objects, slot, state[STAT_INCARNATION], slots);
        bool stack_card = source_in_zone(objects, slot, state[STAT_INCARNATION], slots, Z_STACK);
        bool command_object =
            source_in_zone(objects, slot, state[STAT_INCARNATION], slots, Z_COMMAND);
        if (!battlefield && !stack_card && !command_object && !cda) {
            state[STAT_KNOWN] = 0;
            state[STAT_KEYWORDS_KNOWN] = 0;
            // Explicit public graveyard types remain valid for this exact
            // lifetime. Battlefield PT/keywords and other-zone facts do not.
            if (!source_in_zone(objects, slot, state[STAT_INCARNATION], slots, Z_GRAVEYARD)) {
                state[STAT_TYPES] = -1;
                state[STAT_SUBTYPES] = -1;
                state[STAT_PLANESWALKER_TYPES_KNOWN] = 0;
                state[STAT_CREATURE_TYPES_KNOWN] = 0;
                for (int word = 0; word < CREATURE_TYPE_ID_WORDS; ++word) {
                    state[STAT_CREATURE_TYPES_0 + word] = 0;
                }
            }
            if (!source_in_zone(objects, slot, state[STAT_INCARNATION], slots, Z_GRAVEYARD)) {
                state[STAT_MANA_VALUE] = -1;
            }
            state[STAT_DEATHTOUCH_DAMAGE] = 0;
            continue;
        }
        if (stack_card && !cda) {
            // Spell keywords/types remain current source information. Creature
            // combat/SBA characteristics still belong to battlefield objects.
            state[STAT_KNOWN] = 0;
            state[STAT_DEATHTOUCH_DAMAGE] = 0;
        }
        if (current_keywords_known(state)) {
            state[STAT_KEYWORDS] = current_keyword_mask(state, effects, slot, object[F_INCARNATION],
                {effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT], slots, stats,
                    header[H_ACTIVE]},
                header + H_NONCOMBAT_DAMAGE_RECEIVED0);
            if (state[STAT_KEYWORDS] < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
        }
        if (!current_keywords_known(state)) {
            state[STAT_KEYWORDS] = -1;
        }
        if (!current_power_known(state) && !current_toughness_known(state)) {
            continue;
        }
        long long power = 0, toughness = 0;
        if (!current_power_toughness(header, objects, state, effects, slot,
                {effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT], slots, stats,
                    header[H_ACTIVE], definitions},
                power, toughness)) {
            return false;
        }
        // A rooted observation is an assertion, never an extra layer modifier.
        // Validate before the first action; later recalculation has no old-world
        // comparison because effects and counters are allowed to change.
        if (verify_observed && ((observed_power && state[STAT_POWER] != power) ||
                                   (observed_toughness && state[STAT_TOUGHNESS] != toughness))) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (current_power_known(state)) {
            state[STAT_POWER] = int(power);
        }
        if (current_toughness_known(state)) {
            state[STAT_TOUGHNESS] = int(toughness);
        }
    }
    return apply_static_blocking_restrictions(
        effects, header, objects, stats, slots, subscriptions);
}
