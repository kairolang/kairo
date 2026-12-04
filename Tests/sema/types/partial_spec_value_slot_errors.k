// A specialization's pattern argument fills a slot of the primary and takes
// that slot's kind, as an argument at a use does: a value slot takes a
// value or a value parameter, a type slot a type or a type parameter. Each
// mismatch is R060E at the argument, with a note at the primary's
// parameter.
class <eval N: usize, T> E { }

class <eval M: usize> E<3, M> { }

class <P> E<P, i32> { }

class <> E<i32, bool> { }

// Only the argument itself may be a value parameter: one nested in a type
// argument is a type operand, so `*M` is no type.
class <eval M: usize> E<M, *M> { }

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: partial_spec_value_slot_errors.k:8:28: error [R060E]: 'T' is a type parameter; it takes a type, not a value
// CHECK-NEXT: partial_spec_value_slot_errors.k:6:23: note [R060N]: 'T' is declared here
// CHECK: partial_spec_value_slot_errors.k:10:13: error [R060E]: 'N' is a generic value parameter; it takes a compile-time value, not a type
// CHECK-NEXT: partial_spec_value_slot_errors.k:6:8: note [R060N]: 'N' is declared here
// CHECK: partial_spec_value_slot_errors.k:12:12: error [R060E]: 'N' is a generic value parameter; it takes a compile-time value, not a type
// CHECK-NEXT: partial_spec_value_slot_errors.k:6:8: note [R060N]: 'N' is declared here
// CHECK: partial_spec_value_slot_errors.k:16:29: error [R023E]: 'M' is a value parameter and cannot be used as a type
// CHECK-NEXT: partial_spec_value_slot_errors.k:16:8: note [R023N]: declared as a generic value parameter here
