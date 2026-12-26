// The edits SC245E gives at C's `...` compile and pass the pointer: a
// `CString`'s `.c_ptr()`, and the cast through a class's `@implicit op as`.

ffi "c" import "stdio.h"

class Handle {
    pub var p: *const u8
    fn Handle(self, p: *const u8) { self.p = p }
    @copy fn Handle(self, const other: Self) { self.p = other.p }
    fn op finally(self) { }
    @implicit pub fn op as (const self) -> *const u8 { return self.p }
}

fn main() -> i32 {
    var s: string = "fixed".copy()
    printf("%s\n", s.c_str().c_ptr())
    var b: u8 = 7
    var h = Handle(const &b)
    printf("%d\n", ((h as *const u8) == &b) as i32)
    printf("%d\n", *(h as *const u8) as i32)
    return 0
}

// --- lit wiring -----------------------------------------------------------

// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: fixed
// CHECK-NEXT: 1
// CHECK-NEXT: 7
