// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 38
//
// `cxx::std::make_pair` yields a `pair` of the deduced element types: its
// members read back, it converts to the pair type written out, and it
// binds a by-value `pair` parameter.

ffi "c++" import "utility"

fn sum(p: cxx::std::pair<i32, i32>) -> i32 {
    return p.first + p.second
}

fn pick(p: unsafe *const i32, i: i32) -> i32 {
    var key                                          = cxx::std::make_pair(p, i)
    var back: cxx::std::pair<unsafe *const i32, i32> = key
    return back.second + *back.first
}

fn main() -> i32 {
    var base: i32                      = 20
    var a                              = cxx::std::make_pair(3 as i32, 4 as i32)
    var b:    cxx::std::pair<i32, i32> = a
    var c                              = cxx::std::make_pair(1 as i32, 2 as i32)
    var x = sum(cxx::std::make_pair(5 as i32, 6 as i32))
    var y = pick(unsafe &base, 1)
    return x + b.first + sum(c) + y // 11 + 3 + 3 + 21
}
