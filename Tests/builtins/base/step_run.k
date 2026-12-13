// Step, the interface a range steps through: every integer type and char
// meet it. Its ++ steps to the next value, wrapping at an integer type's
// maximum as the built-in ++ does; char steps over the surrogates and wraps
// at U+10FFFF to U+0000. Its == compares two values of the type.

fn <T impl Step<T>> succ(x: T) -> T {
    var y = x
    ++y
    return y
}

// ++ returns the new value and leaves it in the variable
fn <T impl Step<T>> wraps(hi: T, lo: T) -> bool {
    var y = hi
    var r = ++y
    return r == lo && y == lo && !(y == hi)
}

fn <T impl Step<T>> steps(from: T, to: T) -> i32 {
    var n = 0
    var x = from
    while !(x == to) {
        ++x
        ++n
    }

    return n
}

fn main() -> i32 {
    if !wraps(u8::MAX, u8::MIN) || succ(u8::MIN) != u8::MIN + 1 {
        return 10
    }

    if !wraps(u16::MAX, u16::MIN) || succ(u16::MIN) != u16::MIN + 1 {
        return 11
    }

    if !wraps(u32::MAX, u32::MIN) || succ(u32::MIN) != u32::MIN + 1 {
        return 12
    }

    if !wraps(u64::MAX, u64::MIN) || succ(u64::MIN) != u64::MIN + 1 {
        return 13
    }

    if !wraps(u128::MAX, u128::MIN) || succ(u128::MIN) != u128::MIN + 1 {
        return 14
    }

    if !wraps(u256::MAX, u256::MIN) || succ(u256::MIN) != u256::MIN + 1 {
        return 15
    }

    if !wraps(u512::MAX, u512::MIN) || succ(u512::MIN) != u512::MIN + 1 {
        return 16
    }

    if !wraps(i8::MAX, i8::MIN) || succ(i8::MIN) != i8::MIN + 1 {
        return 17
    }

    if !wraps(i16::MAX, i16::MIN) || succ(i16::MIN) != i16::MIN + 1 {
        return 18
    }

    if !wraps(i32::MAX, i32::MIN) || succ(i32::MIN) != i32::MIN + 1 {
        return 19
    }

    if !wraps(i64::MAX, i64::MIN) || succ(i64::MIN) != i64::MIN + 1 {
        return 20
    }

    if !wraps(i128::MAX, i128::MIN) || succ(i128::MIN) != i128::MIN + 1 {
        return 21
    }

    if !wraps(i256::MAX, i256::MIN) || succ(i256::MIN) != i256::MIN + 1 {
        return 22
    }

    if !wraps(i512::MAX, i512::MIN) || succ(i512::MIN) != i512::MIN + 1 {
        return 23
    }

    if !wraps(usize::MAX, usize::MIN) || succ(usize::MIN) != usize::MIN + 1 {
        return 24
    }

    if !wraps(isize::MAX, isize::MIN) || succ(isize::MIN) != isize::MIN + 1 {
        return 25
    }

    if succ(-1i8) != 0 || succ(127i8) != -128 || steps(250u8, 4u8) != 10 {
        return 1
    }

    if succ('a') != 'b' || steps('a', 'z') != 25 {
        return 2
    }

    if succ(0xD7FF as char) != 0xE000 as char || steps(0xD7FE as char, 0xE001 as char) != 3 {
        return 3
    }

    if !wraps(0x10FFFF as char, 0 as char) {
        return 4
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
