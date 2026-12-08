// The only use of `string` in the program is as the element type of an
// imported `std::vector`: the element type must still be complete.
ffi "c++" import "vector"

fn make() -> cxx::std::vector<string> {
    var v = cxx::std::vector<string>()
    v.push_back("a")
    v.push_back("b")
    return v
}

fn main() -> i32 {
    var w = make()
    return w.size() as i32 - 2
}

// --- lit wiring ---
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe
