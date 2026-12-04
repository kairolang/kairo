// A plain local read by one operand and written by name in a later one is
// bound before the writer runs: a call's arguments, a binary operator's
// operands and a method's arguments are otherwise left in an order the
// backend may pick, and a right-to-left target would read the new value.
// The run checks the values; the tree check pins that the read is bound.
import std::io

class Ctr {
    pub var v: i32 = 1
    fn Ctr(self) { }
    pub fn bump(self) -> i32 {
        self.v = 5
        return 2
    }
}

fn h(a: i32, b: i32) -> i32 {
    return a * 10 + b
}

fn pos_call() -> i32 {
    var x = 1
    return h(x, ({ x = 5; 2; }))
}

fn binary() -> i32 {
    var y = 1
    return y * 10 + ({ y = 5; 2; })
}

fn receiver() -> i32 {
    var c = Ctr()
    return h(c.v, c.bump())
}

fn untouched() -> i32 {
    var z = 1
    return h(z, ({ var q = 5; q; }))
}

fn main() -> i32 {
    io::println(f"{pos_call()} {binary()} {receiver()} {untouched()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// Anchored on this file's section, the last. `untouched`'s operand writes
// only a local of its own, so `z` stays where it is.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR: CODEGEN C++: {{.*}}operand_written_local.k
// IR-LABEL: pos_call() noexcept {
// IR: __kairo_ord{{[0-9]+}} = {{.*}}x;
// IR-LABEL: binary() noexcept {
// IR: __kairo_ord{{[0-9]+}} = {{.*}}y{{.*}};
// IR-LABEL: receiver() noexcept {
// IR: __kairo_ord{{[0-9]+}} = c.v;
// IR-LABEL: untouched() noexcept {
// IR-NOT: __kairo_ord
// IR: int main() noexcept

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 12 12 12 15
