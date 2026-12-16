ffi "c++" import "vector"

pub class Mc {
    pub var v: i32
    pub fn Mc(self) = default

    @move
    pub fn Mc(self, other: Self) {
        self.v  = other.v
        other.v = 0
    }

    pub fn copy(const self) -> Mc {
        var r = Mc()
        r.v = self.v
        return r
    }
}

fn add_string(const s: string) -> i32 {
    var v: cxx::std::vector<string>
    v.push_back(s)
    return 1
}

fn add_mc(const m: Mc) -> i32 {
    var v: cxx::std::vector<Mc>
    v.push_back(m)
    return 1
}

fn main() -> i32 {
    var s = "hello"
    var m = Mc()
    return add_string(s) + add_mc(m) - 2
}

// --- lit wiring ---
// A borrowed value of a Kairo record that cannot be copied, handed to
// push_back's `const T&`, which copies it: type checking and the build
// report SC182E at the argument, and each record has a `copy`
// method, so the note naming it carries the `.copy()` fix-it (applied with
// --notes). The fixed file compiles and runs.
// RUN: rm -rf %t && mkdir -p %t
// RUN: cp %s %t/cp.k
// RUN: { %kairo %t/cp.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: { %kairo %t/cp.k -o %t/cp.exe --cache-dir %t/c1 2>&1 || true; } > %t/diag.txt
// RUN: %FileCheck %s --input-file=%t/diag.txt --implicit-check-not="error [" --implicit-check-not="in instantiation of"
// RUN: python3 %S/../../../../Scripts/apply_fixits.py --notes --from %t/diag.txt 2>&1 | %FileCheck %s --check-prefix=APPLIED
// RUN: %kairo %t/cp.k -o %t/fixed.exe --cache-dir %t/c2
// RUN: %t/fixed.exe
//
// CHECK-DAG: cp.k:22:17: error [SC182E]: cannot copy a value of type 'string': it declares a move constructor and no copy constructor
// CHECK-DAG: fix-it:"{{.*}}cp.k":{22:18-22:18}:".copy()"
// CHECK-DAG: cp.k:28:17: error [SC182E]: cannot copy a value of type 'Mc': it declares a move constructor and no copy constructor
// CHECK-DAG: fix-it:"{{.*}}cp.k":{28:18-28:18}:".copy()"
// CHECK-DAG: note [I900N]: 'Mc' has a 'copy' method: write 'm.copy()' for an explicit copy
// CHECK-DAG: note [I900N]: the C++ function is declared here: it takes the argument by reference, and its body copies it
//
// APPLIED: changed 1 file(s)
