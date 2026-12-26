// Where C++ and C pass every record alike, a function of either and a pointer to
// one keep the record's own type, and a call is the plain call of the symbol.

struct Pair {
    var a: i32
    var b: i32

    fn Pair(self, a: i32, b: i32) {
        self.a = a
        self.b = b
    }
}

ffi "c" fn c_pair(a: i32) -> Pair
ffi "c" fn c_call(f: unsafe fn(i32) -> Pair)
ffi "c" fn k_pair(a: i32) -> Pair {
    return Pair(a, a + 1)
}

fn main() {
    var f: unsafe fn(i32) -> Pair = c_pair
    c_call(k_pair)
    c_call(f)
    f(c_pair(1).a)
}

// CHECK: "k_pair"
// MSVC: "__kairo_c"

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-cg -A C890W -c -o %t.o --target=x86_64-linux-musl | %FileCheck %s --implicit-check-not='__kairo_c"' --implicit-check-not=__kairo_cagg --implicit-check-not=__kairo_chva --implicit-check-not=__kairo_cfn --implicit-check-not=__kairo_ccast
// RUN: %if sysroot-aarch64-windows-gnu %{ %kairo %s --print-cg -A C890W -c -o %t.g.o --target=aarch64-windows-gnu | %FileCheck %s --implicit-check-not='__kairo_c"' --implicit-check-not=__kairo_cagg --implicit-check-not=__kairo_chva --implicit-check-not=__kairo_cfn --implicit-check-not=__kairo_ccast %}
// RUN: %if sysroot-aarch64-windows-msvc %{ %kairo %s --print-cg -A C890W -c -o %t.m.o --target=aarch64-windows-msvc | %FileCheck %s --check-prefix=MSVC %}
