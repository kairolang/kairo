// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
//
// An imported class template specialization is one type however it is
// written: with or without its defaulted template argument, or through an
// alias of either spelling.

ffi "c++" import "default_targ_identity.h"

fn take_sv(s: cxx::std::basic_string_view<__builtin_c_char>) -> usize {
    return s.size()
}

fn main() -> i32 {
    var a = take(make())
    var b = take(make_alias())
    var c = take_alias2(make())
    var d = take_alias2(make_alias())
    var e: box<i32> = make()
    var f: ibox2 = make_alias()
    if a + b + c + d + e.v + f.v != 36 {
        return 1
    }

    // `std::string_view` with and without its `char_traits` argument.
    var two = cxx::std::basic_string_view<__builtin_c_char, cxx::std::char_traits<__builtin_c_char>>()
    var one: cxx::std::basic_string_view<__builtin_c_char> = two
    if take_sv(two) + one.size() != 0 {
        return 2
    }

    // One specialization through two aliases in two namespaces.
    var x: q::B  = mk_arr()
    var y: q::N2 = mk_nt()
    if use_arr(mk_arr()) + use_nt(mk_nt()) + use_arr(x) + use_nt(y) != 10 {
        return 3
    }

    return 0
}
