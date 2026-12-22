// A @relocatable record passed by value takes trivial_abi, except on the
// 32-bit Microsoft ABI, where leaving it out is deliberate.

@relocatable
class Relocated {
    pub var p: usize

    pub fn Relocated(self, p: usize) {
        self.p = p
    }

    @move
    pub fn Relocated(self, other: Self) {
        self.p  = other.p
        other.p = 0
    }

    pub fn op finally(self) { }
}

pub fn take(h: Relocated) -> usize {
    return h.p
}

fn main() -> i32 {
    return take(Relocated(0)) as i32
}

// Linux: the record is named right after an attribute that holds trivial_abi.
// Windows: no token of the whole dump is trivial_abi.
// LINUX: "Relocated"
// MSVC: "Relocated"

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu, sysroot-i686-windows-msvc
// RUN: %kairo %s --print-cg -c -o %t.gnu.o --target=x86_64-unknown-linux-gnu | grep -A3 '"trivial_abi"' | %FileCheck %s --check-prefix=LINUX
// RUN: %kairo %s --print-cg -c -o %t.msvc.o --target=i686-pc-windows-msvc | %FileCheck %s --check-prefix=MSVC --implicit-check-not='"trivial_abi"'
