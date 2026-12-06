// One header re-exported by two modules, and imported by this file too, is
// one set of declarations: the three routes to `kos`, `top`, `kv`, `KE` and
// `KE_A` name one entity each, so nothing here is ambiguous.
import pubkos::*
import pubkos2::*
import pubkos
import pubkos2
ffi "c++" import "kos.hh"

fn main() -> i32 {
    var e: KE = KE_A
    var sum = kos::f() + top() + kv + ((e as u32) as i32)
    sum += pubkos::kos::f() + pubkos2::kos::f() + pubkos2::kv
    return sum - 30
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo %s -o %t.exe
// RUN: %t.exe
