// A class that leaves a field unset is built field by field, and its array
// field whose length is a value parameter is one of them: the compiler counted
// the array's elements without end.
class In { pub var on: bool }

class <T, eval N: usize> Box {
    pub var v:    T
    pub var ok:   bool
    pub var data: [i32; N]
    pub var k:    i32      = 5
}

fn main() -> i32 {
    var u: Box<In, 3>
    u.ok      = true
    u.v.on    = true
    u.data[1] = 4
    return u.data[1] + u.data[2] + u.k
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: timeout 120 %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 9
