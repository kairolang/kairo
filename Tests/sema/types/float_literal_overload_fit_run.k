// An untyped literal ranks Exact at a float parameter only when it fits that
// float (primitives.mdx, Floating-Point: a literal must fit the type it
// takes); one that rounds to an infinity there ranks below it, so a candidate
// whose float holds it wins. Between floats it fits, the float literal
// prefers the float it takes with no expected type: f64, or past f64 the
// narrowest wider float that holds it (f80 on this host, f256 past f128,
// f512 past f256).

import std::io

fn g(x: f16) -> i32 { return 16 }
fn g(x: f32) -> i32 { return 32 }
fn q(x: f16) -> i32 { return 16 }
fn q(x: bf16) -> i32 { return 1016 }
fn h(x: f32) -> i32 { return 32 }
fn h(x: f64) -> i32 { return 64 }
fn k(x: f64) -> i32 { return 64 }
fn k(x: f128) -> i32 { return 128 }
fn m(x: f80) -> i32 { return 80 }
fn m(x: f128) -> i32 { return 128 }
fn p(x: f256) -> i32 { return 256 }
fn p(x: f512) -> i32 { return 512 }

fn main() -> i32 {
    // past f16: the other float
    io::println(f"{g(70000)} {g(-70000)} {g(1e10)} {g(0x1p16)} {q(70000)}")
    // past f32 / f64
    io::println(f"{h(1e39)} {h(1.5)} {k(1e400)} {k(1.5)}")
    // both fit: the literal's own float
    io::println(f"{m(1e400)} {p(1e5000)} {p(1e78914)}")
    // f256's edge: max 1.611325717485760473619572118452005010644023874549669517476371250496071826...e78913
    io::println(f"{p(1.61132571748576047361957211845200501064402387454966951747637125049607182e78913)} {p(1.6113257174857604736195721184520050106440238745496695174763712504960718307e78913)}")
    io::println(f"{p(0x1p262143)} {p(0x1.fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffp262143)} {p(0x1.fffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7p262143)} {p(0x1.fffffffffffffffffffffffffffffffffffffffffffffffffffffffffff8p262143)} {p(0x2p262143)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 32 32 32 32 1016
// CHECK-NEXT: 64 64 128 64
// CHECK-NEXT: 80 256 512
// CHECK-NEXT: 256 512
// CHECK-NEXT: 256 256 256 512 512
