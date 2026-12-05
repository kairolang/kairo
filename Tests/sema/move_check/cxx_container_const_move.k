// An element of a const C++ container is a const place: its `operator[]`
// yields a `const T&`. Handing it off, with `std::move` or with
// `cxx::std::move`, is SC301E at the argument, as for an element of a const
// Kairo container. A COPY element is copied by `cxx::std::move`, and a
// mutable C++ container still hands its element off.

import std

ffi "c++" import "utility"
ffi "c++" import "vector"

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) {
        self.id = id
    }

    @move fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

fn eat(t: Tok) -> i32 {
    return t.id
}

fn cxx_move_param(const v: cxx::std::vector<Tok>) -> i32 {
    var t = cxx::std::move(v[0])
    // DIAG: cxx_container_const_move.k:[[@LINE-1]]:28: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_container_const_move.k:[[@LINE-3]]:19: note [I900N]: declared const here
    return t.id
}

fn std_move_param(const v: cxx::std::vector<Tok>) -> i32 {
    return eat(std::move(v[0]))
    // DIAG: cxx_container_const_move.k:[[@LINE-1]]:26: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_container_const_move.k:[[@LINE-3]]:19: note [I900N]: declared const here
}

fn cxx_move_nested(const v: cxx::std::vector<cxx::std::vector<Tok>>) -> i32 {
    var t = cxx::std::move(v[0][1])
    // DIAG: cxx_container_const_move.k:[[@LINE-1]]:28: error [SC301E]: 'v[0][1]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_container_const_move.k:[[@LINE-3]]:20: note [I900N]: declared const here
    return t.id
}

// A const local of a Kairo container, beside the const parameter that
// cxx_move_const.k covers.
fn cxx_move_const_local() -> i32 {
    const v: [Tok] = [Tok(1)]
    var t = cxx::std::move(v[0])
    // DIAG: cxx_container_const_move.k:[[@LINE-1]]:28: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_container_const_move.k:[[@LINE-3]]:5: note [I900N]: declared const here
    return t.id
}

// A COPY element: `std::move` refuses a const place whatever its type, as
// for `const v: [i32]`; `cxx::std::move` copies it.
fn std_move_copy_element(const v: cxx::std::vector<i32>) -> i32 {
    var a = std::move(v[0])
    // DIAG: cxx_container_const_move.k:[[@LINE-1]]:23: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_container_const_move.k:[[@LINE-3]]:26: note [I900N]: declared const here
    return a
}

// Accepted.
fn cxx_move_copy_element(const v: cxx::std::vector<i32>) -> i32 {
    var a = cxx::std::move(v[0])
    return a + v[1]
}

fn cxx_move_mutable(v: cxx::std::vector<Tok>) -> i32 {
    var t = cxx::std::move(v[0])
    return t.id
}

fn std_move_mutable(v: cxx::std::vector<Tok>) -> i32 {
    return eat(std::move(v[0]))
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
