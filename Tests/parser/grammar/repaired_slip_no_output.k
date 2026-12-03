// A compile whose syntax errors were all repaired exactly still fails: Sema's
// errors are reported in the same run, and no object file is written.
// RUN: rm -f %t.o
// RUN: { not %kairo %s -c -o %t.o --cache-dir %t.d 2>&1; } | %FileCheck %s
// RUN: test ! -e %t.o

fn <..T> count(...xs: T) -> usize {
    return 0
}

fn main() -> i32 {
    var s: i32 = "text"
    return count(1, 2) as i32
}

// --- lit wiring -----------------------------------------------------------
// CHECK: repaired_slip_no_output.k:7:5: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_no_output.k":{7:5-7:7}:"..."
// CHECK-NEXT: repaired_slip_no_output.k:12:18: error [SC028E]: cannot convert 'string' to 'i32'
// CHECK-NOT: {{error|warning}}
