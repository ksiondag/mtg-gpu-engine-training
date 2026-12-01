// Transient caller-owned plans. Prepare every member against the unchanged
// pre-entry world before committing any member. Plans and their reservation chain
// must remain alive until commit; they are not persistent state or a bulk opcode.
struct EntryAttachment {
    int slot;
    int incarnation;
};

struct PreparedPermanentEntry {
    const PreparedPermanentEntry *previous;
    const int *definition;
    const int *prepared_face;
    int slot;
    int controller;
    int incarnation;
    int source_zone;
    int tapped;
    int counters;
    int copy_slot;
    int copy_incarnation;
    int color;
    int physical_definition;
    int donor;
    int donor_incarnation;
    int donor_layer;
    int inherited_boundary;
    int inherited_count;
    int vanishing_ability;
    int time_counters;
    int omitted;
    EntryAttachment attachment;
};

struct EntryReservations {
    const PreparedPermanentEntry *head;
    int subscriptions;
    int timestamps;
    int events;
    int traces;
};

// Group arrays are caller-owned and must remain alive through commit. This
// bounded service never stores their pointers in persistent game state. Input
// order is supplied by the caller; it is not a universal simultaneous timestamp
// ordering rule. Aura entries require explicit pre-entry attachment choices;
// color-choice profiles remain with their existing dedicated entry service.
__device__ bool prepare_ordinary_entry_group(const ActionState &state, const int *slots,
    const int *controllers, int count, PreparedPermanentEntry *entries, int capacity,
    EntryReservations &reservations, const EntryAttachment *attachments = nullptr);
__device__ bool commit_ordinary_entry_group(const ActionState &state, int *effects,
    const PreparedPermanentEntry *entries, int count, const EntryReservations &reservations,
    int instance, int continuation);
__device__ void bind_source_abilities(const ActionState &state, int slot);

__device__ bool prepare_ordinary_entry(const ActionState &state, int slot, int controller,
    EntryReservations &reservations, PreparedPermanentEntry &entry,
    const EntryAttachment *attachment = nullptr, int additional_counters = 0, int forced_tapped = 0,
    const int *created_definition = nullptr, int chosen_color = -3);
__device__ int aura_entry_host(const ActionState &state, int aura, int host);
__device__ bool validate_entry_reservations(
    const ActionState &state, const EntryReservations &reservations);
__device__ bool vacant_object_slot(const ActionState &state, int slot);
__device__ void commit_ordinary_entry(const ActionState &state, const PreparedPermanentEntry &entry,
    int group, int instance, int finality_counters = 0);
__device__ void initialize_prepared_permanent(const ActionState &state, int slot,
    const int *definition, int counter_amount, int copy_slot, const int *prepared_face,
    int chosen_color);
__device__ bool prepare_entry_counters(const ActionState &state, const int *definition,
    int controller, int &amount, int additional = 0);

// Shared entry boundary. Borrowed ActionState; no extra per-game storage.
__device__ int entry_timestamp_count(const ActionState &state, int slot, const int *definition);
__device__ void finish_resolution_choice(int *header);
__device__ bool determine_entry_tapped(
    const ActionState &state, const int *definition, int controller, int &tapped);
__device__ bool prepare_entry_color(
    const ActionState &state, int slot, const int *definition, int player);
__device__ void commit_entry_color(const ActionState &state, int slot, const int *definition);
__device__ bool apply_entry_color_answer(const ActionState &state, const int *command);
__device__ const int *prepare_permanent_entry(
    const ActionState &state, int slot, int controller, int &tapped_on_entry);
__device__ void enter_permanent_in_group(const ActionState &state, int slot, int controller,
    const int *definition, int group, int instance, int tapped_on_entry,
    int entry_counter_amount = -1, int finality_counters = 0, int copy_slot = -1,
    const int *prepared_face = nullptr, int chosen_color = -3);

// Capture current lifetime types once at this actual entry, after initialization.
__device__ void record_entry_types(const ActionState &state, int slot, int *event);

// Entry's existing shared services stay owned by their maintained implementations.
__device__ bool entry_permanent_kind(int kind);
__device__ bool ordinary_permanent_kind(int kind);
__device__ const int *card_definition(const ActionState &state, int definition);
__device__ int required_subscriptions(const ActionState &state, int slot, int definition);
__device__ bool validate_entry_counters(
    const ActionState &state, const int *definition, int controller);
__device__ bool validate_preparation_entry(
    const ActionState &state, int source, const int *definition);
__device__ void initialize_permanent(
    const ActionState &state, int slot, const int *definition, int entry_counter_amount = -1);
__device__ void begin_turn_events(int *header, int continuation);
__device__ bool begin_resolution_choice(
    const ActionState &state, int kind, int player, int frame, int subject, int incarnation);
__device__ bool resolution_choice_identity(const ActionState &state, int player, int request);
__device__ void finish_resolution_choice(int *header);

__device__ int choose_resolution_object(
    const ActionState &state, int filter, int definition, int player, int frame);

__device__ bool finish_permanent_entry_group(const ActionState &state, int *effects);

__device__ bool prepare_entry_copy(const ActionState &state, int slot, int controller,
    const int *&definition, PreparedPermanentEntry &entry);
__device__ bool apply_entry_copy_answer(const ActionState &state, const int *command);
__device__ void commit_entry_copy(const ActionState &state, const PreparedPermanentEntry &entry);
__device__ bool current_has_vanishing(const ActionState &state, int slot);
__device__ int inherited_vanishing_counters(
    const ActionState &state, int source, int incarnation, int layer);

__device__ bool prepare_effective_entry_attachment(
    const ActionState &state, PreparedPermanentEntry &entry, const EntryAttachment *attachment);

__device__ const int *effective_entry_definition(const ActionState &state, int slot);

__device__ void clear_entry_transaction_scratch(const ActionState &state, int selected_slot);

__device__ bool validate_final_entry_copy(
    const ActionState &state, const PreparedPermanentEntry &entry);
