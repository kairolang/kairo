// The code a 16-bit image spends on failing: the runtime's functions for a
// failed index check and the tables that name a panic's place. Real mode has
// one 64 KiB segment for all code, so these bytes come out of every program.
// The image is one link unit that nothing loads or unloads, so no object
// brings a constructor and a destructor that register its table; a program
// that never asks for a panic's place has none of the lookup either.
//
// The limit is a little over what the functions take. A change that needs
// more says why, and inputs/failure_code_bytes.py prints what each function takes.

struct Odd { pub var n: i32 }

fn half(n: i32) panic(Odd) -> i32 {
    if n % 2 == 1 {
        panic Odd { n: n }
    }

    return n / 2
}

fn main() -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < 10; ++i {
        v.push(i)
    }

    try {
        return half(v[4]) + v[v.size() - 1]
    } catch e: Odd {
        return e.n
    }
}

// CHECK: {{^}}kairo_rt_index_fail {{[0-9]+$}}
// CHECK: {{^}}total {{[0-9]+}}, limit 620: fits{{$}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -f %t.img %t.map
// RUN: %kairo %s --target=i686-unknown-none-code16 -Oz --image=flat --map-file %t.map -o %t.img
// RUN: python3 %S/inputs/failure_code_bytes.py %t.map 620 | %FileCheck %s --implicit-check-not=panic_sites --implicit-check-not=kairo_rt_sites_ --implicit-check-not=pthread_mutex_
