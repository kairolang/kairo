// `.#name` and `->#name` name a C++ member whose name is a Kairo keyword,
// as `::#name` names a namespace member: field read, field write and a
// method call reach the C++ member `u64` / `type` / `thread`, never a
// mangled `__x23...` name clang has no member for.
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --implicit-check-not='error ['
// RUN: %t.exe; test $? -eq 42

ffi "c++" import "keyword_escape_cxx_members.h" as c

fn bump(p: *c::S) {
    p->#u64 += 1
    p->#yield(p->#type + 1)
}

fn main() -> i32 {
    var s: c::S
    s.#u64  = 1
    s.#type = 2
    bump(&s)
    // u64 2, type 3, thread() 20, ns::thread() 3
    var t = s.#thread()
    return s.#u64 + s.#type + t + c::ns::#thread() + 14
}
