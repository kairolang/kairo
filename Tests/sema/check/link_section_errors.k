// `@link_section("name")` stands on a free function with a body or on a
// variable at file or module scope that is not 'thread' or 'eval', and names
// the section with one plain string literal of printable characters. Every
// other use is an error.

@link_section(".ok_var")
var good_var: i32 = 1

@link_section(".ok_fn")
fn good_fn() -> i32 { return 1 }

@link_section
var bare: i32 = 1

@link_section(1)
var number: i32 = 1

@link_section("")
var empty: i32 = 1

@link_section("a\"b")
var quoted: i32 = 1

@link_section(".a", ".b")
var two: i32 = 1

@link_section(".t")
thread per_thread: i32 = 1

class Holder {
    @link_section(".t")
    var field: i32 = 1

    @link_section(".t")
    fn method(self) -> i32 { return 1 }
}

fn body() -> i32 {
    @link_section(".t")
    var local: i32 = 1
    return local
}

@link_section(".ok_generic")
fn <T> generic(x: T) -> T { return x }

fn main() -> i32 {
    return good_fn() + good_var - 2
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --target=x86_64-linux-musl --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: link_section_errors.k:12:1: error [SC144E]: '@link_section' takes one plain string literal, the section, of printable characters with no '"' or '\': '@link_section(".mydata")'
// CHECK-DAG: link_section_errors.k:15:15: error [SC144E]: '@link_section' takes one plain string literal, the section, of printable characters with no '"' or '\': '@link_section(".mydata")'
// CHECK-DAG: link_section_errors.k:18:15: error [SC144E]: '@link_section' takes one plain string literal, the section, of printable characters with no '"' or '\': '@link_section(".mydata")'
// CHECK-DAG: link_section_errors.k:21:15: error [SC144E]: '@link_section' takes one plain string literal, the section, of printable characters with no '"' or '\': '@link_section(".mydata")'
// CHECK-DAG: link_section_errors.k:24:15: error [SC144E]: '@link_section' takes one plain string literal, the section, of printable characters with no '"' or '\': '@link_section(".mydata")'
// CHECK-DAG: link_section_errors.k:27:1: error [SC143E]: '@link_section' applies only to a free function or a variable at file or module scope that is not 'thread' or 'eval'
// CHECK-DAG: link_section_errors.k:31:5: error [SC143E]: '@link_section' applies only to a free function or a variable at file or module scope
// CHECK-DAG: link_section_errors.k:34:5: error [SC143E]: '@link_section' applies only to a free function; to place a method, place a free function that calls it
// CHECK-DAG: link_section_errors.k:39:5: error [SC143E]: '@link_section' applies only to a free function or a variable at file or module scope
