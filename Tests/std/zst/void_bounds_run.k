// XFAIL: *
// `void` meets the library bounds every primitive meets: it is a set
// element and a map key (Hash, equality), it copies and moves, and two of
// them compare equal. Waits on `void` having Hash and Default in the
// builtin library and equality in the compiler.

import std::{move, copy}

fn main() -> i32 {
    var s: {void}
    s.insert(())
    s.insert(())
    if s.size() != 1 { return 1 }

    var m: {void: u32}
    m.insert((), 1)
    m.insert((), 2)
    if m.size() != 1 { return 2 }

    var a = ()
    var b = copy(a)
    var c = move(b)
    if a != c { return 3 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
