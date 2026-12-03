// Stock lldb stopped in a Kairo method: the frame's variables show the
// receiver as `self` and none of the compiler's temporaries.

class Counter {
    pub var n: i32 = 0

    fn bump(self, by: i32) -> i32 {
        var next = self.n + by
        self.n = next
        return next
    }
}

fn total(xs: [i32;]) -> i32 {
    var c = Counter()
    for x in xs {
        c.bump(x)
    }

    return c.n
}

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    return total(v) - 6
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: lldb
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -g -O0 -o %t.d/exe --cache-dir %t.d/c
// RUN: %lldb -x -b -o 'breakpoint set -f debug_info_lldb_self.k -l 9' -o run -o 'frame variable' -o 'up' -o 'frame variable' %t.d/exe | %FileCheck %s
// CHECK:      stop reason = breakpoint 1.1
// CHECK:      (lldb) frame variable
// CHECK-NEXT: {{.*}}) self = 0x
// CHECK-NEXT: {{.*}}) by = 1
// CHECK-NOT:  {{\) (this|__ka|__kb) =}}
// CHECK:      (lldb) up
// CHECK:      (lldb) frame variable
// CHECK-NOT:  {{\) (this|__ka|__kb|__kairo_[a-z]+[0-9]+[a-z0-9_]*) =}}
// CHECK:      ) c = (n =
// CHECK-NOT:  {{\) (this|__ka|__kb|__kairo_[a-z]+[0-9]+[a-z0-9_]*) =}}
