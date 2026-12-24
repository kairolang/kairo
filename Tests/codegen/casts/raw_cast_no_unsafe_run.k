// Raw pointer casts that an implicit conversion also does need no unsafe
// context, and derived to base still moves the address under multiple
// inheritance.

class B { pub var a: i32 = 1 }
class C { pub var b: i32 = 2 }
class D derives B, C {}

fn main() -> i32 {
    var d = D()
    var dp: unsafe *D = unsafe &d
    var bp = dp as unsafe *B
    var cp = dp as unsafe *C
    var maybe = dp as (unsafe *C)?
    var x: u8 = 7
    var raw: unsafe *u8 = unsafe &x
    var cr = raw as unsafe *const u8
    var v = raw as unsafe *void
    unsafe {
        if (*bp).a != 1 {
            return 1
        }

        if (*cp).b != 2 {
            return 2
        }

        if (*unwrap!(maybe)).b != 2 {
            return 3
        }

        if *cr != 7 || *(v as unsafe *u8) != 7 {
            return 4
        }
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -A SC226W -o %t.exe --cache-dir %t.d
// RUN: %t.exe
