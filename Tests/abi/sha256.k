// The FIPS 180-4 example messages, the lengths around the padding boundary,
// and a message fed in pieces.

import ABI::Sha256::{
    Digest,
    Sha256,
}
import std

fn print_hex(const d: Digest) {
    eval hex: string = "0123456789abcdef"
    var  out: string
    for var i: usize = 0; i < 32; ++i {
        out.push(hex.data()[(d.bytes[i] >> 4) as usize])
        out.push(hex.data()[(d.bytes[i] & 0x0F) as usize])
    }

    std::println(out)
}

fn hash(const message: string) {
    var h = Sha256()
    h.update(message)
    print_hex(h.finish())
}

fn a(n: usize) -> string {
    var s: string
    for var i: usize = 0; i < n; ++i {
        s.push('a')
    }

    return s
}

fn main() -> i32 {
    // CHECK: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
    hash("")
    // CHECK-NEXT: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
    hash("abc")
    // CHECK-NEXT: 248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1
    hash("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
    // CHECK-NEXT: cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1
    hash(
        "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
    )

    // CHECK-NEXT: cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0
    hash(a(1000000))
    // CHECK-NEXT: 9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318
    hash(a(55))
    // CHECK-NEXT: b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a
    hash(a(56))
    // CHECK-NEXT: 7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34
    hash(a(63))
    // CHECK-NEXT: ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb
    hash(a(64))
    // CHECK-NEXT: 635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0
    hash(a(65))

    // the million in pieces of 0, 1, ... 199 bytes, then the rest
    // CHECK-NEXT: cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0
    var h          = Sha256()
    var fed: usize = 0
    for var n: usize = 0; n < 200; ++n {
        h.update(a(n))
        fed += n
    }

    h.update(a(1000000 - fed))
    print_hex(h.finish())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe | %FileCheck %s
