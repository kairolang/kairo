// The '{' of an `ffi "c"` block may stand on a later line than the language
// string, as after every other header. What the block declares has C linkage:
// `abs`, `toupper` and `tolower` are the C library's.

ffi "c"
{
    fn abs(x: i32) -> i32
}

ffi "c" // why

// and why not

{
    fn toupper(c: i32) -> i32
}

module inner
{
    ffi "c"
    {
        fn tolower(c: i32) -> i32
    }

    pub fn low(c: i32) -> i32
    {
        return tolower(c)
    }
}

ffi "c" fn isdigit(c: i32) -> i32

fn main() -> i32
{
    if abs(-3) != 3 { return 1 }
    if toupper('a' as i32) != 'A' as i32 { return 2 }
    if inner::low('B' as i32) != 'b' as i32 { return 3 }
    if isdigit('7' as i32) == 0 { return 4 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.exe %t.cache
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %t.exe
// OK-NOT: error
