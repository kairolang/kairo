// A `requires` clause that tests the `sizeof` of an imported C++ record is
// still undecided where the partial is chosen: clang lays the record out,
// and the note says so.

ffi "c++" import "requires_size_cxx.h"

struct <T> Pick { var tag: u8 }
struct <T> Pick<T> requires sizeof T == 8 { var tag: u8; var extra: u8 }

fn main() -> i32 {
    var a = Pick<CxxPoint> { tag: 1 }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: requires_size_cxx.k:11:13: error [SC158E]: cannot decide whether a partial specialization of 'Pick' applies to these arguments
// CHECK-NEXT: requires_size_cxx.k:8:1: note [SC158N]: its 'requires' clause reads the 'sizeof' or 'alignof' of a type whose layout is not known here: a C++ type, a generic instance that is not zero-sized, or a class with a base
