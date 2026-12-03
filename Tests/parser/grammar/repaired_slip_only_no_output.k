// A compile whose only errors are exact repairs, with nothing for Sema to
// report: it still fails, and no object file is written.
// RUN: rm -f %t.o
// RUN: { not %kairo %s -c -o %t.o --cache-dir %t.d 2>&1; } | %FileCheck %s
// RUN: test ! -e %t.o

fn <T...> count(...xs: T) -> usize {
    return 0
}

fn main() -> i32 {
    return count(1, 2) as i32
}

// --- lit wiring -----------------------------------------------------------
// CHECK: repaired_slip_only_no_output.k:7:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_only_no_output.k":{7:5-7:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_only_no_output.k":{7:6-7:9}:""
// CHECK-NOT: {{error|warning}}
