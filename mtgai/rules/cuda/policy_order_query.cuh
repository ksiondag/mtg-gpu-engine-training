// Same preflight as native ORDER; every row is independent and read-only.
extern "C" __global__ void rules_policy_order_query(
    const int *headers, const int *pending, bool *eligible, int games) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * QUEUE) {
        return;
    }
    int game = row / QUEUE, index = row % QUEUE;
    const int *header = headers + game * HEADER_WORDS;
    eligible[row] = valid_order_choice(
        header, pending + game * QUEUE * FRAME_WORDS, index, header[H_ORDER_PLAYER]);
}
