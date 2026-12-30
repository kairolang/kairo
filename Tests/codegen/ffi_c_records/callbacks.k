// A raw `unsafe fn` has the signature of the C function pointer, however it is
// made and wherever it is called: a function C defines, one defined here, a
// closure, a field, a parameter. In the IR, what reaches t_X has the signature
// of cb_X in inputs/callbacks.c, and so has each call c_X makes.

@layout(c)
struct F8 {
    var m0: f32
    var m1: f32
}

@layout(c)
struct K8 {
    var m0: i32 = 0
    var m1: i32 = 0
    fn K8(self) { }
}

@layout(c)
struct BO {
    var a: bool
    var b: bool
}

@layout(c)
struct I8 {
    var m0: i32
    var m1: i32
}

// t_X takes a callback; cb_X is a C function of its type; c_X calls through a pointer.
ffi "c" fn t_F8(f: unsafe fn(F8) -> F8)
ffi "c" fn cb_F8(v: F8) -> F8
fn same_F8(v: F8) -> F8 {
    return v
}

ffi "c" fn own_F8(v: F8) -> F8 {
    return v
}

ffi "c" fn c_F8(f: unsafe fn(F8) -> F8, v: F8) -> F8 {
    return f(v)
}

struct Ops_F8 { var f: unsafe fn(F8) -> F8 }
fn c_field_F8(o: *Ops_F8, v: F8) -> F8 {
    return o->f(v)
}

ffi "c" fn t_K8(f: unsafe fn(K8) -> K8)
ffi "c" fn cb_K8(v: K8) -> K8
fn same_K8(v: K8) -> K8 {
    return v
}

ffi "c" fn own_K8(v: K8) -> K8 {
    return v
}

ffi "c" fn c_K8(f: unsafe fn(K8) -> K8, v: K8) -> K8 {
    return f(v)
}

struct Ops_K8 { var f: unsafe fn(K8) -> K8 }
fn c_field_K8(o: *Ops_K8, v: K8) -> K8 {
    return o->f(v)
}

ffi "c" fn t_BO(f: unsafe fn(BO) -> BO)
ffi "c" fn cb_BO(v: BO) -> BO
fn same_BO(v: BO) -> BO {
    return v
}

ffi "c" fn own_BO(v: BO) -> BO {
    return v
}

ffi "c" fn c_BO(f: unsafe fn(BO) -> BO, v: BO) -> BO {
    return f(v)
}

struct Ops_BO { var f: unsafe fn(BO) -> BO }
fn c_field_BO(o: *Ops_BO, v: BO) -> BO {
    return o->f(v)
}

ffi "c" fn t_NU(f: unsafe fn(unsafe *u8?) -> unsafe *u8?)
ffi "c" fn cb_NU(v: unsafe *u8?) -> unsafe *u8?
fn same_NU(v: unsafe *u8?) -> unsafe *u8? {
    return v
}

ffi "c" fn own_NU(v: unsafe *u8?) -> unsafe *u8? {
    return v
}

ffi "c" fn c_NU(f: unsafe fn(unsafe *u8?) -> unsafe *u8?, v: unsafe *u8?) -> unsafe *u8? {
    return f(v)
}

struct Ops_NU { var f: unsafe fn(unsafe *u8?) -> unsafe *u8? }
fn c_field_NU(o: *Ops_NU, v: unsafe *u8?) -> unsafe *u8? {
    return o->f(v)
}

ffi "c" fn t_I8(f: unsafe fn(I8) -> I8)
ffi "c" fn cb_I8(v: I8) -> I8
fn same_I8(v: I8) -> I8 {
    return v
}

ffi "c" fn own_I8(v: I8) -> I8 {
    return v
}

ffi "c" fn c_I8(f: unsafe fn(I8) -> I8, v: I8) -> I8 {
    return f(v)
}

