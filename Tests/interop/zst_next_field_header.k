// A C++ file that includes the header sees a field after an over-aligned
// zero-sized field where Kairo's layout puts it, and the record at Kairo's
// size: a record kept in declared order, a generic record's instances
// Kairo names, and one only the C++ file makes.

pub class Keep {
    pub var v: u8 = 0
    fn op finally(self) { }
}

@layout(declared) pub struct NR { pub var x: u8; pub var pad: [u64; 0]; pub var y: Keep }
pub struct <T> G { pub var x: u8; pub var z: [T; 0]; pub var y: u8 }
pub struct Holder { pub var n: NR; pub var g: G<u64>; pub var h: G<u8> }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "zst_next_field_header.hh"\nnamespace m = ::zst_next_field_header;\nstatic_assert(__builtin_offsetof(m::NR, y) == 8 && sizeof(m::NR) == 16);\nstatic_assert(__builtin_offsetof(m::G<unsigned long>, y) == 8 && sizeof(m::G<unsigned long>) == 16);\nstatic_assert(__builtin_offsetof(m::G<unsigned char>, y) == 1 && sizeof(m::G<unsigned char>) == 2);\nstatic_assert(__builtin_offsetof(m::G<unsigned int>, y) == 4 && sizeof(m::G<unsigned int>) == 8);\nint use() { m::Holder h{}; return h.g.y + h.n.y.v; }\n' > %t.d/use.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc
