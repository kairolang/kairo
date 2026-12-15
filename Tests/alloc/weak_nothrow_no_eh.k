// A program that iterates (generator instances are linked) must not pull
// libc++abi's exception machinery or demangler through std::nothrow: the
// runtime defines a weak std::nothrow, so libc++'s new_helpers.o is not
// extracted for it.

fn main() -> i32 {
    var m: {u64: u64}
    m.insert(1, 2)
    var s: u64 = 0
    for (k, v) in m {
        s += k + v
    }
    return (s - 3) as i32
}

// --- lit wiring ---
// REQUIRES: llvm-nm, run-x86_64-linux-musl
// RUN: rm -rf %t.d
// RUN: %kairo %s --target=x86_64-linux-musl -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %nm %t.exe > %t.nm
// RUN: { ! grep -q -e __gxx_personality_v0 -e __cxa_demangle %t.nm; }
