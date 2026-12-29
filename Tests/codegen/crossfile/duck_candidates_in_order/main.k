// RUN: cd %S && %kairo -fduck-generics main.k -c -o %t.o --print-ir-no-deps > %t.1 2>/dev/null
// RUN: cd %S && %kairo -fduck-generics main.k -c -o %t.o --print-ir-no-deps > %t.2 2>/dev/null
// RUN: cd %S && %kairo -fduck-generics main.k -c -o %t.o --print-ir-no-deps > %t.3 2>/dev/null
// RUN: cmp %t.1 %t.2
// RUN: cmp %t.1 %t.3
// RUN: %FileCheck %s --input-file=%t.1 --check-prefix=OWN
// RUN: %FileCheck %s --input-file=%t.1 --check-prefix=EXT
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo -fduck-generics main.k -o %t.exe
// RUN: %t.exe
//
// A call in a `<T: type>` body is offered every extension member of its name,
// and this file carries the bodies of all their classes. It lists them in the
// order of the source, so two runs give one text and one object

import trees::Ash

fn <T: type> rings(t: *T) -> i32 {
    return t->age()
}

fn main() -> i32 {
    var a = Ash<i32>(4)
    return rings(&a) - 102
}

// OWN: return 201;
// OWN: return 202;
// OWN: return 203;
// OWN: return 204;
// OWN: return 205;
// OWN: return 206;
// OWN: return 207;
// OWN: return 208;

// EXT: return 101;
// EXT: return 102;
// EXT: return 103;
// EXT: return 104;
// EXT: return 105;
// EXT: return 106;
// EXT: return 107;
// EXT: return 108;
