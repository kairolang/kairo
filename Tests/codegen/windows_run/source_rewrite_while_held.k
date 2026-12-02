// The compiler's Win32 source reader (Compiler/Native/Win32.cpp, behind
// MMapRegion) leaves no handle or view of the file it read: while its bytes
// are held, the file can be rewritten in place and deleted, as an editor
// saving a file a long compile or the language server has read does, and as
// --incr-replay does between steps. The held bytes keep the old text.

ffi "c++" import "Native/Win32.hh"
ffi "c" import "stdio.h"

fn main() -> i32 {
    var unsafe *f = fopen("src.k", "wb")
    if f == &null {
        printf("setup failed\n")
        return 1
    }

    fputs("old text", f)
    fclose(f)

    var data: unsafe *u8 = &null
    var size: usize      = 0
    if !kairo::win32::read_file("src.k", 5, unsafe &data, unsafe &size) {
        printf("read failed\n")
        return 1
    }

    printf("read %d\n", size as i32)

    var unsafe *g = fopen("src.k", "wb")
    if g == &null {
        printf("rewrite failed\n")
        return 1
    }

    fputs("new", g)
    if fclose(g) != 0 {
        printf("rewrite failed\n")
        return 1
    }

    printf("rewrite ok\n")

    var unsafe *r = fopen("src.k", "rb")
    var        c  = fgetc(r)
    fclose(r)
    printf("disk %c\n", c)

    if remove("src.k") != 0 {
        printf("remove failed\n")
        return 1
    }

    printf("remove ok\n")
    printf(
        "held %c%c%c\n",
        unsafe data[0] as i32,
        unsafe data[1] as i32,
        unsafe data[2] as i32,
    )

    kairo::win32::free_file(data)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d %t.exe && mkdir -p %t.d/run
// RUN: %kairo %s %S/../../../Compiler/Native/Win32.cpp --cxx-include %S/../../../Compiler --target=x86_64-windows-gnu -o %t.exe --cache-dir %t.d
// RUN: cd %t.d/run && %wine %t.exe | %FileCheck %s --match-full-lines
// CHECK: read 8
// CHECK-NEXT: rewrite ok
// CHECK-NEXT: disk n
// CHECK-NEXT: remove ok
// CHECK-NEXT: held old
