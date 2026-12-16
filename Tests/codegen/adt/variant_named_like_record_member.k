// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 71
// A variant's payload member is `__kairo_<V>`, and an ADT record declares
// members of its own in that spelling: the tag (`tag`), the tag-only member
// of a prefix layout (`t`), the member functions (`destroy`,
// `construct_from`, `which`), a generic ADT's flags (`copyable`, `movable`,
// ...) and the niche pair (`niche_count`, `niche_test`). A variant named like
// one of them redeclared it (CL001E), in whichever layout declares it. Such
// a name is escaped, and so is a name that could meet an escaped one.

// every payload starts with an i32, so the tag moves into the payloads
enum P {
    t { a: i32 },
    niche_count { a: i32 },
    niche_test { a: i32 },
    Plain,
}

// a string payload keeps the tag beside the union
enum S {
    tag { s: string },
    destroy { s: string },
    construct_from { s: string },
    Plain,
}

enum <T> G {
    tag { v: T },
    t { v: T },
    which { v: T },
    destroy { v: T },
    construct_from { v: T },
    copyable { v: T },
    movable { v: T },
    destructible { v: T },
    trivial_copy { v: T },
    trivial_dtor { v: T },
    niche_count { v: T },
    niche_test { v: T },
    Plain,
}

// the spellings an escaped name could be mistaken for
enum X {
    t { a: i32 },
    t_t { a: i32 },
    f_t { a: i32 },
    p_t { a: i32 },
    Tag { a: i32 },
    Plain,
}

fn on_p(e: P) -> i32 = match e {
    case .t(var a) => a
    case .niche_count(var a) => a + 1
    case .niche_test(var a) => a + 2
    case .Plain => 0
}

fn on_s(e: S) -> i32 = match e {
    case .tag(var s) => s.size() as i32
    case .destroy(var s) => s.size() as i32 + 1
    case .construct_from(var s) => s.size() as i32 + 2
    case .Plain => 0
}

fn on_g(e: G<i32>) -> i32 = match e {
    case .tag(var v) => v
    case .t(var v) => v + 1
    case .which(var v) => v + 2
    case .destroy(var v) => v + 3
    case .construct_from(var v) => v + 4
    case .copyable(var v) => v + 5
    case .movable(var v) => v + 6
    case .destructible(var v) => v + 7
    case .trivial_copy(var v) => v + 8
    case .trivial_dtor(var v) => v + 9
    case .niche_count(var v) => v + 10
    case .niche_test(var v) => v + 11
    case .Plain => 0
}

fn on_x(e: X) -> i32 = match e {
    case .t(var a) => a
    case .t_t(var a) => a + 1
    case .f_t(var a) => a + 2
    case .p_t(var a) => a + 3
    case .Tag(var a) => a + 4
    case .Plain => 0
}

fn main() -> i32 {
    var n = on_p(P::t { a: 1 }) + on_p(P::niche_count { a: 1 }) + on_p(P::niche_test { a: 1 }) + on_p(P::Plain)
    n += on_s(S::tag { s: "ab" }) + on_s(S::destroy { s: "ab" }) + on_s(S::construct_from { s: "ab" }) + on_s(S::Plain)
    n += on_g(G<i32>::tag { v: 1 }) + on_g(G<i32>::t { v: 1 }) + on_g(G<i32>::which { v: 1 })
    n += on_g(G<i32>::copyable { v: 1 }) + on_g(G<i32>::movable { v: 1 }) + on_g(G<i32>::trivial_dtor { v: 1 })
    n += on_g(G<i32>::niche_test { v: 1 }) + on_g(G<i32>::Plain)
    n += on_x(X::t { a: 1 }) + on_x(X::t_t { a: 1 }) + on_x(X::f_t { a: 1 }) + on_x(X::p_t { a: 1 }) + on_x(X::Tag { a: 1 }) + on_x(X::Plain)
    return n
}
