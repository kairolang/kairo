// `import std` alone reaches what the std root re-exports by name: the console
// writers, move, copy and iter, spelled std::<name>, and importing one of them
// binds the bare name.

import std
import std::{
    eprintln,
    print,
}

fn main() -> i32 {
    var s = "moved"
    var t = std::move(s)
    var u = std::copy(t)
    std::println(u)
    std::print("a")
    print("b\n")
    std::eprint("e1 ")
    eprintln("e2")
    var v: [i32] = [1, 2, 3]
    std::println(f"{std::iter(v.iter()).count()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out 2> %t.err
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=ERR --match-full-lines < %t.err
// OUT: moved
// OUT-NEXT: ab
// OUT-NEXT: 3
// ERR: e1 e2
