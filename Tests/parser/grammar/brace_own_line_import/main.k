// The '{' of a body may stand below its head in an imported file too.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: error

import shapes

fn main() -> i32
{
    return shapes::Box::size<i32>() + shapes::nested::Pair{a: 1}.a - 2
}
