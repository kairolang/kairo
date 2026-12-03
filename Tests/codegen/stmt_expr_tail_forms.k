// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// RUN: %t.exe | %FileCheck %s
// A statement expression's value is its last expression, whatever form that
// expression takes: a postfix increment or decrement is the old value, a
// prefix one and a compound assignment the new value, on a local and on a
// field, with and without parentheses. A block that is a whole statement
// runs its last expression for effect only, and the build warns about
// nothing.
// BUILD-NOT: warning
import std::io::println

struct Box { var n: i32 }

fn post_local() -> i32 {
    var i = 3
    var m = ({ var k = 1; i++; })
    return m * 10 + i
}

fn post_dec_paren() -> i32 {
    var i = 3
    var m = ({ var k = 1; (i--); })
    return m * 10 + i
}

fn pre_local() -> i32 {
    var i = 3
    var m = ({ var k = 1; ++i; })
    return m * 10 + i
}

fn compound_local() -> i32 {
    var i = 3
    var m = ({ var k = 2; i += k; })
    return m * 10 + i
}

fn post_field() -> i32 {
    var b = Box { n: 3 }
    var m = ({ var k = 1; b.n++; })
    return m * 10 + b.n
}

fn compound_field() -> i32 {
    var b = Box { n: 3 }
    var m = ({ var k = 2; (b.n *= k); })
    return m * 10 + b.n
}

fn statement_block() -> i32 {
    var i = 3
    ({ var k = 1; i++; })
    return i
}

fn main() -> i32 {
    println(f"post local {post_local()}")
    println(f"post dec paren {post_dec_paren()}")
    println(f"pre local {pre_local()}")
    println(f"compound local {compound_local()}")
    println(f"post field {post_field()}")
    println(f"compound field {compound_field()}")
    println(f"statement block {statement_block()}")
    return 0
}

// CHECK: post local 34
// CHECK-NEXT: post dec paren 32
// CHECK-NEXT: pre local 44
// CHECK-NEXT: compound local 55
// CHECK-NEXT: post field 34
// CHECK-NEXT: compound field 66
// CHECK-NEXT: statement block 4
