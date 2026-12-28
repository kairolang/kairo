// The constants of named_constant_header_run.k.
#ifndef NAMED_CONSTANTS
#define NAMED_CONSTANTS
const int         plain    = 6;
static const int  hidden   = 6;
constexpr int     computed = 6;
const float       half     = 0.5f;
struct Counted {
    static const int      count  = 6;
    static constexpr int  joined = 6;
};
namespace counts {
const int inner = 6;
}
#endif
