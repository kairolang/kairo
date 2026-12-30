// A static link against the glibc 2.31 root a release ships. That root holds
// Ubuntu's real archives, and its libm.a is glibc's GNU ld script naming
// /usr/lib/x86_64-linux-gnu/libm-2.31.a and libmvec.a, host paths lld looks
// for inside the root and does not find. Scripts/release.py package copies a
// root into a release with copy_root, which makes those operands the bare
// names of the archives beside the script; a static program that uses libm
// then links against the copy and runs.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, bundled-sysroot, sysroot-x86_64-linux-gnu, host-linux, host-x86_64, shell
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 -c "import sys; sys.path.insert(0, sys.argv[1]); from release import package as p; from pathlib import Path; p.copy_root(Path(sys.argv[2]), Path(sys.argv[3]))" %S/../../../Scripts "$(dirname %kairo_bin)/../sysroot/x86_64-linux-gnu-glibc2.31" %t/root
// RUN: grep GROUP %t/root/lib/libm.a | %FileCheck %s --check-prefix=SCRIPT
// SCRIPT: GROUP ( libm-2.31.a libmvec.a )
// RUN: printf '#include <math.h>\n#include <stdio.h>\nint main(int c, char **v) { (void)v; printf("%%%%.1f\\n", sqrt((double)c + 3)); return 0; }\n' > %t/m.c
// RUN: rm -f %t.exe
// RUN: %kcc --target=x86_64-linux-gnu --sysroot=%t/root -Xkairo --sysroot-exact -static %t/m.c -lm -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 2.0
