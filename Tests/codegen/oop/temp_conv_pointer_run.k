// The forms that may take the pointer an `@implicit op as` makes: an
// argument of a temporary (the temporary lives until the call returns), a
// named value, and a temporary whose type has no destructor. Each reads
// the bytes it points to.

ffi "c" import "string.h"

import builtin::ctypes::c_char
import std::io

// The shape of the library's CStr: owns its bytes, freed by its destructor.
class CStr {
    var s: string

    fn CStr(self, const t: string) {
        self.s = t.copy()
    }

    @implicit fn op as (self) -> unsafe *const c_char {
        return unsafe (self.s.c_ptr() as unsafe *const c_char)
    }
}

// No destructor: the pointer is into static bytes, not into the value.
struct Plain {
    var p: unsafe *const c_char

    @implicit fn op as (const self) -> unsafe *const c_char {
        return self.p
    }
}

struct Holder {
    var p: unsafe *const c_char
}

fn mk(const t: string) -> CStr {
    return CStr(t)
}

fn len(p: unsafe *const c_char) -> usize {
    return unsafe strlen(p)
}

fn main() -> i32 {
    var a                       = len(mk("abc"))
    var c                       = mk("hello")
    var q: unsafe *const c_char = c
    var h                       = Holder { p: c }
    h.p = c
    var r: unsafe *const c_char = Plain { p: q }
    std::io::println(f"{a} {len(q)} {len(h.p)} {len(r)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 3 5 5 5
