// An exported function that takes a C header's callback typedef takes it from
// C++ as the plain `int (*)(int)`, in its type and in its symbol.

ffi "c" import "c_callback_field_call.h"

pub fn install_k(h: field_op) -> i32 {
    return unsafe h(3)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S && %kcc c_callback_host.cc -o %t.d/app
// RUN: %t.d/app; test $? -eq 4
