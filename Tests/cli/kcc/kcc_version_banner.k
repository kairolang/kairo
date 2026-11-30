// kcc --version (stdout) and -v (stderr) print clang's four-line banner
// with kcc's name in it: build systems identify a clang by that text
// (CMake's ASM compiler id matches "clang version", meson looks for
// "clang"). Its number is the one -dumpversion prints and its Target the
// triple -dumpmachine prints. -v with no input is the banner alone (exit 0);
// with an input it is the banner, then the compile, without kairo's log.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d

// --version: the banner on stdout, nothing on stderr.
// RUN: %kcc --version > %t.d/ver.out 2> %t.d/ver.err
// RUN: test ! -s %t.d/ver.err
// RUN: %FileCheck %s --check-prefix=BANNER -DNUM=$(%kcc -dumpversion) -DTRIPLE=$(%kcc -dumpmachine) < %t.d/ver.out

// -v alone: the same banner on stderr, nothing on stdout, exit 0.
// RUN: %kcc -v > %t.d/v.out 2> %t.d/v.err
// RUN: test ! -s %t.d/v.out
// RUN: %FileCheck %s --check-prefix=BANNER -DNUM=$(%kcc -dumpversion) -DTRIPLE=$(%kcc -dumpmachine) < %t.d/v.err
// RUN: %kcc --verbose 2>&1 >/dev/null | %FileCheck %s --check-prefix=BANNER -DNUM=$(%kcc -dumpversion) -DTRIPLE=$(%kcc -dumpmachine)

// BANNER:      {{^}}kcc clang version [[NUM]] {{.*}}(kcc-{{[0-9]+\.[0-9]+\.[0-9]+}}
// BANNER-NEXT: {{^}}Target: [[TRIPLE]]{{$}}
// BANNER-NEXT: {{^}}Thread model: {{[a-z0-9]+$}}
// BANNER-NEXT: {{^}}InstalledDir: {{.+}}
// BANNER-NOT:  installed version

// -v with a query: the banner on stderr, the query's answer on stdout.
// RUN: %kcc -v -dumpmachine 2>/dev/null | %FileCheck %s --check-prefix=MACHINE -DTRIPLE=$(%kcc -dumpmachine)
// MACHINE: {{^}}[[TRIPLE]]{{$}}

// -v with an input: the banner, then the compile; kairo's log stays off.
// RUN: echo 'int main() { return 0; }' > %t.d/a.cc
// RUN: rm -f %t.d/a.exe
// RUN: %kcc -v %t.d/a.cc -o %t.d/a.exe 2> %t.d/vin.err
// RUN: %t.d/a.exe
// RUN: %FileCheck %s --check-prefix=VIN < %t.d/vin.err
// VIN:      {{^}}kcc clang version
// VIN-NEXT: {{^}}Target:
// VIN-NOT:  [INFO
