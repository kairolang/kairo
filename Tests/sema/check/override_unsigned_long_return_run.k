// An override's return is the C++ type of the method it overrides, also where
// that type has two names: `unsigned long` is a `u64` where it has 64 bits.

ffi "c++" import "override_unsigned_long_return.h"

import std::io::println

class Fixed derives Meter {
    pub override fn count(self, x: f64) -> u64 {
        return 3
    }
}

class Held derives MeterOf<f64> {
    pub override fn count(self, x: f64) -> u64 {
        return 5
    }
}

fn main() {
    var fixed = Fixed()
    var held  = Held()
    println(f"{ask(unsafe &fixed)} {ask_of(unsafe &held)}")
    // CHECK: {{^}}3 5{{$}}
}

// --- lit wiring -----------------------------------------------------------
// On macOS the C++ type of `u64` is `unsigned long long`: clang refuses the
// return of the override.
// XFAIL: host-darwin
// UNSUPPORTED: host-windows
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
