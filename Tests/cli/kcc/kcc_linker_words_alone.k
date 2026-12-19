// clang counts -Wl and -Xlinker words as linker inputs: a line of only
// those runs the link with just them, and lld answers --version with its
// banner on stdout (exit 0). meson finds a compiler's linker this way
// (`cc -Wl,--version`, LLD on the first line), so kcc does the same with
// the target's linker. -Wl,-v prints the banner too, then links, and the
// link of nothing has no main. A line with no input and no linker word is
// still "no input files".

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d

// -Wl,--version: the linker's one-line banner on stdout, nothing on stderr.
// RUN: cd %t.d && %kcc -Wl,--version > ver.out 2> ver.err
// RUN: test ! -s %t.d/ver.err
// RUN: test "$(wc -l < %t.d/ver.out)" -eq 1
// RUN: %FileCheck %s --check-prefix=LLD < %t.d/ver.out
// ld64.lld's banner has no "(compatible with GNU linkers)".
// LLD: {{^}}LLD {{[0-9]+\.[0-9]+\.[0-9]+}} {{.*}}{{$}}

// The other spellings of the same line.
// RUN: cd %t.d && %kcc -Xlinker --version 2>&1 | %FileCheck %s --check-prefix=LLD
// RUN: cd %t.d && %kcc -fuse-ld=lld -Wl,--version 2>&1 | %FileCheck %s --check-prefix=LLD
// RUN: cd %t.d && %kcc -Wl,--version -o %t.d/never 2>&1 | %FileCheck %s --check-prefix=LLD
// RUN: test ! -e %t.d/never

// -v with it: kcc's banner on stderr, then the link.
// RUN: cd %t.d && %kcc -v -Wl,--version > v.out 2> v.err
// RUN: %FileCheck %s --check-prefix=LLD < %t.d/v.out
// RUN: %FileCheck %s --check-prefix=BANNER < %t.d/v.err
// BANNER: {{^}}kcc-clang version

// -Wl,-v: the banner, then a link with no main, as under clang.
// RUN: cd %t.d && not %kcc -Wl,-v > lv.out 2> lv.err
// ld.lld prints the -v banner on stdout, ld64.lld on stderr: read both.
// RUN: cat %t.d/lv.out %t.d/lv.err | %FileCheck %s --check-prefix=LLD
// RUN: %FileCheck %s --check-prefix=NOMAIN < %t.d/lv.err
// The MinGW runtime's entry asks for WinMain, ld64.lld's symbols have a leading underscore.
// NOMAIN: undefined symbol: {{_?(main|WinMain)}}

// Nothing at all: still no input files.
// RUN: cd %t.d && not %kcc > none.out 2> none.err
// RUN: test ! -s %t.d/none.out
// RUN: %FileCheck %s --check-prefix=NONE < %t.d/none.err
// NONE: error [U028E]: no input files
