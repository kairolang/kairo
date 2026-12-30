ffi "c++" import "string"
ffi "c++" import "string_view"
ffi "c++" import "vector"
ffi "c++" import "sizes.h"

/// `text` as C++'s string
pub fn owned(const text: cxx::std::string) -> cxx::std::string {
    var s = text as string
    s += " back"
    return s as cxx::std::string
}

/// The length C++ sees when a string is passed where it takes a view
pub fn viewed() -> i32 {
    var s: string = "a view"
    return sizes::view_size(s)
}

/// A list as C++'s vector
pub fn listed(n: i32) -> cxx::std::vector<i32> {
    var out: [i32]
    for i in 0..n {
        out.push(i)
    }

    return out as cxx::std::vector<i32>
}
