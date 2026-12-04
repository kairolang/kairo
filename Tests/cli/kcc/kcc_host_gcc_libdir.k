// The default Linux link searches the host's system library dirs after the
// sysroot, and last the newest GCC install dir (<root>/usr/lib/gcc/<triple>/<v>).
// Debian and Ubuntu keep only libatomic.so.1 in the multiarch dir; the
// unversioned libatomic.so that -latomic needs is the GCC dir's dev symlink.
// KAIRO_HOST_ROOT stands up that layout in place of the machine's own /.
//
// deb:  multiarch libatomic.so.1, plus gcc/x86_64-linux-gnu/12 with the
//       libatomic.so symlink: -latomic links, the program runs.
// bare: libatomic1 without the GCC dev files: -latomic is L002E.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-glibc, host-x86_64
// RUN: rm -rf %t && mkdir -p %t/deb/usr/lib/x86_64-linux-gnu %t/deb/usr/lib/gcc/x86_64-linux-gnu/12 %t/bare/usr/lib/x86_64-linux-gnu
// RUN: printf 'int fake_atomic_marker(void) { return 3; }\n' > %t/at.c
// RUN: printf 'int fake_atomic_marker(void);\nint main(void) { return fake_atomic_marker() == 3 ? 0 : 1; }\n' > %t/main.c
// RUN: %kcc -shared -fPIC %t/at.c -Wl,-soname,libatomic.so.1 -o %t/deb/usr/lib/x86_64-linux-gnu/libatomic.so.1
// RUN: cp %t/deb/usr/lib/x86_64-linux-gnu/libatomic.so.1 %t/bare/usr/lib/x86_64-linux-gnu/
// RUN: touch %t/deb/usr/lib/gcc/x86_64-linux-gnu/12/crtbegin.o
// RUN: ln -s ../../../x86_64-linux-gnu/libatomic.so.1 %t/deb/usr/lib/gcc/x86_64-linux-gnu/12/libatomic.so

// RUN: env KAIRO_HOST_ROOT=%t/deb %kairo %s --print-dirs | %FileCheck %s --check-prefix=DIRS -DT=%t
// DIRS:      host library search (after the sysroot):
// DIRS-NEXT:   [[T]]/deb/usr/lib/x86_64-linux-gnu
// DIRS-NEXT:   [[T]]/deb/usr/lib
// DIRS-NEXT:   [[T]]/deb/usr/lib/gcc/x86_64-linux-gnu/12

// RUN: rm -f %t/a.out
// RUN: env KAIRO_HOST_ROOT=%t/deb %kcc %t/main.c -latomic -o %t/a.out
// RUN: env LD_LIBRARY_PATH=%t/deb/usr/lib/x86_64-linux-gnu %t/a.out

// RUN: env KAIRO_HOST_ROOT=%t/bare %kairo %s --print-dirs | %FileCheck %s --check-prefix=BAREDIRS -DT=%t
// BAREDIRS:      host library search (after the sysroot):
// BAREDIRS-NEXT:   [[T]]/bare/usr/lib/x86_64-linux-gnu
// BAREDIRS-NEXT:   [[T]]/bare/usr/lib
// BAREDIRS-NOT:  gcc

// RUN: rm -f %t/b.out
// RUN: { env KAIRO_HOST_ROOT=%t/bare %kcc %t/main.c -latomic -o %t/b.out 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// BARE: error [L002E]: unable to find library -latomic
// RUN: test ! -f %t/b.out
