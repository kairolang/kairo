// RUN: rm -f %t.o0.exe %t.o2.exe
// RUN: %kairo %s -O0 -fnonnull-safe-pointers -o %t.o0.exe
// RUN: %t.o0.exe
// RUN: %kairo %s -O2 -fnonnull-safe-pointers -o %t.o2.exe
// RUN: %t.o2.exe
//
// Under -fnonnull-safe-pointers a pointer to a volatile value states its size
// to the optimizer as every safe pointer does.

fn read(p: *volatile i32) -> i32 {
    return *p
}

fn pass(p: *volatile i32) -> *volatile i32 {
    return p
}

fn main() -> i32 {
    var v: volatile i32 = 7
    return if (read(pass(&v)) == 7) => 0 else => 1
}
