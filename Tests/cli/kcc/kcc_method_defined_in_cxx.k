// A non-virtual method declared in Kairo with no body is defined by C++ code
// (inputs/method_in_cxx: w.k declares `Widget::twice` and `Widget::add`,
// impl.cpp defines them out of line). A Kairo method is noexcept, so the C++
// definition is too: without it the backend reports a missing exception
// specification (CL001E). main.k calls both and reads the field they use.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kairo %S/inputs/method_in_cxx/main.k %S/inputs/method_in_cxx/w.k %S/inputs/method_in_cxx/impl.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK: 14 7
