// Stable three-valued readiness query shared by attack and tap-cost consumers.
__device__ int creature_ready(const int *combat, const int *stats, int incarnation, int keywords);
