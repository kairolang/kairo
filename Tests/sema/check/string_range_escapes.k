// A range of a string (`s[6..11]`) views its bytes, so one that outlives a
// string which owns them dangles: returned, itself or through a local, kept
// in a field, or assigned to a string declared outside the owner's block.
// A copy of the range, a range of the caller's string, of a literal, or of
// what another call returned are accepted.

struct Tag {
    var name: string
}

fn of_param(a: string) -> string {
    return a[6..11]
}

fn grown() -> string {
    var b: string = "".copy()
    b.push_string("hello world, a long heap string")
    return b[6..11]
}

fn through_local(n: i32) -> string {
    var c         = f"item number {n}"
    var t: string = c[5..]
    return t
}

fn copied(const src: string) -> string {
    var d = src.copy()
    return d[..1]
}

fn joined(const x: string, const y: string) -> string {
    var e = x.copy() + y
    return if (x == y) => (x.copy()) else => (e[1..])
}

fn in_field(const src: string) -> Tag {
    var f = src.copy()
    return Tag { name: f[1..] }
}

fn to_field(@inout tag: Tag, g: string) {
    tag.name = g[1..]
}

fn to_outer(const src: string) -> usize {
    var last: string = ""
    {
        var h = src.copy()
        last = h[1..]
    }

    return last.size()
}

fn ok_copy(s: string) -> string {
    return s[6..11].copy()
}

fn ok_lent(const s: string) -> string {
    return s[6..11]
}

fn ok_literal() -> string {
    var s = "hello world"
    return s[6..11]
}

fn ok_view_of_lent(const s: string) -> string {
    var t = s[1..]
    return t[1..]
}

fn ok_call_result(const s: string) -> string {
    var t = s.trim()
    return t[1..]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: string_range_escapes.k:12:12: error [SC484E]: a 'string' that borrows 'a' is returned from the function, but 'a' is destroyed when the function returns
// CHECK: string_range_escapes.k:18:12: error [SC484E]: a 'string' that borrows 'b' is returned from the function, but 'b' is destroyed at the end of its block
// CHECK: string_range_escapes.k:24:12: error [SC484E]: a 'string' that borrows 'c' is returned from the function, but 'c' is destroyed at the end of its block
// CHECK: string_range_escapes.k:29:12: error [SC484E]: a 'string' that borrows 'd' is returned from the function, but 'd' is destroyed at the end of its block
// CHECK: string_range_escapes.k:34:12: error [SC484E]: a 'string' that borrows 'e' is returned from the function, but 'e' is destroyed at the end of its block
// CHECK: string_range_escapes.k:39:12: error [SC484E]: a 'Tag' that borrows 'f' is returned from the function, but 'f' is destroyed at the end of its block
// CHECK: string_range_escapes.k:43:16: error [SC484E]: a 'string' that borrows 'g' is stored through the parameter 'tag', which outlives 'g', but 'g' is destroyed when the function returns
// CHECK: string_range_escapes.k:50:16: error [SC484E]: a 'string' that borrows 'h' is stored to 'last', which is declared outside the block of 'h', but 'h' is destroyed at the end of its block
