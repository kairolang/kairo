// A Kairo `string` passed to a C `const char*` parameter through
// `string.c_str()` (c-cpp-calling.mdx, Strings and const char*): a literal's
// static bytes and an owned string's block both end in a NUL and are
// borrowed; a view is copied for the call. A const string has c_str too.

ffi "c" import "string.h"

fn length(const s: string) -> usize {
    return strlen(s.c_str())
}

fn main() -> i32 {
    var s = "hello"
    var o = s.copy() + ", world"                // owned: its block keeps the NUL
    o.push('!')
    var v = o[7..12]                            // a view: "world", no NUL after it
    return (strlen(s.c_str()) + strlen(o.c_str()) + length(v)) as i32   // 5 + 13 + 5
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 23
