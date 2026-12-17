// An enum payload of void adds no byte: the variant is a tag, the match
// binds the unit.

enum One { A { e: void } }
enum Two { A { e: void }, B { n: i32 } }

fn pick(o: Two) -> i32 {
    return match o {
        case .A(var e) => 7
        case .B(var n) => n
    }
}

fn main() -> i32 {
    var o = One::A { e: () }
    var n = match o { case .A(var e) => 7 }
    if n != 7 { return 1 }
    if pick(Two::A { e: () }) != 7 || pick(Two::B { n: 4 }) != 4 { return 2 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
