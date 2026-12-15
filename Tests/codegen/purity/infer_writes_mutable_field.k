// -finfer-purity: a `mutable` field is written through a `const` record
// parameter, which is a reference to the caller's record, so the writer is
// not pure: with the attribute, -O2 dropped a call whose result is unused and
// the write with it. A function that only reads the field stays pure, and a
// read after a write sees it, in a `const` global too.
import std::io

struct Hits {
    mutable var n: i32
    var         k: i32
}

const TOTAL: Hits = Hits { n: 1, k: 2 }

@no_inline fn touch(const h: Hits) -> i32 {
    h.n += 1
    return 4
}

@no_inline fn touch_twice(const h: Hits) -> i32 {
    var a = touch(h)
    return a + touch(h)
}

@no_inline fn total() -> i32 {
    return TOTAL.n
}

fn main() -> i32 {
    var h = Hits { n: 1, k: 1 }
    var r = touch(h)
    r = touch(h)
    io::println(f"touch {h.n} {r}")
    r = touch_twice(h)
    io::println(f"twice {h.n} {r}")
    var before = total()
    r = touch(TOTAL)
    io::println(f"total {before} {total()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --implicit-check-not="(({{pure|const}})) signed int touch"
// CXX: ((pure)) signed int total(

// REQUIRES: clang
// RUN: rm -rf %t.d %t.o0.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.o0.exe --cache-dir %t.d/o0
// RUN: %t.o0.exe | %FileCheck %s --check-prefix=OUT
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT
// OUT:      touch 3 4
// OUT-NEXT: twice 5 8
// OUT-NEXT: total 1 2
