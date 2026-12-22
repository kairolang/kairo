// A `const` type argument leaves a niche as wide as the type's own: the layout
// the compiler computes and the one it emits agree on it. The exit status is
// the number of the first failing case.

enum <T> Opt { Some { v: T }, None }
enum Color derives u8 { Red, Green }

type MaybeColor = (const Color)?

fn main() -> i32 {
    if sizeof Opt<const Color> != 1 {
        return 1
    }

    if sizeof MaybeColor != 1 {
        return 2
    }

    var none: Opt<const Color> = Opt<const Color>::None
    var some: Opt<const Color> = Opt<const Color>::Some { v: Color::Green }
    match none {
        case .Some(var v) { return 3 }
        case .None        { }
    }

    match some {
        case .Some(var v) {
            if v != Color::Green {
                return 4
            }
        }
        case .None { return 5 }
    }

    var c: MaybeColor = null
    if c != null {
        return 6
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
