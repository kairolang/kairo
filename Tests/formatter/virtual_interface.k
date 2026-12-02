// RUN: %kfmt --stdout %s > %t.k
// RUN: diff -u %S/expected/virtual_interface.k %t.k
// RUN: %kfmt --check %S/expected/virtual_interface.k
// RUN: %kairo --type-check-only %t.k
//
// A `virtual interface` with no visibility before it: the declaration
// starts at `virtual`, which stays on the line of `interface`, and the
// output parses and type-checks.

virtual interface Shape {
    fn area(self) -> f64;
}

pub virtual interface Named {
    fn id(self) -> i32
}

module Geo {
    virtual interface Solid {
        fn volume(self) -> f64;
    }
}
