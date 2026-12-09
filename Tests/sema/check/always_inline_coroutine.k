// A generator or an `async` function cannot be `@always_inline`: a call
// makes the coroutine's frame and returns, and the body runs when the frame
// is resumed, never in the caller. SC401E names which, with the note at the
// attribute and a fix-it that removes it.

@always_inline
priv fn gen(n: i32) -> yield i32 {
    yield n
}

@always_inline
priv fn work(x: i32) async -> i32 { return x }

fn main() -> i32 {
    var t = 0
    for v in gen(2) {
        t += v
    }

    return t - 2
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: always_inline_coroutine.k:7:9: error [SC401E]: '@always_inline' function 'gen' is a generator: a call makes its frame, and the body runs in the resumptions, not in the caller
// CHECK-DAG: always_inline_coroutine.k:12:9: error [SC401E]: '@always_inline' function 'work' is async: a call makes its frame, and the body runs in the resumptions, not in the caller
// CHECK-DAG: always_inline_coroutine.k:6:1: note [SC401N]: the attribute is here
// CHECK-DAG: always_inline_coroutine.k:11:1: note [SC401N]: the attribute is here
