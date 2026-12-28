#include <stdint.h>

struct plain { int32_t a; };
struct large { int64_t a, b, c, d; };

struct plain plain_twice(struct plain v) { v.a *= 2; return v; }
int32_t defaulted_value(struct plain v) { return v.a; }
struct large large_turned(struct large v) {
    struct large r = { v.d, v.c, v.b, v.a };
    return r;
}
int32_t rel_value(struct plain v) { return v.a; }
struct plain rel_made(int32_t a) { struct plain r = { a }; return r; }
int32_t rel_through(int32_t (*f)(struct plain), int32_t a) {
    struct plain r = { a };
    return f(r);
}
