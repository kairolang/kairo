// `sizeof e` and `alignof e` are the size and alignment of the type of
// `e`, which is never evaluated: a call in the operand does not run. A name
// that is a local is the local, even where a type of the same name exists;
// `*p` over a pointer local is the pointee. `offsetof S.t.1` through a tuple
// member is the member's place in the object.

struct S { var a: i32 = 1; var b: i64 = 2; var t: (i8, i64) = (0, 0) }

var calls = 0

fn bump() -> i64 {
    calls += 1
    return 1
}

fn <T> size_and_align(x: T) -> usize {
    return sizeof x * 100 + alignof x
}

fn shadowed() -> usize {
    var S = 1 as u8 // the local, not the struct
    return sizeof S
}

fn main() -> i32 {
    var s = S()
    var *p = &s
    var arr: [i16; 5] = [1, 2, 3, 4, 5]
    if sizeof s != sizeof S { return 1 }
    if sizeof s.b != 8 || sizeof p->a != 4 || sizeof arr[0] != 2 { return 2 }
    if sizeof arr != 10 || sizeof *p != sizeof S || sizeof p != sizeof *S { return 3 }
    if sizeof (s.a + 1) != 4 || sizeof(s) != sizeof S || alignof s.b != 8 { return 4 }
    if sizeof bump() != 8 || calls != 0 { return 5 }
    if size_and_align(1 as u16) != 202 || size_and_align(s) != sizeof S * 100 + alignof S { return 6 }
    if shadowed() != 1 { return 7 }

    var unsafe *m = offsetof s.t.1
    var unsafe *base = unsafe (&s as unsafe *S)
    if offsetof S.t.1 != (m as usize) - (base as usize) { return 8 }
    return 0
}

// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
