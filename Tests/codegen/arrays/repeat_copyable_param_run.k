// `[x; n]` of a `T impl Copyable` place copies through the bound's `copy`,
// so it holds at a type whose copy constructor is deleted (`string`) as at
// one with a plain copy.

fn <T impl Copyable> count(x: T) -> usize {
    var a = [x; 2]
    return a.size()
}

fn <T impl Copyable> second(x: T) -> T {
    var a = [x; 3]
    return copy(a[2])
}

fn main() -> i32 {
    if count(4) != 2 || count<string>("a") != 2 {
        return 1
    }

    if second(7) != 7 || second<string>("abc").size() != 3 {
        return 2
    }

    var s = "keep"
    if second(s.copy()) != "keep" || s.size() != 4 {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
