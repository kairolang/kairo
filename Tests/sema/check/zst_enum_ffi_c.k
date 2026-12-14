// A zero-sized plain enum by value across an `ffi "c"` function is SC369E,
// as any zero-sized type is; the fix gives it a byte with `derives u8`. A
// `derives` or an `@open` one-variant enum keeps its word and crosses C as
// any plain enum. Its own file: the ffi "c" checks run after the type
// checks, which stop at zst_enum_export.k's errors.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC369E

enum Plain { A }
enum Byte derives u8 { A }
@open enum Opened { A }

// CHECK: zst_enum_ffi_c.k:[[@LINE+3]]:{{[0-9]+}}: error [SC369E]: parameter 'p' of 'ffi "c"' function 'cabi_back' has type 'Plain', which is zero-sized
// CHECK: fix-it:"{{.*}}zst_enum_ffi_c.k":{8:11-8:11}:" derives u8"
// CHECK: zst_enum_ffi_c.k:8:6: note [I900N]: 'Plain' has one variant and no 'derives', so it stores no byte
ffi "c" fn cabi_back(p: Plain) -> u32

ffi "c" fn cabi_byte(b: Byte) -> Byte
ffi "c" fn cabi_opened(o: Opened) -> Opened

fn main() -> i32 { return 0 }
