// An atomic is as large as its T and aligned to its size, also where the target
// aligns a plain T to less: a plain i64 is aligned to 4 on 32-bit x86. Each
// literal below has the length the layout gives, so another layout is an error.

struct Pair { var a: u8; var n: atomic i64 }

@layout(declared) struct Kept { var a: u8; var n: atomic i64 }

struct <eval N: usize> Buf { var b: [u8; N] }

fn main() -> i32 {
    var a: [u8; sizeof(atomic i64)]       = [0; 8]
    var b: [u8; alignof(atomic i64)]      = [0; 8]
    var c: [u8; alignof([atomic i64; 2])] = [0; 8]
    var d: [u8; sizeof(atomic u8)]        = [0; 1]
    var e: [u8; sizeof(Pair)]             = [0; 16]
    var f: [u8; sizeof(Kept)]             = [0; 16]
    var g: *Buf<sizeof(Pair)>?            = null
    var h: *Buf<16>?                      = g
    return 0
}

// --- lit wiring ---
// RUN: %kairo --type-check-only %s
// RUN: %kairo --type-check-only --target i686-unknown-linux-musl %s
