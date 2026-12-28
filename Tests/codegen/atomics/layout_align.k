// An `atomic T` has the size of T and is aligned to it, where a plain i64 on
// 32-bit x86 is aligned to 4. The compiler's `sizeof` and `alignof` say what the
// built program has, a struct's padding included.

struct Mixed {
    var a: u8         = 1
    var b: atomic i64 = 2
}

eval SIZE_OF_MIXED  = sizeof(Mixed)
eval ALIGN_OF_MIXED = alignof(Mixed)
eval ALIGN_OF_I64   = alignof(atomic i64)

fn main() -> i32 {
    var m  = Mixed {}
    var mb = unsafe (&m as usize)
    if unsafe (&m.b as usize) - mb != 8 {
        return 1
    }

    var a: [Mixed; 2]
    if unsafe (&a[1] as usize) - unsafe (&a[0] as usize) != SIZE_OF_MIXED {
        return 2
    }

    return if (SIZE_OF_MIXED == 16 && ALIGN_OF_MIXED == 8 && ALIGN_OF_I64 == 8) => 0 else => 3
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.32.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %if sysroot-i686-linux-musl && run-i686-linux-musl %{ %kairo %s --target=i686-linux-musl -o %t.32.exe --cache-dir %t.d && %t.32.exe %}
