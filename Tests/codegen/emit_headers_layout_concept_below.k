// kals' clangd bridge: under --emit-headers-layout a prototype stays below
// the concept its bound names. `main` comes first in the header, so every
// line above it is free when the function is placed.
pub interface Readable {
    fn read(self) -> i32
}

pub interface Stream derives Readable {
    fn seek(self, at: i32)
}

pub class File {
    pub var pos: i32 = 0
    fn File(self) { }
}

extend File {
    pub fn read(self) -> i32 { return self.pos }
    pub fn seek(self, at: i32) { self.pos = at }
}

pub fn <T impl Stream> pump(s: *T) -> i32 {
    s->seek(2)
    return s->read()
}

fn main() -> i32 {
    var f = File()
    return pump(&f)
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h --emit-headers-layout
// RUN: printf '#include "h/emit_headers_layout_concept_below.hh"\nint f(emit_headers_layout_concept_below::File& f) { return f.pos; }\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only -I %S/../../Lib %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty
// CXX-NOT: error
