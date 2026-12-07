// kcc (Compiler/Driver/Kcc.k) takes a clang command line and runs it
// through kairo's CompilerInstance: clang options kairo has a flag for
// become that flag, the rest reach the C/C++ compiles verbatim, and
// -Xkairo passes one kairo word through.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d

// kcc answers --version itself.
// RUN: %kcc --version | %FileCheck %s --check-prefix=VERSION
// VERSION: kcc-clang version

// C++ defaults to C++23; -std= reaches clang as given.
// RUN: %kcc -O2 -Wall %S/inputs/std23.cc -o %t.d/std23
// RUN: %t.d/std23; test $? -eq 7
// RUN: %kcc -std=c++17 %S/inputs/std17.cc -o %t.d/std17
// RUN: %t.d/std17

// A .cc that includes a .k, the .k named nowhere: built and linked. -D
// becomes kairo's --cxx-define. 3 + 2. -I names geo.k's dir as a search dir,
// so it is module `geo` (the namespace main.cc calls), not the
// `inputs::geo` it is from lit's cwd: an included .k is a module too.
// RUN: %kcc -DVAL=3 -I %S/inputs %S/inputs/main.cc -o %t.d/app -Xkairo --cache-dir=%t.d/o1
// RUN: %t.d/app; test $? -eq 5

// The include needs C++20 at least: an explicit lower -std= is refused at
// the include.
// RUN: { %kcc -std=c++17 -DVAL=3 -c %S/inputs/main.cc -o %t.d/m17.o -Xkairo --cache-dir=%t.d/o2 2>&1 || true; } | %FileCheck %s --check-prefix=FLOOR
// FLOOR: main.cc:1:10: error [CL001E]: cannot include '{{.*}}geo.k': including a Kairo file needs C++20 or later

// -Xkairo hands kairo a word of its own.
// RUN: %kcc -Xkairo --verbose %S/inputs/std23.cc -o %t.d/v 2>&1 | %FileCheck %s --check-prefix=XKAIRO
// XKAIRO: compilation:

// -emit-llvm modifies -S / -c, as in clang: IR text, or bitcode.
// RUN: %kcc -S -emit-llvm %S/inputs/std23.cc -o %t.d/s.ll
// RUN: grep -q 'define .*@main' %t.d/s.ll
// RUN: %kcc -c -emit-llvm %S/inputs/std23.cc -o %t.d/s.bc
// Raw bitcode starts 'BC'; a Darwin target's sits in the wrapper whose
// magic is 0x0B17C0DE, stored little-endian.
// RUN: python3 -c "import sys; d=open(sys.argv[1],'rb').read(4); sys.exit(not (d[:2]==b'BC' or d==bytes.fromhex('dec0170b')))" %t.d/s.bc
// RUN: { %kcc -emit-llvm %S/inputs/std23.cc 2>&1 || true; } | %FileCheck %s --check-prefix=EMITLLVM
// EMITLLVM: kcc: error: -emit-llvm needs -S or -c

// Link-time clang words reach kairo's link, not just the C/C++ compiles.
// RUN: %kcc -s %S/inputs/std23.cc -o %t.d/stripped
// RUN: %t.d/stripped; test $? -eq 7

// -### prints the jobs and runs none: the Kairo backend's cc1, each C/C++
// input's, then the link with the Kairo library linked lazily. A .k that
// shares the .cc's stem writes <stem>.k.o.
// RUN: %kcc -### %S/inputs/std23.cc %S/inputs/geo.k -o %t.d/never 2>&1 | %FileCheck %s --check-prefix=HASH
// RUN: test ! -e %t.d/never
// HASH: clang -cc1
// HASH: clang -cc1 {{.*}}std23.cc
// A MinGW link has no --start-lib: its lazy objects are an archive made at link time.
// HASH: {{ld(64)?\.lld}} {{.*}} std23.o geo.o
// RUN: %if !host-windows %{ %kcc -### %S/inputs/std23.cc %S/inputs/geo.k -o %t.d/never 2>&1 | %FileCheck %s --check-prefix=LAZY %}
// LAZY: {{ld(64)?\.lld}} {{.*}} std23.o geo.o --start-lib '<kairo-library>/*.o' --end-lib