struct Ops_I8 { var f: unsafe fn(I8) -> I8 }
fn c_field_I8(o: *Ops_I8, v: I8) -> I8 {
    return o->f(v)
}

// Every way to a raw pointer: a C function, a Kairo definition with the C name, a named function, a closure.
pub fn hand_over() {
    t_F8(cb_F8)
    t_F8(own_F8)
    t_F8(same_F8)
    t_F8(fn(v: F8) -> F8 { return v })
    t_K8(cb_K8)
    t_K8(own_K8)
    t_K8(same_K8)
    t_K8(fn(v: K8) -> K8 { return v })
    t_BO(cb_BO)
    t_BO(own_BO)
    t_BO(same_BO)
    t_BO(fn(v: BO) -> BO { return v })
    t_NU(cb_NU)
    t_NU(own_NU)
    t_NU(same_NU)
    t_NU(fn(v: unsafe *u8?) -> unsafe *u8? { return v })
    t_I8(cb_I8)
    t_I8(own_I8)
    t_I8(same_I8)
    t_I8(fn(v: I8) -> I8 { return v })
}

// A raw pointer as a `fn` value, a field, and null.
pub fn hold_F8(p: unsafe fn(F8) -> F8, v: F8) -> F8 {
    var q: fn(F8) -> F8 = p
    var o               = Ops_F8 { f: own_F8 }
    return c_field_F8(&o, q(c_F8(same_F8, v)))
}

pub fn hold_K8(p: unsafe fn(K8) -> K8, v: K8) -> K8 {
    var q: fn(K8) -> K8 = p
    var o               = Ops_K8 { f: own_K8 }
    return c_field_K8(&o, q(c_K8(same_K8, v)))
}

pub fn hold_BO(p: unsafe fn(BO) -> BO, v: BO) -> BO {
    var q: fn(BO) -> BO = p
    var o               = Ops_BO { f: own_BO }
    return c_field_BO(&o, q(c_BO(same_BO, v)))
}

pub fn hold_NU(p: unsafe fn(unsafe *u8?) -> unsafe *u8?, v: unsafe *u8?) -> unsafe *u8? {
    var q: fn(unsafe *u8?) -> unsafe *u8? = p
    var o                                 = Ops_NU { f: own_NU }
    return c_field_NU(&o, q(c_NU(same_NU, v)))
}

pub fn hold_I8(p: unsafe fn(I8) -> I8, v: I8) -> I8 {
    var q: fn(I8) -> I8 = p
    var o               = Ops_I8 { f: own_I8 }
    return c_field_I8(&o, q(c_I8(same_I8, v)))
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-windows-msvc || sysroot-x86_64-windows-msvc || sysroot-i686-windows-msvc || sysroot-x86_64-windows-gnu || sysroot-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %if sysroot-aarch64-windows-msvc %{ %kairo %s --target=aarch64-windows-msvc --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-aarch64-windows-msvc %{ %bundled_clang --target=aarch64-windows-msvc -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/callbacks.c %}
// RUN: %if sysroot-aarch64-windows-msvc %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 45 %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --target=x86_64-windows-msvc --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %bundled_clang --target=x86_64-windows-msvc -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/callbacks.c %}
// RUN: %if sysroot-x86_64-windows-msvc %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 45 %}
// RUN: %if sysroot-i686-windows-msvc %{ %kairo %s --target=i686-windows-msvc --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-i686-windows-msvc %{ %bundled_clang --target=i686-windows-msvc -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/callbacks.c %}
// RUN: %if sysroot-i686-windows-msvc %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 45 %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --target=x86_64-windows-gnu --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %bundled_clang --target=x86_64-windows-gnu -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/callbacks.c %}
// RUN: %if sysroot-x86_64-windows-gnu %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 45 %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo %s --target=x86_64-linux-gnu --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %bundled_clang --target=x86_64-linux-gnu -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/callbacks.c %}
// RUN: %if sysroot-x86_64-linux-gnu %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 45 %}
