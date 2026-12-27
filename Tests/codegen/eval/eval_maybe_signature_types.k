// An `eval(maybe)` requirement may name a type no constant can have: a string,
// a class with a plain constructor or a destructor, a panic result over one, a
// generator, a C++ class like that. C++20 refuses a constexpr function with such
// a type in its signature, conformer or not. The interface's witness leaves the
// keyword off there and in a written header, which any standard may read, and
// spells every type as it is, so a C++ call deduces from it

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d

// The module's own compile, and its text as a C++ file reads it
// RUN: %kairo --cxx-std=c++20 -c %S/inputs/eval_maybe_witness/signatures.k -o %t.d/k20.o
// RUN: %kairo --cxx-std=c++23 -c %S/inputs/eval_maybe_witness/signatures.k -o %t.d/k23.o
// RUN: %kcc -std=c++20 %S/inputs/eval_maybe_witness/signatures.cpp -o %t.d/app20
// RUN: %t.d/app20
// RUN: %kcc -std=c++23 %S/inputs/eval_maybe_witness/signatures.cpp -o %t.d/app23
// RUN: %t.d/app23

// The written header, in both standards, with nothing only clang has
// RUN: cp %S/inputs/eval_maybe_witness/signatures.k %S/inputs/eval_maybe_witness/buf.hh %t.d
// RUN: %kairo --type-check-only --emit-headers %t.d/h signatures.k
// RUN: %FileCheck %s --check-prefix=HEADER --implicit-check-not="__type_pack_element<0" < %t.d/h/signatures.hh
// HEADER: struct Weighed_witness {
// HEADER: static constexpr __kairo_Self plus(
// RUN: %kcc -std=c++20 -DWRITTEN_HEADER -I %t.d/h -I %t.d -fsyntax-only %S/inputs/eval_maybe_witness/signatures.cpp
// RUN: %kcc -std=c++23 -DWRITTEN_HEADER -I %t.d/h -I %t.d -fsyntax-only %S/inputs/eval_maybe_witness/signatures.cpp
