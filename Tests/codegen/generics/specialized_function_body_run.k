// A function's explicit specialization is the body of the instance at its
// arguments: what the primary's body would do there is no code of the program,
// called directly or from another generic.
fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn <T> outer(const x: T) -> string {
    return show(x)
}

fn <> outer<[u8; 2]>(const x: [u8; 2]) -> string {
    return "two bytes"
}

fn <T> direct(const x: T) -> string {
    return f"{x}"
}

fn <> direct<[u8; 2]>(const x: [u8; 2]) -> string {
    return "a pair"
}

fn <T> wrap(const x: T) -> string {
    return outer(x) + ", " + direct(x)
}

fn main() -> i32 {
    const a: [u8; 2] = [65, 66]
    if outer(a) != "two bytes" || direct(a) != "a pair" {
        return 1
    }

    if wrap(a) != "two bytes, a pair" {
        return 2
    }

    return if wrap(7) == "7, 7" => 0 else => 3
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
