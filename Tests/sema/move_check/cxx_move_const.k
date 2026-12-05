// cxx::std::move(x) hands its argument off as a `@move` parameter does, so a
// const place of a type that cannot be copied is SC301E at the argument: an
// element of a const container, a const binding, a field of `const self`.
// A COPY value is copied out of a const place, and a mutable container
// still hands its element off.

ffi "c++" import "utility"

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

class Box {
    pub var t: Tok = Tok(0)

    fn take(const self) -> i32 {
        var u = cxx::std::move(self.t)
        // DIAG: cxx_move_const.k:[[@LINE-1]]:32: error [SC301E]: 'self.t' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
        // DIAG: cxx_move_const.k:[[@LINE-3]]:13: note [I900N]: declared const here
        return u.id
    }
}

fn eat(t: Tok) -> i32 {
    return t.id
}

fn into_local(const v: [Tok]) -> i32 {
    var t = cxx::std::move(v[0])
    // DIAG: cxx_move_const.k:[[@LINE-1]]:28: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_move_const.k:[[@LINE-3]]:15: note [I900N]: declared const here
    return t.id
}

fn into_argument(const v: [Tok]) -> i32 {
    return eat(cxx::std::move(v[0]))
    // DIAG: cxx_move_const.k:[[@LINE-1]]:31: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_move_const.k:[[@LINE-3]]:18: note [I900N]: declared const here
}

fn map_value(const m: {i32: Tok}) -> i32 {
    return eat(cxx::std::move(m[1]))
    // DIAG: cxx_move_const.k:[[@LINE-1]]:31: error [SC301E]: 'm[1]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_move_const.k:[[@LINE-3]]:14: note [I900N]: declared const here
}

fn whole_binding(const t: Tok) -> i32 {
    var u = cxx::std::move(t)
    // DIAG: cxx_move_const.k:[[@LINE-1]]:28: error [SC301E]: 't' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    // DIAG: cxx_move_const.k:[[@LINE-3]]:18: note [I900N]: declared const here
    return u.id
}

// Accepted: a COPY element of a const container is copied, and a mutable
// container hands its element off.
fn copy_element(const v: [i32]) -> i32 {
    var first = cxx::std::move(v[0])
    return v[1] + first
}

fn mutable_container() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    var r        = eat(cxx::std::move(v[0]))
    v = [Tok(3)]
    return r + v[0].id
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
