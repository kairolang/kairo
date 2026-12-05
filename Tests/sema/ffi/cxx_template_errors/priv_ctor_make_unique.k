// A `priv` constructor is private to C++ (c-cpp-exposing, What crosses an
// include): the class befriends its file's functions, never a C++ library
// template, so make_unique cannot call it. The template's body is compiled
// only with the call, after type checking, so the error is CL002E at the
// Kairo call with a note at the `priv` constructor; --type-check-only sees
// nothing. A `pub` constructor builds and runs.

ffi "c++" import "memory"

class Hidden {
    pub var x: i32 = 0
    priv fn Hidden(self) { self.x = 1 }
}

class Open {
    pub var x: i32 = 0
    pub fn Open(self) { self.x = 3 }
}

fn main() -> i32 {
    var o = cxx::std::make_unique<Open>()
    var h = cxx::std::make_unique<Hidden>()
    return o.get()->x
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.d/bad.exe --cache-dir %t.d/c1 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: priv_ctor_make_unique.k:22:16: error [CL002E]: instantiating function template specialization 'std::make_unique<{{.*}}priv_ctor_make_unique::Hidden{{.*}}>' here does not compile in C++: calling a private constructor of class '{{.*}}priv_ctor_make_unique::Hidden'
// CHECK: priv_ctor_make_unique.k:12:{{[0-9]+}}: note [I900N]: declared private here
// RUN: rm -f %t.exe
// RUN: sed -e '/make_unique<Hidden>/d' %s > %t.d/good.k
// RUN: %kairo %t.d/good.k -o %t.exe --cache-dir %t.d/c2
// RUN: %t.exe; test $? -eq 3
