// An `ffi import` looks beside the importing file first. A program, an object
// or an archive there is no header, so a program named after the header its
// source imports builds again: `mutex` means the C++ library's header. When
// nothing else has the name, the error says what the file is. A text file of
// the name is the header, before the library's

ffi "c++" import "mutex"

import std::io::println

fn main() {
    println("built again")
}

// --- lit wiring ---
// The build runs where the program lands, so the name is found beside the .k
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/both %t.d/none %t.d/text && cp %s %t.d/m.k
// RUN: timeout 300 %kairo %t.d/m.k -o %t.d/mutex
// RUN: timeout 60 %kairo %t.d/m.k -o %t.d/mutex
// RUN: %t.d/mutex | %FileCheck %s --check-prefix=OUT
// OUT: built again

// Two files that name the header share one parse
// RUN: cp %t.d/mutex %t.d/both/mutex
// RUN: { echo 'ffi "c++" import "mutex"'; echo 'ffi "c++" import "vector"'; echo 'pub fn f() -> i32 = 0'; } > %t.d/both/b.k
// RUN: { echo 'ffi "c++" import "mutex"'; echo 'import self::b'; echo 'fn main() -> i32 = b::f()'; } > %t.d/both/m.k
// RUN: timeout 60 %kairo %t.d/both/m.k --type-check-only

// RUN: cp %t.d/mutex %t.d/none/no_such_header
// RUN: { echo 'ffi "c++" import "no_such_header"'; echo 'fn main() {}'; } > %t.d/none/m.k
// RUN: { timeout 60 %kairo %t.d/none/m.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE-NOT: error
// NONE: m.k:1:18: error [CL001E]: 'no_such_header' file not found: the file of that name beside the import is a program, an object or an archive
// NONE-NOT: error

// RUN: echo 'inline int only_in_the_text_file() { return 0; }' > %t.d/text/mutex
// RUN: { echo 'ffi "c++" import "mutex"'; echo 'fn main() -> i32 = only_in_the_text_file()'; } > %t.d/text/m.k
// RUN: timeout 60 %kairo %t.d/text/m.k --type-check-only
