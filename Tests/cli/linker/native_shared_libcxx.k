// --native links the bundled libc++ archives by path, unless a shared library
// on the link loads libc++.so.1: then the executable takes the shared libc++
// too, since a second copy in one process fails before main. A library that
// loads no libc++ leaves the archives.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-glibc, clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c -shared -nostdlib -fuse-ld=lld -Wl,-soname,libc++.so.1 -x c /dev/null -o %t.d/libc++.so.1
// RUN: %clang_c -shared -nostdlib -fuse-ld=lld -x c /dev/null -x none -Wl,--no-as-needed %t.d/libc++.so.1 -o %t.d/libuses.so
// RUN: %clang_c -shared -nostdlib -fuse-ld=lld -x c /dev/null -o %t.d/libplain.so

// RUN: %kairo %s --native %t.d/libuses.so --print-ld-args | %FileCheck %s --check-prefix=SHARED
// RUN: %kairo %s --native -L %t.d -l uses --print-ld-args | %FileCheck %s --check-prefix=SHARED
// SHARED-NOT: libc++.a
// SHARED:     -lc++ -lc++abi
// SHARED-NOT: libc++.a

// RUN: %kairo %s --native %t.d/libplain.so --print-ld-args | %FileCheck %s --check-prefix=ARCHIVE
// ARCHIVE:     /lib/libc++.a {{[^ ]*}}/lib/libc++abi.a
// ARCHIVE-NOT: -lc++
