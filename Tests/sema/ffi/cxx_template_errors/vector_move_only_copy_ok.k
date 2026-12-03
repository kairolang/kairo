ffi "c++" import "vector"

fn add_string(const s: string) -> i32 {
    var v: cxx::std::vector<string>
    v.push_back(s.copy())
    v.push_back("world")
    return v[0].size() as i32 + v[1].size() as i32
}

fn main() -> i32 {
    var s = "hello"
    var n = add_string(s)
    return n + s.size() as i32 - 15
}

// --- lit wiring ---
// An explicit copy of a borrowed move-only value is a temporary, which
// push_back takes by `T&&`: it compiles, and the borrowed value is unchanged.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe
