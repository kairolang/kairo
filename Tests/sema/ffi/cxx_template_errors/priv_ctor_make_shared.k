// A `priv` constructor is private to C++ (c-cpp-exposing, What crosses an
// include), so make_shared and vector's emplace_back cannot call it either.
// Both build the value through the library's construct_at, which drops a
// constructor it cannot call by a substitution failure: CL002E at the Kairo
// call still gives the private constructor as the reason, with a note at it,
// as for make_unique. A constructor the call cannot match stays C++'s "no
// matching function" with its candidate. Public constructors build and run.

ffi "c++" import "memory"
ffi "c++" import "vector"

class Hidden {
    pub var x: i32 = 0
    priv fn Hidden(self, v: i32) { self.x = v }
}

class Open {
    pub var x: i32 = 0
    pub fn Open(self, v: i32) { self.x = v }
}

fn main() -> i32 {
    var o = cxx::std::make_shared<Open>(3)
    var v = cxx::std::vector<Open>()
    v.emplace_back(4)
    var s = cxx::std::make_shared<Hidden>(5)  // SHARED
    var w = cxx::std::vector<Hidden>()        // EMPLACE
    w.emplace_back(6)                         // EMPLACE
    var n = cxx::std::make_shared<Open>()     // NOMATCH
    return o.get()->x + v[0].x
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: sed -e 's/.*EMPLACE.*//' -e 's/.*NOMATCH.*//' %s > %t.d/shared.k
// RUN: { %kairo %t.d/shared.k -o %t.d/shared.exe --cache-dir %t.d/c1 2>&1 || true; } | %FileCheck %s --check-prefix=SHR --implicit-check-not="error ["
// SHR: shared.k:26:16: error [CL002E]: instantiating function template specialization 'std::make_shared<{{.*}}Hidden{{.*}}>' here does not compile in C++: calling a private constructor of class '{{.*}}Hidden'
// SHR: shared.k:14:{{[0-9]+}}: note [I900N]: declared private here
// RUN: sed -e 's/.*SHARED.*//' -e 's/.*NOMATCH.*//' %s > %t.d/emplace.k
// RUN: { %kairo %t.d/emplace.k -o %t.d/emplace.exe --cache-dir %t.d/c2 2>&1 || true; } | %FileCheck %s --check-prefix=EMP --implicit-check-not="error ["
// EMP: emplace.k:28:7: error [CL002E]: instantiating function template specialization 'std::vector<{{.*}}Hidden>::emplace_back<int>' here does not compile in C++: calling a private constructor of class '{{.*}}Hidden'
// EMP: emplace.k:14:{{[0-9]+}}: note [I900N]: declared private here
// RUN: sed -e 's/.*SHARED.*//' -e 's/.*EMPLACE.*//' %s > %t.d/nomatch.k
// RUN: { %kairo %t.d/nomatch.k -o %t.d/nomatch.exe --cache-dir %t.d/c3 2>&1 || true; } | %FileCheck %s --check-prefix=NOM --implicit-check-not="error [" --implicit-check-not="declared private here"
// NOM: nomatch.k:29:16: error [CL002E]: instantiating function template specialization 'std::make_shared<{{.*}}Open{{.*}}>' here does not compile in C++: no matching function for call to '__construct_at'
// NOM: note [I900N]: candidate template ignored: substitution failure {{.*}}: no matching constructor for initialization of '{{.*}}Open'
// RUN: rm -f %t.exe
// RUN: sed -e 's/.*SHARED.*//' -e 's/.*EMPLACE.*//' -e 's/.*NOMATCH.*//' %s > %t.d/good.k
// RUN: %kairo %t.d/good.k -o %t.exe --cache-dir %t.d/c4
// RUN: %t.exe; test $? -eq 7
