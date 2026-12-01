// Rule-neutral exact resource search. This maintained device body is also
// compiled unchanged as ordinary C++ by CPU algorithm tests; it has no world.
enum BfStatus { BF_NO_MATCH = 0, BF_CANDIDATE = 1, BF_INCOMPLETE = -1 };
enum BfReason {
    BF_OK = 0,
    BF_BAD_INPUT = 1,
    BF_UNKNOWN = 2,
    BF_BUDGET = 3,
    BF_ADMISSION = 4,
    BF_RESOURCE_VIEW = 5,
    BF_RMS_CAPACITY = 6,
    BF_NATIVE_REFUSAL = 7,
    BF_PAYABLE_VIEW = 8
};
enum BfKind {
    BF_POOL = 0,
    BF_LOT = 1,
    BF_UNIT_SOURCE = 2,
    BF_BASE = 3,
    BF_RED = 4,
    BF_CONVOKE = 5
};
const int BF_UNITS = 31;
const int BF_SOURCES = POLICY_PHYSICAL_SLOTS;
const int BF_BINS = 2 * BF_SOURCES + 10;
const int BF_UNIT_WORDS = 4; // color, source route, physical lot, bonus component
static_assert(POLICY_COST_UNITS == BF_UNITS, "Review the bounded funding unit ABI");

static_assert(MANA_TYPE_COUNT == 6 && RESTRICTED_MANA_LOTS == 4 && RESTRICTED_LOT_WORDS == 4 &&
                  RESTRICTED_SPEND_WORDS == 3 && PAYMENT_SOURCE_WORDS == 4 &&
                  BUNDLE_CONTEXT_WORDS == 33,
    "Review the native bundled-resource transport ABI");
