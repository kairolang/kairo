// `eval(maybe) fn` is one body for both uses: an enum discriminant runs it at
// compile time, and run-time code calls it as an ordinary function with a
// string it only has at run time. `spelling_hash` is the FNV variant the lexer
// hashes spellings with, so the expected values are what Scripts/gen.py eval-hash
// prints for each spelling.

import std::io

eval(maybe) fn spelling_hash(s: string) -> u32 {
    var h: u64 = 0x14650FB0739D0383
    for var i: usize = 0; i < s.size(); ++i {
        h = (h ^ (s.data()[i] as u64)) * 0x00000100000001b3
        h ^= (i as u64)
    }

    h = (h ^ ((s.size() as u64) * 0x9e3779b97f4a7c15)) + 0xFF
    return ((h >> 32) ^ h) as u32
}

enum Tok derives u32 {
    LBrace = spelling_hash("{"),
    RBrace = spelling_hash("}"),
    Fn     = spelling_hash("fn"),
}

// the argument is a parameter: no compile-time value, so an `eval fn` could
// not be called like this (SC192E)
fn hash_of(s: string) -> u32 {
    return spelling_hash(s)
}

fn word(a: string, b: string) -> string {
    var w = a.copy()
    w.push_string(b)
    return w
}

fn main() -> i32 {
    var rb = word("", "}")
    var lb = word("", "{")
    var fnw = word("f", "n")
    io::println(f"lbrace {Tok::LBrace as u32} {hash_of(lb.copy())}")
    io::println(f"rbrace {Tok::RBrace as u32} {hash_of(rb.copy())}")
    io::println(f"fn {Tok::Fn as u32} {hash_of(fnw.copy())}")
    io::println(f"equal {(Tok::RBrace as u32) == hash_of(rb.copy())} {(Tok::Fn as u32) == hash_of(fnw)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: lbrace 3591182865 3591182865
// CHECK-NEXT: rbrace 3591203555 3591203555
// CHECK-NEXT: fn 2670215509 2670215509
// CHECK-NEXT: equal true true
