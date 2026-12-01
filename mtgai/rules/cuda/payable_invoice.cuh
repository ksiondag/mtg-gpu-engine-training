// Exact payable view shared by native admission/completion and policy transport.
// Locked totals and real spent colors remain unchanged. The input/output may alias.
__device__ bool payable_invoice_view(bool any_type, const int *locked, int *invoice) {
    long long total = (long long)locked[0] + locked[8];
    for (int color = 0; color < 6; ++color) {
        total += locked[1 + color];
    }
    if (any_type && total > 2147483647) {
        return false;
    }
    if (any_type) {
        invoice[0] = int(total);
        for (int word = 1; word < 9; ++word) {
            invoice[word] = 0;
        }
    } else {
        for (int word = 0; word < 9; ++word) {
            invoice[word] = locked[word];
        }
    }
    return true;
}
