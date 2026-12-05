// meson finds a compiler's linker with two probes: `cc -Wl,--version`
// (LLD on stdout's first line), then `cc -Wl,-v`, where "ld64.lld" anywhere
// on stderr picks its Mach-O class over the generic LLVM one. kcc's link of
// linker words alone prints the linker's stderr as the linker wrote it,
// program prefix and all, then one L002E line for the failed link. A link
// with inputs still reports the linker's errors as L002E, prefix dropped.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-arm64-macosx
// RUN: rm -rf %t.d && mkdir -p %t.d

// The first probe: the banner alone on stdout.
// RUN: cd %t.d && %kcc --target=arm64-apple-macosx -Wl,--version > ver.out 2> ver.err
// RUN: test ! -s %t.d/ver.err
// RUN: %FileCheck %s --check-prefix=VER < %t.d/ver.out
// VER: {{^}}LLD {{[0-9]+\.[0-9]+\.[0-9]+}}

// The second probe: the Mach-O linker names itself on stderr.
// RUN: cd %t.d && not %kcc --target=arm64-apple-macosx -Wl,-v > v.out 2> v.err
// RUN: %FileCheck %s --check-prefix=PROBE < %t.d/v.err
// PROBE: {{^}}LLD {{[0-9]+\.[0-9]+\.[0-9]+}}
// PROBE: {{^}}ld64.lld: error: undefined symbol: main
// PROBE: error [L002E]: linker command failed with exit code 1
// PROBE-NOT: L002N

// A link with an input: the linker's error in kcc's form.
// RUN: printf 'int f(void);\nint main(void) { return f(); }\n' > %t.d/u.c
// RUN: cd %t.d && not %kcc --target=arm64-apple-macosx u.c -o u 2> u.err
// RUN: %FileCheck %s --check-prefix=REAL < %t.d/u.err
// REAL: error [L002E]: undefined symbol: {{_?}}f{{$}}
// REAL-NOT: ld64.lld:
