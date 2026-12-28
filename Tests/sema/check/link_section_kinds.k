// One section holds one kind of thing, since the object file gives it one
// set of permissions: functions, read-only data or writable data. A second
// kind is an error at the second, with a note at the first.

@link_section(".fn_var")
fn f() -> i32 { return 1 }

@link_section(".fn_var")
var v: i32 = 1

@link_section(".const_fn")
const A: i32 = 1

@link_section(".const_fn")
fn g() -> i32 { return 1 }

@link_section(".ro_rw")
const B: i32 = 1

@link_section(".ro_rw")
var w: i32 = 1

fn at_start() -> i32 { return 3 }

// written at start, so it is writable data
@link_section(".rw_ro")
const C: i32 = at_start() + 1

@link_section(".rw_ro")
const D: i32 = 2

// destroyed at exit, so it is writable data
@link_section(".dtor_ro")
const E: string = "a"

@link_section(".dtor_ro")
const F: i32 = 3

@link_section(".generic_var")
fn <T> h(x: T) -> T { return x }

@link_section(".generic_var")
var x: i32 = 1

// one kind each: no error
@link_section(".fns")
fn one() -> i32 { return 1 }

@link_section(".fns")
fn <T> two(y: T) -> T { return y }

@link_section(".vars")
var y: i32 = 1

@link_section(".vars")
var z: i32 = at_start()

@link_section(".vars")
const G: i32 = at_start()

@link_section(".consts")
const H: i32 = 1

@link_section(".consts")
const I: i32 = H * 2

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --target=x86_64-linux-musl --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: link_section_kinds.k:8:1: error [SC144E]: section '.fn_var' cannot hold both a function and a variable; give one of them a section of its own
// CHECK-DAG: link_section_kinds.k:14:1: error [SC144E]: section '.const_fn' cannot hold both a function and a variable
// CHECK-DAG: link_section_kinds.k:20:1: error [SC144E]: section '.ro_rw' cannot hold both read-only and writable data
// CHECK-DAG: link_section_kinds.k:29:1: error [SC144E]: section '.rw_ro' cannot hold both read-only and writable data
// CHECK-DAG: link_section_kinds.k:36:1: error [SC144E]: section '.dtor_ro' cannot hold both read-only and writable data
// CHECK-DAG: link_section_kinds.k:42:1: error [SC144E]: section '.generic_var' cannot hold both a function and a variable
