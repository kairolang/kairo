// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// In context a C macro converts as an unsuffixed literal does: to any
// integer type that holds its value. DEV_PORT is the int 4005 in C, and
// takes a u16 parameter and a u16 variable without a cast.
// typing_context_errors.k: a type that does not hold it is an error.
ffi "c++" import "typing_dev.h"

fn take16(port: u16) -> i32 {
    return if (port == 4005) => (0) else => 1
}

fn main() -> i32 {
    var p: u16 = DEV_PORT!
    return take16(DEV_PORT!) + take16(p)
}
