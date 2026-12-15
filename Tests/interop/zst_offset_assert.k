// A header that names a generic record instance with a zero-sized field
// pins each such field's offset: a static_assert beside the instance
// compares the offset the record computes from the fields before it with
// the compiler's layout. A C++ file that includes the header compiles.

pub struct Marker {}
pub struct <T> Tail { pub var x: u8; pub var y: u8; pub var z: [T; 0] }
pub struct <K, V> Entry { pub var key: K; pub var val: V }
pub struct Holder { pub var t: Tail<u64>; pub var e: Entry<u64, Marker> }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --input-file %t.d/h/zst_offset_assert.hh
// RUN: printf '#include "zst_offset_assert.hh"\nint use() { ::zst_offset_assert::Holder h{}; return h.t.x; }\n' > %t.d/use.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc
// CHECK: static_assert(__builtin_offsetof(::zst_offset_assert::Tail<unsigned long{{( long)?}}>, z) +::zst_offset_assert::Tail<unsigned long{{( long)?}}>::__kairo_zk(::__kairo_zi<2>
// CHECK-NEXT: }
// CHECK-NEXT: ) == 8);
// CHECK: static_assert(__builtin_offsetof(::zst_offset_assert::Entry<unsigned long{{( long)?}},::zst_offset_assert::Marker>, key)
// CHECK: ) == 0);
// CHECK: static_assert(__builtin_offsetof(::zst_offset_assert::Entry<unsigned long{{( long)?}},::zst_offset_assert::Marker>, val)
// CHECK: ) == 8);
