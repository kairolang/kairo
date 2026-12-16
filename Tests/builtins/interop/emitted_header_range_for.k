// C++ that includes the header `--emit-headers` writes ranges over a record
// with an iteration `op in` (`begin()` from `op in`, the sentinel `end()`)
// and reads it through `data()` / `size()`, the members `c_ptr` and `size`
// give C++. 2 + 4 + 6 + 3 * 6.

pub class Evens {
    priv var a: [i32; 3]

    pub fn Evens(self) { self.a = [2, 4, 6] }

    pub fn op in (const self) -> yield *const i32 {
        for const *x in self.a { yield x }
    }

    pub fn c_ptr(const self) -> *const i32 { return &self.a[0] }
    pub fn size(const self) -> usize { return 3 }
}

// --- lit wiring ---
// REQUIRES: kcc
// RUN: rm -rf %t.d %t.exe && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "h/emitted_header_range_for.hh"\nint main() {\n  const emitted_header_range_for::Evens e;\n  int s = 0;\n  for (const int& x : e) s += x;\n  return s + (int)e.size() * e.data()[2];\n}\n' > %t.d/use.cc
// RUN: %kcc -std=c++23 -I %t.d -I %t.d/h %t.d/use.cc %s -o %t.exe
// RUN: %t.exe; test $? -eq 30