struct BfGroup {
    int begin;
    int end;
    int slot;
    int incarnation;
    int kind; // 0 empty,1 unit alternatives,2 fixed route,3 coupled alternatives
    int first;
    int convoke;
};
struct BfBin {
    int mask;
    int capacity;
    int kind;
    int index;
};
__device__ int bf_min(int value, int bound) {
    return value < bound ? value : bound;
}
__device__ int bf_color(int mask) {
    for (int color = 0; color < 7; ++color) {
        if (mask & (1 << color)) {
            return color;
        }
    }
    return -1;
}
__device__ bool bf_accepted(const int *outcomes, int row) {
    return outcomes[row * 3] == 1 && outcomes[row * 3 + 1] == 0;
}
__device__ int bf_base(const int *facts, const int *context, int row) {
    const int *route = facts + row * 5;
    // Native restriction IDs select named native permission facts, not flags.
    return context[3 + route[2]] ? route[1] : 0;
}
__device__ bool bf_useful(const int *facts, const int *outcomes, const int *context, int row,
    const int *compatibility = nullptr, int excluded = -1, const signed char *allowed = nullptr) {
    return row != excluded && (!allowed || allowed[row] == 1) &&
           (!compatibility || bf_accepted(compatibility, row)) && bf_accepted(outcomes, row) &&
           (bf_base(facts, context, row) || facts[row * 5 + 3]);
}
__device__ int bf_next_route(const BfGroup &group, const int *facts, const int *outcomes,
    const int *context, int previous, const int *compatibility, int excluded,
    const signed char *allowed) {
    if (previous == -3) {
        return -2;
    }
    if (previous == -2) {
        return -1; // The skip branch has already been exhausted.
    }
    int start = previous < 0 ? group.begin : previous + 1;
    for (int row = start; row < group.end; ++row) {
        if (bf_useful(facts, outcomes, context, row, compatibility, excluded, allowed)) {
            return row;
        }
    }
    return group.convoke ? -3 : -2; // Convoke, then skip after native mana alternatives.
}
__device__ void bf_bin(BfBin *bins, int &count, int mask, int capacity, int kind, int index) {
    if (capacity && mask) {
        bins[count++] = {mask, bf_min(capacity, BF_UNITS), kind, index};
    }
}
__device__ void bf_route_bins(
    BfBin *bins, int &count, const int *facts, const int *context, int row) {
    const int *route = facts + row * 5;
    bf_bin(bins, count, 1 << route[0], bf_base(facts, context, row), BF_BASE, row);
    bf_bin(bins, count, 1 << 3, route[3], BF_RED, row);
}
// Standard augmenting matching with capacitated bins. Unit indices never change.
__device__ bool bf_match(
    const int *masks, int count, const BfBin *bins, int bin_count, int *assignment) {
    for (int unit = 0; unit < count; ++unit) {
        assignment[unit] = -1;
    }
    for (int unit = 0; unit < count; ++unit) {
        int parent[BF_UNITS], queue[BF_UNITS];
        bool seen[BF_BINS] = {};
        for (int old = 0; old < count; ++old) {
            parent[old] = -2;
        }
        int head = 0, tail = 1, found = -1, endpoint = -1;
        queue[0] = unit;
        parent[unit] = -1;
        while (head < tail && found < 0) {
            int need = queue[head++];
            for (int bin = 0; bin < bin_count; ++bin) {
                if (seen[bin] || !(bins[bin].mask & masks[need])) {
                    continue;
                }
                seen[bin] = true;
                int used = 0;
                for (int old = 0; old < unit; ++old) {
                    used += assignment[old] == bin;
                }
                if (used < bins[bin].capacity) {
                    found = need;
                    endpoint = bin;
                    break;
                }
                for (int old = 0; old < unit; ++old) {
                    if (assignment[old] == bin && parent[old] == -2) {
                        parent[old] = need;
                        queue[tail++] = old;
                    }
                }
            }
        }
        if (found < 0) {
            return false;
        }
        while (found >= 0) {
            int previous = assignment[found];
            assignment[found] = endpoint;
            endpoint = previous;
            found = parent[found];
        }
    }
    return true;
}
// result=status,nodes,reason. A candidate is NOT a native-accepted FOUND.
__device__ void bf_solve(const int *masks, int count, const int *requests, const int *outcomes,
    const int *facts, int route_count, const int *context, int slots, int max_nodes, int *result,
    int *units, const int *compatibility = nullptr, int excluded = -1,
    const signed char *allowed = nullptr, int excluded_source = 0, const int *convoke = nullptr) {
    result[0] = BF_INCOMPLETE;
    result[1] = 0;
    result[2] = BF_BAD_INPUT;
    for (int word = 0; word < BF_UNITS * BF_UNIT_WORDS; ++word) {
        units[word] = -1;
    }
    if (count < 0 || count > BF_UNITS || slots < 1 || slots > BF_SOURCES || route_count < 0 ||
        context[0] < 0 || context[0] > 1) {
        return;
    }
    for (int unit = 0; unit < count; ++unit) {
        if (masks[unit] <= 0 || (masks[unit] & ~(convoke ? 127 : 63))) {
            return;
        }
    }
    for (int word = 3; word < 7; ++word) {
        if (context[word] < 0 || context[word] > 1) {
            return;
        }
    }
    for (int color = 0; color < 6; ++color) {
        if (context[7 + color] < 0) {
            return;
        }
    }
    for (int lot = 0; lot < 4; ++lot) {
        const int *item = context + 13 + lot * 5;
        if (item[3] < 0 || item[4] < 0 || item[4] > item[3] ||
            (item[3] && (item[0] < 0 || item[0] > 1 || item[1] < 0 || item[1] >= 6 ||
                            item[2] <= 0 || item[2] > 3))) {
            return;
        }
    }
    BfGroup groups[BF_SOURCES];
    int group_count = 0;
    bool uncertain = false;
    for (int row = 0; row < route_count; ++row) {
        const int *request = requests + row * ANNOUNCEMENT_WORDS;
        int slot = request[ANN_SLOT], incarnation = request[ANN_INCARNATION];
        if (request[ANN_KIND] != ANN_KIND_ACTIVATE || slot <= 0 || slot >= slots ||
            incarnation <= 0 || request[ANN_ABILITY] <= 0) {
            return;
        }
        if (!group_count || slot != groups[group_count - 1].slot) {
            if (group_count && slot <= groups[group_count - 1].slot) {
                return;
            }
            groups[group_count++] = {row, row + 1, slot, incarnation, 0, -1, 0};
        } else {
            if (incarnation != groups[group_count - 1].incarnation) {
                return;
            }
            groups[group_count - 1].end = row + 1;
        }
        if (outcomes[row * 3] < 0 || outcomes[row * 3] > 1 ||
            (outcomes[row * 3] == 1 && outcomes[row * 3 + 1])) {
            return;
        }
        if (!bf_accepted(outcomes, row)) {
            int error = outcomes[row * 3 + 1];
            uncertain |= error != ERR_COMMAND && error != ERR_STALE;
            continue;
        }
        if (allowed) {
            if (allowed[row] < -1 || allowed[row] > 1) {
                return;
            }
            uncertain |= allowed[row] < 0;
        }
        if (compatibility && !bf_accepted(compatibility, row)) {
            int error = compatibility[row * 3 + 1];
            uncertain |= error != ERR_COMMAND && error != ERR_STALE;
        }
        const int *route = facts + row * 5;
        if (route[0] < 0 || route[0] >= 6 || route[1] < 0 || route[2] < 0 || route[2] > 3 ||
            route[3] < 0 || route[4] < 0 || route[4] > 1) {
            return;
        }
    }
    if (convoke) {
        for (int slot = 1; slot < slots; ++slot) {
            if (convoke[slot] < 0) {
                uncertain = true;
                continue;
            }
            if (convoke[slot] & ~95) { // WUBRG plus generic; no colorless substitution.
                return;
            }
            if (!convoke[slot] || slot == excluded_source) {
                continue;
            }
            int position = 0;
            while (position < group_count && groups[position].slot < slot) {
                ++position;
            }
            if (position == group_count || groups[position].slot != slot) {
                for (int old = group_count; old > position; --old) {
                    groups[old] = groups[old - 1];
                }
                groups[position] = {0, 0, slot, 0, 0, -1, 0};
                ++group_count;
            }
            groups[position].convoke = convoke[slot];
        }
    }
    int branches[BF_SOURCES], branch_count = 0;
    for (int group = 0; group < group_count; ++group) {
        BfGroup &item = groups[group];
        if (item.slot == excluded_source) {
            item.kind = 0;
            continue;
        }
        int useful = 0;
        bool unit = true;
        for (int row = item.begin; row < item.end; ++row) {
            if (!bf_useful(facts, outcomes, context, row, compatibility, excluded, allowed)) {
                continue;
            }
            if (!useful++) {
                item.first = row;
            }
            unit &= bf_base(facts, context, row) == 1 && !facts[row * 5 + 3];
        }
        item.kind = !useful                        ? (item.convoke ? 1 : 0)
                    : unit && item.convoke         ? 1
                    : useful == 1 && !item.convoke ? 2
                    : unit                         ? 1
                                                   : 3;
        if (item.kind == 3) {
            branches[branch_count++] = group;
        }
    }
    int choices[BF_SOURCES], assignment[BF_UNITS];
    BfBin bins[BF_BINS];
    int depth = 0;
    while (true) {
        if (result[1] >= max_nodes) {
            result[2] = BF_BUDGET;
            return;
        }
        ++result[1];
        int bin_count = 0;
        for (int color = 0; color < 6; ++color) {
            bf_bin(bins, bin_count, 1 << color, context[7 + color], BF_POOL, color);
        }
        for (int lot = 0; lot < 4; ++lot) {
            const int *item = context + 13 + lot * 5;
            if (item[4]) {
                bf_bin(bins, bin_count, 1 << item[1], item[4], BF_LOT, lot);
            }
        }
        for (int group = 0; group < group_count; ++group) {
            const BfGroup &item = groups[group];
            if (item.kind == 2) {
                bf_route_bins(bins, bin_count, facts, context, item.first);
            } else if (item.kind == 1) {
                int mask = item.convoke;
                for (int row = item.begin; row < item.end; ++row) {
                    if (bf_useful(
                            facts, outcomes, context, row, compatibility, excluded, allowed)) {
                        mask |= 1 << facts[row * 5];
                    }
                }
                bf_bin(bins, bin_count, mask, 1, BF_UNIT_SOURCE, group);
            }
        }
        for (int branch = 0; branch < depth; ++branch) {
            if (choices[branch] >= 0) {
                bf_route_bins(bins, bin_count, facts, context, choices[branch]);
            } else if (choices[branch] == -3) {
                const BfGroup &item = groups[branches[branch]];
                bf_bin(bins, bin_count, item.convoke, 1, BF_CONVOKE, item.slot);
            }
        }
        if (bf_match(masks, count, bins, bin_count, assignment)) {
            for (int unit = 0; unit < count; ++unit) {
                const BfBin &bin = bins[assignment[unit]];
                int *output = units + unit * BF_UNIT_WORDS;
                output[0] = bf_color(bin.mask & masks[unit]);
                output[1] = output[2] = -1;
                output[3] = 0;
                if (bin.kind == BF_CONVOKE) {
                    output[1] = -2;
                    output[2] = bin.index;
                    output[0] = (masks[unit] & 64) ? 6 : output[0];
                } else if (bin.kind == BF_LOT) {
                    output[2] = bin.index;
                } else if (bin.kind == BF_BASE || bin.kind == BF_RED) {
                    output[1] = bin.index;
                    output[3] = bin.kind == BF_RED;
                } else if (bin.kind == BF_UNIT_SOURCE) {
                    const BfGroup &item = groups[bin.index];
                    for (int row = item.begin; row < item.end; ++row) {
                        if (bf_useful(
                                facts, outcomes, context, row, compatibility, excluded, allowed) &&
                            facts[row * 5] == output[0]) {
                            output[1] = row;
                            break;
                        }
                    }
                    if (output[1] < 0) {
                        output[1] = -2;
                        output[2] = item.slot;
                        output[0] = (masks[unit] & 64) ? 6 : output[0];
                    }
                }
            }
            result[0] = BF_CANDIDATE;
            result[2] = BF_OK;
            return;
        }
        if (depth < branch_count) {
            choices[depth] = bf_next_route(groups[branches[depth]], facts, outcomes, context, -1,
                compatibility, excluded, allowed);
            ++depth;
            continue;
        }
        bool advanced = false;
        while (depth > 0) {
            --depth;
            int next = bf_next_route(groups[branches[depth]], facts, outcomes, context,
                choices[depth], compatibility, excluded, allowed);
            if (next != -1) {
                choices[depth++] = next;
                advanced = true;
                break;
            }
        }
        if (!advanced) {
            result[0] = uncertain ? BF_INCOMPLETE : BF_NO_MATCH;
            result[2] = uncertain ? BF_UNKNOWN : BF_OK;
            return;
        }
    }
}
