// An over-aligned zero-sized field and the plain fields declared before a
// field with a destructor are ordered among themselves, and the zero-sized
// one goes first: no gap is left before the field with the destructor, which
// is still stored after both. Each field is at its offsetof in memory, and a
// C++ file that includes the header sees the same offsets and sizes.

pub class Keep {
    pub var v: u8 = 0
    fn op finally(self) { }
}

pub struct One { pub var x: u8; pub var pad: [u64; 0]; pub var y: Keep }
pub struct Two {
    pub var x: u8
    pub var a: [u64; 0]
    pub var y: Keep
    pub var b: [u32; 0]
    pub var w: u8
}

pub struct Both { pub var o: One; pub var t: Two }

fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn main() -> i32 {
    var o = One { x: 1 }
    if off(o, &o.y as usize) != (offsetof One.y) || (offsetof One.y) != 1 || (sizeof One) != 8 {
        return 1
    }

    if off(o, &o.x as usize) != (offsetof One.x) || (offsetof One.x) != 0 {
        return 2
    }

    var t = Two { x: 1, w: 2 }
    if off(t, &t.y as usize) != (offsetof Two.y) || (offsetof Two.y) != 1 {
        return 3
    }

    if off(t, &t.w as usize) != (offsetof Two.w) || (offsetof Two.w) != 2 || (sizeof Two) != 8 {
        return 4
    }

    return if (t.x == 1 && t.w == 2 && o.x == 1) => 0 else => 5
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/c
// RUN: %t.exe
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "next_field_ctor_order_run.hh"\nnamespace m = ::next_field_ctor_order_run;\nstatic_assert(__builtin_offsetof(m::One, x) == 0 && __builtin_offsetof(m::One, y) == 1 && sizeof(m::One) == 8);\nstatic_assert(__builtin_offsetof(m::Two, y) == 1 && __builtin_offsetof(m::Two, w) == 2 && sizeof(m::Two) == 8);\nint use() { m::Both b{}; return b.o.y.v + b.t.w; }\n' > %t.d/use.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../../Lib %t.d/use.cc
