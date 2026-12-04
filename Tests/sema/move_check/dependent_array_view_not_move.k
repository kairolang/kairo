// Viewing a local array of a generic element as a slice transfers nothing:
// an instance whose element is move-only reads the array again after the
// view, through `[T;]` and `[const T;]` alike. Initializing another array
// from it is still refused: an array is never copied. An element of an
// array literal read again after it is moved there, at that instance.

class Token {
    var id: i32

    fn Token(self, id: i32) {
        self.id = id
    }

    @move fn Token(self, other: Self) {
        self.id = other.id
    }
}

fn <T> viewed(v: T, w: T) -> usize {
    var   a: [T; 2]     = [v, w]
    var   s: [T;]       = a
    const c: [const T;] = a
    return s.size() + c.size() + a.size()
}

fn <T> bound(v: T, w: T) -> usize {
    var a: [T; 2] = [v, w]
    var b         = a
    return b.size() + a.size()
}

fn <T> twice(v: T) -> usize {
    var a: [T; 2] = [v, v]
    return a.size()
}

fn main() -> i32 {
    var n = viewed(Token(1), Token(2))
    n += bound(Token(3), Token(4))
    n += twice(Token(5))
    return n as i32
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: dependent_array_view_not_move.k:28:21: error [SC083E]: an array is not copyable; initialize it from a list literal, or view the source through a slice or a pointer
// CHECK: dependent_array_view_not_move.k:40:10: error [SC052E]: 'v' is used after being moved in 'twice<Token>': 'Token' cannot be copied, so the transfer moves it
