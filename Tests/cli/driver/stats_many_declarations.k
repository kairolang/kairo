// A scope's declarations are listed 8 to a slab, so a scope of a few costs
// little, and one of thousands still finds its last. --print-stats shows the
// arenas of the largest file: 4000 structs of one field each hold a list each.
//
// The inputs are generated: this file only drives them.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: python3 -c "print('import std::io::println\n\nclass Many {\n' + ''.join('    fn m%d(self, a: i32) -> i32 { return a + %d }\n' % (i, i) for i in range(2000)) + '}\n\nfn main() -> i32 {\n    var many = Many()\n    println(f\"{many.m0(1)} {many.m1023(1)} {many.m1999(1)}\")\n    return 0\n}')" > %t.many.k
// RUN: %kairo %t.many.k -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=LAST --match-full-lines
// LAST: 1 1024 2000

// RUN: python3 -c "print('\n'.join('struct S%d { var a: i32 }' % i for i in range(4000)) + '\nfn main() -> i32 {\n    return 0\n}')" > %t.few.k
// RUN: %kairo %t.few.k --type-check-only --print-stats 2>&1 | %FileCheck %s --check-prefix=STATS
// STATS: [stats] mem: largest TU: {{.*}}few.k {{[0-9]|1[0-5]}} MB
