// A C++ includer sees a record holding a zero-sized class field with a
// lifecycle as a record it can build, copy, assign and destroy, at Kairo's
// size and offsets; a record whose zero-sized field has no lifecycle stays
// trivially copyable.

pub class Guard {
    pub fn Guard(self) { }

    @copy pub fn Guard(self, const other: Self) { }

    fn op finally(self) { }
}

pub struct Marker { }

pub struct Rec { pub var x: u32; pub var g: Guard; pub var y: u32 }

pub struct Trivial { pub var x: u32; pub var m: Marker; pub var y: u32 }

@relocatable pub struct Moved { pub var x: u64; pub var m: Marker }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "zst_member_lifecycle_header.hh"\nnamespace m = ::zst_member_lifecycle_header;\nstatic_assert(sizeof(m::Rec) == 8 && __builtin_offsetof(m::Rec, y) == 4);\nstatic_assert(sizeof(m::Trivial) == 8 && __builtin_offsetof(m::Trivial, y) == 4);\nstatic_assert(__is_trivially_copyable(m::Trivial) && __is_trivially_copyable(m::Moved) && sizeof(m::Moved) == 8);\nstatic_assert(!__is_trivially_copyable(m::Rec) && __is_constructible(m::Rec) && __is_constructible(m::Rec, const m::Rec&) && __is_assignable(m::Rec&, const m::Rec&));\nm::Rec copy(const m::Rec& r) { m::Rec s; s = r; return s; }\n' > %t.d/use.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc
