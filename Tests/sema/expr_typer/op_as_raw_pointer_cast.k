// A type's own `op as` that yields a raw pointer answers an explicit
// `as unsafe *T`: the source holds no address to reinterpret, so the
// reinterpret rung does not take it and the conversion rung does. The call
// is the type's, so the cast needs no `unsafe` block. It holds for a member
// with or without `@implicit`, and through the bound of a generic parameter.

interface HasAddress {
    fn op as(const self) -> unsafe *const u8
}

class Handle impl HasAddress {
    var p: unsafe *const u8

    fn Handle(self, q: unsafe *const u8) { self.p = q }

    fn op as(const self) -> unsafe *const u8 {
        return self.p
    }
}

class Text {
    var p: unsafe *const __builtin_c_char

    fn Text(self, q: unsafe *const __builtin_c_char) { self.p = q }

    @implicit fn op as(const self) -> unsafe *const __builtin_c_char {
        return self.p
    }
}

fn <T impl HasAddress> address_of(const h: T) -> unsafe *const u8 {
    return h as unsafe *const u8
}

fn same(a: unsafe *const u8, b: unsafe *const u8) -> bool { return a == b }

fn same_c(a: unsafe *const __builtin_c_char, b: unsafe *const __builtin_c_char) -> bool {
    return a == b
}

fn main() -> i32 {
    var b8: u8 = 7
    var raw: unsafe *const u8 = unsafe (&b8 as unsafe *const u8)
    var h = Handle(raw)
    var a: unsafe *const u8 = h as unsafe *const u8
    if !same(a, raw) { return 1 }
    if !same(address_of(h), raw) { return 2 }

    var t = Text(unsafe (&b8 as unsafe *const __builtin_c_char))
    var c: unsafe *const __builtin_c_char = t as unsafe *const __builtin_c_char
    if !same_c(c, t) { return 3 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// DIAG-NOT: warning [
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
