// b.write(f"...") appends exactly what the f-string's own string would:
// the same bytes and the same codepoint count, through a local, a pointer
// and a dereferenced pointer, with integer, string, float and converted
// holes, UTF-8 text, text that spills the buffer to the heap, a hole that
// reads the buffer it writes into (it sees the buffer as before the call),
// the receiver evaluated before the holes, and a string hole a later hole
// writes (put at its turn).

struct Pt {
    var x: i32
    var y: i32
}

extend Pt {
    pub fn repr(const self) -> string {
        return f"({self.x}, {self.y})"
    }
}

fn ck(const got: string, const want: string, code: i32) -> i32 {
    if got != want {
        return code
    }

    return 0
}

fn put_into(p: *FmtBuf, n: i64) {
    p->write(f"[{n}]")
}

fn put_deref(p: *FmtBuf, n: i64) {
    (*p).write(f"<{n}>")
}

fn pick(p: *FmtBuf, t: *i32) -> *FmtBuf {
    *t = *t * 10 + 1
    return p
}

fn next(t: *i32) -> i32 {
    *t = *t * 10 + 2
    return 7
}

fn set_s(s: *string) -> i32 {
    *s = "new"
    return 0
}

fn main() -> i32 {
    var r = 0

    var b = FmtBuf()
    var i: i32 = 42
    var neg: i64 = -7
    b.write(f"x = {i}, y = {neg}")
    r += ck(b.view(), "x = 42, y = -7", 1)
    if b.cp_len != 14 { r += 2 }

    // UTF-8 text and a UTF-8 string hole: codepoints, not bytes.
    var s = "héllo"
    b.clear()
    b.write(f"«{s}» ✓")
    r += ck(b.view(), "«héllo» ✓", 3)
    if b.len != 14 { r += 4 }
    if b.cp_len != 9 { r += 5 }

    // Floats, shortest and with a precision.
    b.clear()
    var d = 0.1
    b.write(f"{d + 0.2}|{d}|{2.5:.3}")
    r += ck(b.view(), "0.30000000000000004|0.1|2.5", 6)

    // A converted hole.
    b.clear()
    var p = Pt{x: 3, y: -4}
    b.write(f"p = {p}")
    r += ck(b.view(), "p = (3, -4)", 7)

    // Appends: what was there stays.
    b.clear()
    b.write(f"a{i}")
    b.write(f"b{i}")
    r += ck(b.view(), "a42b42", 8)

    // Through a pointer and through a dereferenced pointer.
    b.clear()
    put_into(&b, 5)
    put_deref(&b, 6)
    r += ck(b.view(), "[5]<6>", 9)

    // A hole that reads the buffer sees it as before the call.
    b.clear()
    b.write(f"abc")
    b.write(f"{b.len}|{b.cp_len}")
    r += ck(b.view(), "abc3|3", 10)

    // The receiver is evaluated before the holes.
    b.clear()
    var t: i32 = 0
    pick(&b, &t)->write(f"{next(&t)}")
    if t != 12 { r += 11 }
    r += ck(b.view(), "7", 12)

    // A string a later hole writes is read at its turn.
    b.clear()
    var S = "old"
    b.write(f"{S}{set_s(&S)}{S}")
    r += ck(b.view(), "old0new", 13)

    // Past the inline storage: the heap, then more appends.
    b.clear()
    var seventy = "0123456789012345678901234567890123456789012345678901234567890123456789"
    b.write(f"{seventy}|{seventy}|{i}")
    if b.len != 144 { r += 14 }
    if b.cp_len != 144 { r += 15 }
    b.write(f"{i}")
    if b.len != 146 { r += 16 }
    var fin = b.finish()
    if fin.codepoints() != 146 { r += 17 }

    // Many writes into one buffer.
    var many = FmtBuf()
    for var k: i32 = 0; k < 1000; ++k {
        many.write(f"{k},")
    }

    if many.len != 3890 { r += 18 }
    if many.cp_len != 3890 { r += 19 }

    return r
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
