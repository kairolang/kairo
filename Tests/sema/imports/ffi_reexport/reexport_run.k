// `pub ffi import` re-exports the header's top-level names through the
// module that writes it: a namespace, a function, a type, an enumerator and
// a variable, each reached as `pubkos::name` from a file that imports
// pubkos.k with a plain import. An aliased one re-exports its alias.
import pubkos
import aliased

fn takes(p: pubkos::KP) -> i32 { return p.x }

fn main() -> i32 {
    var p: pubkos::KP = pubkos::KP()
    p.x = 1
    var e: pubkos::KE = pubkos::KE_A
    var sum = pubkos::kos::f() + pubkos::top() + pubkos::kv + takes(p)
    sum += ((e as u32) as i32) + aliased::kh::kos::f()
    return sum - 23
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo %s -o %t.exe
// RUN: %t.exe
