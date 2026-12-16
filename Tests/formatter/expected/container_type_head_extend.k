// RUN: %kfmt --stdout %s | diff -u %S/expected/container_type_head_extend.k -
// RUN: %kfmt --check %S/expected/container_type_head_extend.k
// RUN: %kfmt --check %S/../parser/expr/container_type_head.k
//
// A set or map type that heads an extend holds a `{` of its own: the body
// opens at the `{` matching the closing `}`, not at the first `{` of the head.

extend <T> {T} {
    pub static fn tag() -> i32 {
        return 2
    }
}

extend <K, V> {K: V} {
    pub static fn tag() -> i32 {
        return 3
    }
}

extend <T> [T] {
    pub static fn tag() -> i32 {
        return 1
    }
}

fn main() -> i32 {
    var a = [i32]::tag()
    var b = {i32}::tag()
    var c = {string: i32}::tag()
    return a + b + c - 6
}
