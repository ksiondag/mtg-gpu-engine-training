// Private command-consumer export; split consumers are main and command_dispatch only.
__device__ void apply_command(int *header, int *objects, int *subscriptions, int *events,
    int *pending, int *stack, int *mana, int *look_history, int *target_options, int *stats,
    int *effects, int *combat, const int *declarations, const int *selections,
    int selection_capacity, const int *commands, const int *moves, int move_count, int slots,
    int *logs, bool tracing, const ActionState &actions, const int *announcements,
    const int *payments, int payment_capacity, const int *action_observations);
