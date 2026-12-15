#include "array_record_ffi_const.h"
static const int grid[3][2] = {{1, 2}, {3, 4}, {5, 6}};
static const int cube[2][2][2] = {{{1, 2}, {3, 4}}, {{5, 6}, {7, 8}}};
const int (*ca_rows(void))[2] { return grid; }
const int (*ca_planes(void))[2][2] { return cube; }
int ca_sum(const int (*p)[2]) { return p[0][0] + p[0][1]; }
struct CaHeld ca_held(void) {
    struct CaHeld h;
    h.row = grid + 2;
    return h;
}
