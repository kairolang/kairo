// `CStr` still names the type and warns with the name that replaces it.

import std::io

fn main() -> i32 {
    var s: string  = "ab"
    var c: CStr    = s.c_str()
    var d: CString = s.c_str()
    var p          = c.c_ptr()
    var q          = d.c_ptr()
    if unsafe *(p as unsafe *const u8) == 97 && unsafe *(q as unsafe *const u8) == 97 {
        io::println("OK")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=WARN
// RUN: %t.exe | %FileCheck %s
// WARN: warning [SC146W]: 'CStr' is deprecated: use CString
// CHECK: OK
