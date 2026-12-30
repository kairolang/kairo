// A discriminant may call an eval fn over literals: the call runs at compile
// time, the C++ enum is written from the value, and the variants read back at
// run time as the same numbers. `spelling_hash` is the FNV variant the lexer
// hashes spellings with, so the expected values are what Scripts/gen.py eval-hash
// prints for each spelling; `rt_hash` is its run-time twin and must agree.

eval fn bit(n: u32) -> u32 {
    return 1 << n
}

eval fn neg_one() -> i8 {
    return -1
}

eval fn high_bit() -> u8 {
    return 0x80
}

eval fn spelling_hash(s: string) -> u32 {
    var h: u64 = 0x14650FB0739D0383
    for var i: usize = 0; i < s.size(); ++i {
        h = (h ^ (s.data()[i] as u64)) * 0x00000100000001b3
        h ^= (i as u64)
    }

    h = (h ^ ((s.size() as u64) * 0x9e3779b97f4a7c15)) + 0xFF
    return ((h >> 32) ^ h) as u32
}

fn rt_hash(s: string) -> u32 {
    var h: u64 = 0x14650FB0739D0383
    for var i: usize = 0; i < s.size(); ++i {
        h = (h ^ (s.data()[i] as u64)) * 0x00000100000001b3
        h ^= (i as u64)
    }

    h = (h ^ ((s.size() as u64) * 0x9e3779b97f4a7c15)) + 0xFF
    return ((h >> 32) ^ h) as u32
}

// the underlying type written
enum Tok derives u32 {
    LBrace = spelling_hash("{"),
    RBrace = spelling_hash("}"),
    Fn     = spelling_hash("fn"),
    Inline = spelling_hash("inline"),
    Arrow  = spelling_hash("=>"),
    Eight  = bit(3),
    Mixed  = bit(4) | 1,
    Plain  = 70,
    Next,
    Echo = Inline ^ 1,
}

// the underlying type inferred: the smallest that holds the values
enum Flags {
    A = bit(1),
    B = bit(2),
    C,
}

enum Signed derives i8 {
    Minus = neg_one(),
    Zero  = 0,
}

enum Byte derives u8 {
    Hi = high_bit(),
}

fn main() -> i32 {
    if (Tok::LBrace as u32) != 3591182865 {
        return 1
    }

    if (Tok::RBrace as u32) != 3591203555 {
        return 2
    }

    if (Tok::Fn as u32) != 2670215509 {
        return 3
    }

    if (Tok::Inline as u32) != 773996011 {
        return 4
    }

    if (Tok::Arrow as u32) != 2620961076 {
        return 5
    }

    // the eval fn and its run-time twin agree
    if (Tok::Fn as u32) != rt_hash("fn") || (Tok::Arrow as u32) != rt_hash("=>") {
        return 6
    }

    if (Tok::Eight as u32) != 8 || (Tok::Mixed as u32) != 17 {
        return 7
    }

    // a variant after a computed one is one past it, and one may read it
    if (Tok::Next as u32) != 71 || (Tok::Echo as u32) != 773996010 {
        return 8
    }

    if Flags::A == Flags::B || Flags::B == Flags::C {
        return 9
    }

    if (Signed::Minus as i8) != -1 || (Byte::Hi as u8) != 128 {
        return 10
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX:      enum class Tok : unsigned int {
// CXX-NEXT:     LBrace = 3591182865{{u?}}, RBrace = 3591203555{{u?}}, Fn = 2670215509{{u?}}, Inline = 773996011{{u?}}, Arrow = 2620961076{{u?}}, Eight = 8, Mixed = 17, Plain = 70, Next = 71, Echo = 773996010{{u?}}, };

// CXX:      enum class Flags : unsigned char {
// CXX-NEXT:     A = 2, B = 4, C = 5, };

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
