// A zero-sized plain enum by value across `@export` is SC369E, as any
// zero-sized type is; the fix gives it a byte with `derives u8`. A `derives`
// or an `@open` one-variant enum keeps its word and is exported as any
// plain enum.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC369E

enum Plain { A }
enum Byte derives u8 { A }
@open enum Opened { A }

// CHECK: zst_enum_export.k:[[@LINE+4]]:{{[0-9]+}}: error [SC369E]: parameter 'p' of 'take' has type 'Plain', which is zero-sized
// CHECK: fix-it:"{{.*}}zst_enum_export.k":{7:11-7:11}:" derives u8"
// CHECK: zst_enum_export.k:7:6: note [I900N]: 'Plain' has one variant and no 'derives', so it stores no byte
@export("cabi_take")
pub fn take(p: Plain) -> u32 { return 1 }

// CHECK: zst_enum_export.k:[[@LINE+2]]:{{[0-9]+}}: error [SC369E]: 'give' returns 'Plain', which is zero-sized
@export("cabi_give")
pub fn give() -> Plain { return Plain::A }

@export("cabi_byte")
pub fn take_byte(b: Byte, o: Opened) -> Byte { return b }

fn main() -> i32 { return 0 }
