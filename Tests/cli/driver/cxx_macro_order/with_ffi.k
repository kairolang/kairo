// The same order rule in a file with an ffi import: its header set's
// preprocessor answers `defined!`, and the header reads the macro's value.
// A later --cxx-define of a defined name replaces its value, with clang's
// redefinition warning.
ffi "c" import "order.h"

eval if defined!(KAIRO_ORDER_X) {
    fn flag() -> i32 {
        return 1
    }
} else {
    fn flag() -> i32 {
        return 2
    }
}

fn main() -> i32 {
    return flag() * 10 + kairo_order_value()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.e %t.f %t1.exe %t2.exe %t3.exe
// RUN: %kairo %s -I %S --cxx-undefine KAIRO_ORDER_X --cxx-define KAIRO_ORDER_X -o %t1.exe --cache-dir %t.d
// RUN: %t1.exe; test $? -eq 11
// RUN: %kairo %s -I %S --cxx-define KAIRO_ORDER_X --cxx-undefine KAIRO_ORDER_X -o %t2.exe --cache-dir %t.e
// RUN: %t2.exe; test $? -eq 20
// RUN: %kairo %s -I %S --cxx-define KAIRO_ORDER_X=1 --cxx-define KAIRO_ORDER_X=2 -o %t3.exe --cache-dir %t.f 2>&1 | %FileCheck %s --check-prefix=REDEF
// RUN: %t3.exe; test $? -eq 12
// REDEF: warning [C562W]: <command line>:{{[0-9]+}}:9: 'KAIRO_ORDER_X' macro redefined
