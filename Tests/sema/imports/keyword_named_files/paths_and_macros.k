// A path keyword reads as a name in the middle of a path
// (`wrap::thread::id()`, the `std::thread::id()` shape), inside an f-string
// hole, and as the module of a macro call: `thread::m!()` is the `m!` that
// thread.k exports, not `thread ::` followed by the local `m!()`.

import self::thread

module wrap {
    pub import self::thread
}

macro m!() { 100 }

fn main() -> i32 {
    var mid = wrap::thread::id()
    var s   = f"{thread::id()}{wrap::thread::sleep(3)}"
    var mac = thread::m!()
    return mid + (s.size() as i32) + mac + m!() - 116
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
// RUN: %t.exe
