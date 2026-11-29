// An index of the class's own parameter type `T` into a concrete C++ vector
// is checked at the definition: `T` does not convert to the `size_type` of
// `operator[]`, so it is the overload error there, not an internal error.

ffi "c++" import "vector"
ffi "c++" import "string"

class <T> Holder {
    var key: T

    fn read(self) -> usize {
        var v: cxx::std::vector<usize>
        v.resize(3, 0)
        return v[self.key]
    }
}

fn main() -> i32 {
    var h = Holder<cxx::std::string>()
    return h.read() as i32
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not='I003E' --implicit-check-not='internal compiler error'
// CHECK: cxx_vector_dependent_index_subscript_reject.k:14:16: error [SC063E]: no matching overload for call to 'op []'
