// A by-value parameter of an imported C++ class that is copyable and not
// trivially copyable follows the same rule as a Kairo one: a private
// function whose body only reads it takes `const Bag&`, one that mutates
// it keeps its copy, and an exported one keeps the written by-value form.
// Every read-only parameter is warned.

ffi "c++" import "bag.h"

fn priv_read(b: Bag) -> i32 { return b.size() }

fn priv_write(b: Bag) -> i32 { b.n = 3; return b.n }

pub fn pub_read(b: Bag) -> i32 { return b.size() }

fn main() -> i32 {
    var b = Bag()
    b.n = 5
    return priv_read(b) + priv_write(b) + pub_read(b)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --cxx-include %S/inputs/cxx_bag --print-ir --emit-scope=inputs -w 2>/dev/null | %FileCheck %s --check-prefix=IR
// IR-DAG: priv_read(const{{.*}}Bag & b)
// IR-DAG: priv_write({{[^&]*}}Bag b)
// IR-DAG: pub_read({{[^&]*}}Bag b)
// RUN: { %kairo %s --cxx-include %S/inputs/cxx_bag --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=WARN --implicit-check-not="warning [" --implicit-check-not="error ["
// WARN: :9:14: warning [SC224W]: parameter 'b' is never mutated; declare it 'const'
// WARN: :13:17: warning [SC224W]: parameter 'b' is never mutated; declare it 'const'
// RUN: rm -f %t.exe
// RUN: %kairo %s --cxx-include %S/inputs/cxx_bag -o %t.exe -w
// RUN: %t.exe; test $? -eq 13
