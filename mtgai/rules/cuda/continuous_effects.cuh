// Shared bounded storage for the admitted until-end-of-turn effects. Sources
// are independent after resolution; each recipient is bound to one lifetime.
__device__ bool write_until_end_effect(int *header, int *effects, int target, int incarnation,
    int kind, int power, int toughness, int keywords) {
    int index = 0;
    while (index < EFFECTS && effects[index * EFFECT_WORDS + FX_ACTIVE]) {
        ++index;
    }
    if (index == EFFECTS || header[H_EFFECT_TIMESTAMP] < 0 ||
        header[H_EFFECT_TIMESTAMP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int *effect = effects + index * EFFECT_WORDS;
    for (int field = 0; field < EFFECT_WORDS; ++field) {
        effect[field] = 0;
    }
    effect[FX_ACTIVE] = 1;
    effect[FX_TARGET] = target;
    effect[FX_INCARNATION] = incarnation;
    effect[FX_POWER] = power;
    effect[FX_TOUGHNESS] = toughness;
    effect[FX_TURN] = header[H_TURN];
    effect[FX_KEYWORDS] = keywords;
    effect[FX_KIND] = kind;
    effect[FX_TIMESTAMP] = ++header[H_EFFECT_TIMESTAMP];
    return true;
}
