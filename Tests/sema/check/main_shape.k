// A file-scope `main` is the program's `int main`, so its shape is fixed: no
// generic parameters, a result that is a number (or none), and at most the
// argument count, the argument array and the environment. Anything else is
// an error at the source. A `main` in a `module` block is an ordinary
// function and keeps any shape.

import std::ctypes::c_char

eval if defined!(GENERIC) {
    fn <T> main() -> i32 { return 0 }
} else if defined!(NULLABLE) {
    fn main() -> i32? { return 0 }
} else if defined!(COUNT) {
    fn main(a: usize) -> i32 { return 0 }
} else if defined!(ARRAY) {
    fn main(argc: i32, argv: unsafe *unsafe *u8) -> i32 { return 0 }
} else if defined!(MANY) {
    fn main(argc: i32, argv: unsafe *unsafe *c_char, envp: unsafe *unsafe *c_char, x: i32) -> i32 { return 0 }
} else if defined!(FULL) {
    fn main(argc: i32, argv: unsafe *unsafe *const c_char, envp: unsafe *unsafe *c_char) -> u8 { return 0 }
} else {
    module m {
        fn main(a: usize) -> string { return "" }
    }

    fn main() -> bool { return true }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -DGENERIC 2>&1 || true; } | %FileCheck %s --check-prefix=GENERIC
// GENERIC: main_shape.k:10:9: error [SC001E]: 'main' cannot be generic: it is the program's one entry point
// RUN: { %kairo %s --type-check-only -DNULLABLE 2>&1 || true; } | %FileCheck %s --check-prefix=NULLABLE
// NULLABLE: main_shape.k:12:18: error [SC001E]: 'main' returns the program's exit status, a number; 'i32?' is not one
// RUN: { %kairo %s --type-check-only -DCOUNT 2>&1 || true; } | %FileCheck %s --check-prefix=COUNT
// COUNT: main_shape.k:14:13: error [SC001E]: the first parameter of 'main' is the argument count, an 'i32'
// RUN: { %kairo %s --type-check-only -DARRAY 2>&1 || true; } | %FileCheck %s --check-prefix=ARRAY
// ARRAY: main_shape.k:16:24: error [SC001E]: parameter 2 of 'main' is the argument array, an 'unsafe *unsafe *c_char'
// RUN: { %kairo %s --type-check-only -DMANY 2>&1 || true; } | %FileCheck %s --check-prefix=MANY
// MANY: main_shape.k:18:{{[0-9]+}}: error [SC001E]: 'main' takes at most three parameters: the argument count, the argument array and the environment
// RUN: %kairo %s --type-check-only -DFULL 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
