// A `string` made in a hole is copied into the text and read by nothing after
// it, so it needs no storage that lasts to the end of the statement, alone or
// beside a temporary that does.

class D {
    var n: i32
    fn D(self, n: i32) {
        self.n = n
    }

    fn op finally(self) { }

    fn id(const self) -> i32 {
        return self.n
    }
}

fn take(const s: string) { }

fn alone(const a: string, const b: string) {
    take(f"{a} {b.copy()}")
}

fn beside(const b: string) {
    take(f"{b.copy()} {D(1).id()}")
}

fn main() -> i32 {
    alone("a", "b")
    beside("b")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s
// CHECK:      void alone({{.*}}{
// CHECK-NOT:  __kairo_u{{[lr]}}f<
// CHECK:      auto && __kairo_arg{{[0-9]+}} ={{.*}}copy(
// CHECK-NOT:  __kairo_u{{[lr]}}f<
// CHECK:      .finish()
// CHECK:      void beside({{.*}}{
// CHECK:      __kairo_urf< ::fstring_hole_string_ir::D> __k_s___kairo_held{{[0-9]+}};
// CHECK:      ::fstring_hole_string_ir::take(
// CHECK:      auto && __kairo_arg{{[0-9]+}} ={{.*}}copy(
// CHECK:      signed int __kairo_arg{{[0-9]+}} ={{.*}}__k_s___kairo_held{{[0-9]+}}.s.v
