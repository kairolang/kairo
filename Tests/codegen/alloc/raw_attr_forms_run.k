// Raw heap storage in the documented spelling: the allocation attributes
// @alloc(size:, align:) and @free(size:, align:), which return and take an
// unsafe *u8. Typed access casts to unsafe *i32 inside unsafe.

class Owner {
    var data: unsafe *i32 = &null

    fn Owner(self) = default

    @move
    fn Owner(self, other: Self) {
        self.data = other.data
        other.data = &null
    }

    fn init(self) {
        self.data = unsafe (@alloc(size: sizeof i32 * 10, align: alignof i32) as unsafe *i32)
    }

    fn op finally(self) {
        if self.data != &null {
            unsafe { @free(size: sizeof i32 * 10, align: alignof i32) (self.data as unsafe *u8) }
            self.data = &null
        }
    }
}

fn main() -> i32 {
    var raw: unsafe *i32 = unsafe (@alloc(size: sizeof i32 * 2, align: alignof i32) as unsafe *i32)
    unsafe { *raw = 40 }
    unsafe { *(raw + 1) = 2 }
    var r: i32
    unsafe { r = *raw + *(raw + 1) }
    unsafe { @free(size: sizeof i32 * 2, align: alignof i32) (raw as unsafe *u8) }

    var buf: unsafe *u8 = @alloc(size: 1024, align: 1)
    buf[0] = 0xFF
    @free(size: 1024, align: 1) buf

    var o = Owner()
    o.init()
    return r
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: %t.exe; test $? -eq 42
