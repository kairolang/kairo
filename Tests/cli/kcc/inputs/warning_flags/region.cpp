#pragma clang diagnostic push
#if defined(HIDE)
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#elif defined(FAIL)
#pragma clang diagnostic error "-Wdeprecated-declarations"
#endif
#include "calls_old.k"
#pragma clang diagnostic pop
#if defined(HIDE_LAST)
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#endif
#include "also_old.k"

int main() { return calls_old::again(0) + also_old::twice(0); }
