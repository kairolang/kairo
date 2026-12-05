// The compiler's per-file helpers (the bounds check of a fixed-array index)
// sit on line 0 of the debug info. A lexical block there has no column
// either: the IR verifier rejects a block with a column and no line. The
// blocks of the user's own code keep their line and column. At -O0 and -O2.

fn pick(const xs: [i32; 4], i: usize) -> i32 {
    var r = 0
    if i > 1 {
        r = xs[i]
    }

    return r
}

fn main() -> i32 {
    return pick([1, 2, 3, 4], 2) - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -g -O0 --emit llvm-ir --emit-scope=inputs -o %t.d/o0.ll --cache-dir %t.d/c
// RUN: %FileCheck %s --check-prefix=NOCOL < %t.d/o0.ll
// RUN: %FileCheck %s --check-prefix=HELPER < %t.d/o0.ll
// RUN: %FileCheck %s --check-prefix=OWN < %t.d/o0.ll
// RUN: %kairo %s -g -O2 --emit llvm-ir --emit-scope=inputs -o %t.d/o2.ll --cache-dir %t.d/c
// RUN: %FileCheck %s --check-prefix=NOCOL < %t.d/o2.ll
//
// A block with line 0 prints without its line field.
// NOCOL:     !DICompileUnit(
// NOCOL-NOT: !DILexicalBlock(scope: !{{[0-9]+}}, file: !{{[0-9]+}}, column:
//
// HELPER: !DILexicalBlock(scope: !{{[0-9]+}}, file: !{{[0-9]+}})
//
// OWN: !DILexicalBlock(scope: !{{[0-9]+}}, file: !{{[0-9]+}}, line: 8, column: {{[1-9][0-9]*}})
