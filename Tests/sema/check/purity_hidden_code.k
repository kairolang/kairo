// A written `const` or `@pure` covers code that no call in the body shows. The
// promise is accepted where that code has no effect, or where one is only
// possible, and a warning about it hides no error in the same function.

ffi "c++" import "inputs/purity_hidden.hh"

var level = 3
struct Plain { var v: i32 = 4 }
struct Level { var v: i32 = level }

class Built {
    pub var v: i32
    pub fn Built(self) {
        self.v = level
    }
}

@pure fn ok_first_use(n: i32) -> i32 {
    return constant + n
}

@pure fn ok_folded(n: i32) -> i32 {
    return folded(n)
}

@pure fn ok_reads(n: i32) -> i32 {
    return reads(n)
}

@pure fn ok_built(n: i32) -> i32 {
    var p: Pair
    return p.v + n
}

@pure fn <T> ok_number(const p: T) -> i32 {
    return 1
}

@pure fn <T> ok_generic(const p: T) -> i32 {
    return ok_number(p) + 1
}

@pure fn <T> ok_pointer(const p: *T) -> i32 {
    return ok_pointee(p)
}

@pure fn <T> ok_pointee(const p: *T) -> i32 {
    return 1
}

@pure fn <U> takes_any(x: U) -> i32 {
    return 1
}

@pure fn <U> takes_pointer(x: *U) -> i32 {
    return 1
}

@pure fn <T> ok_pointer_to_any(p: **T) -> i32 {
    return takes_any(*p)
}

@pure fn <T> ok_pointer_to_pointer(p: **T) -> i32 {
    return takes_pointer(*p)
}

@pure fn <T> ok_chosen_pointer(const a: *T, const b: *T, c: bool) -> i32 {
    return takes_any(if c => a else => b)
}

fn ok_default() const -> i32 {
    return Plain {}.v
}

@pure fn ok_default_reads() -> i32 {
    return Level {}.v
}

@pure fn both(n: i32) -> i32 {
    var b: Built
    level = n
    return b.v
}

@pure fn aliased() -> i32 {
    alias = 5
    return 1
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="'ok_"
// CHECK: purity_hidden_code.k:80:{{[0-9]+}}: {{warning|error}} [SC200{{W|E}}]: 'both' is @pure, so it cannot call 'Built'
// CHECK: purity_hidden_code.k:81:{{[0-9]+}}: error [SC200E]: 'both' is @pure, so it cannot write the global 'level'
// CHECK: purity_hidden_code.k:86:{{[0-9]+}}: error [SC200E]: 'aliased' is @pure, so it cannot write the global 'alias'
