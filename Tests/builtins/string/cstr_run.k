// string.c_str() gives a CString: a literal's and a heap string's bytes are
// borrowed, a view's are copied and freed with the CString, and the string
// keeps its state. A const string has c_str. The CString passes straight to a
// C `const char*` parameter and to a Kairo `unsafe *const c_char` one.

ffi "c" import "string.h"

import std::c_char
import std::io

static fails: i32 = 0

fn ck(ok: bool, id: i32) {
    if !ok {
        io::println(f"FAIL {id}")
        fails += 1
    }
}

fn bytes_of(const c: CString) -> unsafe *const u8 {
    unsafe {
        return c.c_ptr() as unsafe *const c_char as unsafe *const u8
    }
}

fn at(const s: string) -> unsafe *const u8 {
    unsafe {
        return s.data() as unsafe *const u8
    }
}

fn length(const s: string) -> usize {
    return strlen(s.c_str())
}

fn takes(p: unsafe *const c_char) -> usize {
    return strlen(p)
}

fn main() -> i32 {
    ck(sizeof CString == 2 * sizeof usize, 1)

    var   lit = "hello"
    const lc  = lit.c_str()
    ck(bytes_of(lc) == at(lit) && lit.is_static(), 2)

    var   heap = lit.copy() + ", world"
    const hc   = heap.c_str()
    ck(bytes_of(hc) == at(heap) && heap.is_owned(), 3)

    // A view has no NUL after it: the bytes are copied, the view stays one.
    var   v  = heap[7..12]
    const vc = v.c_str()
    unsafe {
        var unsafe *q = bytes_of(vc)
        ck(q != at(v) && q[5] == 0 && q[0] == 0x77, 4)
    }

    ck(v.is_view() && v == "world", 5)

    ck(
        strlen(lit.c_str()) == 5 && strlen(heap.c_str()) == 12 && strlen(v.c_str()) == 5,
        6,
    )

    ck(length(v) == 5 && length(heap) == 12, 7)
    ck(takes(v.c_str()) == 5 && takes(vc) == 5, 8)

    // A moved CString keeps pointing at the same bytes, copy or borrow.
    var keep: [CString]
    var ptrs: [unsafe *const u8]
    var words                    = ["alpha beta", "gamma"]
    for var i: usize = 0; i < 40; i += 1 {
        var w = words[i % 2][0..5]
        keep.push(w.c_str())
        ptrs.push(bytes_of(keep[i]))
    }

    var same = true
    for var i: usize = 0; i < 40; i += 1 {
        unsafe {
            same = same && bytes_of(keep[i]) == ptrs[i] && ptrs[i][5] == 0 && takes(keep[i]) == 5
        }
    }

    ck(same, 9)

    if fails == 0 {
        io::println("ok")
    }

    return fails
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines
// CHECK: ok
