// Two member specializations whose arguments are two Kairo types and one type
// for the target: one body would run for both, so the second is an error.
// That holds for the method's arguments and for the class's. Arguments that
// stay apart on the target are two specializations
// REQUIRES: host-linux || sysroot-x86_64-linux-gnu

class <T> Size { fn <U> m(self) -> i32 { return 1 } }
extend Size<u8> { fn <> m<usize>(self) -> i32 { return 2 } }
extend Size<u8> { fn <> m<u64>(self) -> i32 { return 3 } }
extend Size<u8> { fn <> m<isize>(self) -> i32 { return 4 } }
extend Size<u8> { fn <> m<i64>(self) -> i32 { return 5 } }

class <T> Ptr { fn <U> m(self) -> i32 { return 1 } }
extend <T> Ptr<T> { fn <> m<*i32>(self) -> i32 { return 2 } }
extend <T> Ptr<T> { fn <> m<unsafe *i32>(self) -> i32 { return 3 } }

class Plain { fn <U> m(self) -> i32 { return 1 } }
extend Plain { fn <> m<[usize]>(self) -> i32 { return 2 } }
extend Plain { fn <> m<[u64]>(self) -> i32 { return 3 } }

class <T> Owner { fn <U> m(self) -> i32 { return 1 } }
extend Owner<usize> { fn <> m<i32>(self) -> i32 { return 2 } }
extend Owner<u64> { fn <> m<i32>(self) -> i32 { return 3 } }

// accepted: every pair here is two types for the target
class <T> Apart { fn <U> m(self) -> i32 { return 1 } }
extend Apart<u8> { fn <> m<usize>(self) -> i32 { return 2 } }
extend Apart<u8> { fn <> m<u32>(self) -> i32 { return 3 } }
extend Apart<u8> { fn <> m<i64>(self) -> i32 { return 4 } }
extend Apart<u8> { fn <> m<*i32>(self) -> i32 { return 5 } }
extend Apart<u8> { fn <> m<*const i32>(self) -> i32 { return 6 } }
extend Apart<i8> { fn <> m<u64>(self) -> i32 { return 7 } }

// accepted: the combination is written itself
class <T> Both { fn <U> m(self) -> i32 { return 1 } }
extend <T> Both<T> { fn <> m<usize>(self) -> i32 { return 2 } }
extend Both<u8> { fn <U> m(self) -> i32 { return 3 } }
extend Both<u8> { fn <> m<usize>(self) -> i32 { return 4 } }

// one of the pair fixes only the method's arguments or only the class's
class <T> Wide { fn <U> m(self) -> i32 { return 1 } }
extend <T> Wide<T> { fn <> m<usize>(self) -> i32 { return 2 } }
extend Wide<u8> { fn <> m<u64>(self) -> i32 { return 3 } }

class <T> Open { fn <U> m(self) -> i32 { return 1 } }
extend Open<u64> { fn <> m<i32>(self) -> i32 { return 3 } }
extend Open<usize> { fn <U> m(self) -> i32 { return 2 } }

// reported once: the instance takes the wider one's argument itself
class <T> Third { fn <U> m(self) -> i32 { return 1 } }
extend <T> Third<T> { fn <> m<usize>(self) -> i32 { return 2 } }
extend Third<u8> { fn <> m<usize>(self) -> i32 { return 3 } }
extend Third<u8> { fn <> m<u64>(self) -> i32 { return 4 } }

// accepted: with equal types the one that fixes both is more specialized
class <T> Equal { fn <U> m(self) -> i32 { return 1 } }
extend <T> Equal<T> { fn <> m<usize>(self) -> i32 { return 2 } }
extend Equal<u8> { fn <> m<usize>(self) -> i32 { return 3 } }
extend Equal<u16> { fn <U> m(self) -> i32 { return 4 } }
extend Equal<u16> { fn <> m<i32>(self) -> i32 { return 5 } }
extend Equal<u16> { fn <> m<usize>(self) -> i32 { return 6 } }
extend Equal<u32> { fn <> m<u32>(self) -> i32 { return 7 } }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      member_spec_one_type.k:9:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target, so one body would run for both: remove one of them
// CHECK-NEXT: member_spec_one_type.k:8:{{[0-9]+}}: note [R052N]: the other specialization is here
// CHECK:      member_spec_one_type.k:11:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK-NEXT: member_spec_one_type.k:10:{{[0-9]+}}: note [R052N]: the other specialization is here
// CHECK:      member_spec_one_type.k:15:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK-NEXT: member_spec_one_type.k:14:{{[0-9]+}}: note [R052N]: the other specialization is here
// CHECK:      member_spec_one_type.k:19:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK-NEXT: member_spec_one_type.k:18:{{[0-9]+}}: note [R052N]: the other specialization is here
// CHECK:      member_spec_one_type.k:23:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK-NEXT: member_spec_one_type.k:22:{{[0-9]+}}: note [R052N]: the other specialization is here
// CHECK:      member_spec_one_type.k:43:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK-NEXT: member_spec_one_type.k:42:{{[0-9]+}}: note [R052N]: the other specialization is here
// CHECK:      member_spec_one_type.k:46:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK-NEXT: member_spec_one_type.k:47:{{[0-9]+}}: note [R052N]: the other specialization is here
// CHECK:      member_spec_one_type.k:53:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK-NEXT: member_spec_one_type.k:52:{{[0-9]+}}: note [R052N]: the other specialization is here
