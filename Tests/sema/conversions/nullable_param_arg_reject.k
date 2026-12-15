// In a generic body an argument converts to a `T?` parameter only from `T`,
// and only where the receiver or the written type arguments fix the
// parameter: a parameter the arguments alone deduce is matched as written,
// as it is for a concrete argument.

fn <V> take(x: V?) -> i32 {
    return 0
}

fn <V> second(x: V, y: V?) -> i32 {
    return 0
}

class <V> Bag {
    var q: [V?]
    fn put(self, v: V?) { }
    fn <W> add(self, w: W, v: V) {
        self.put(v)
        self.put(w)
    }
}

fn <T, U> body(a: T, b: U) {
    var q:  [T?]
    var bag      = Bag<T> { q: [] }
    q.push(a)
    bag.put(a)
    take<T>(a)
    second(a, null)
    q.push(b)
    bag.put(b)
    take<T>(b)
    take(a)
    second(a, a)
    take(null)
}

fn <T> twice(a: T) {
    var q: [T?]
    q.push(a)
    q.push(a)
}

fn main() -> i32 {
    twice(4)
    twice("abc")
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=": error"
// CHECK: :19:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'put'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'W' to parameter 'v' of type 'V?'
// CHECK: :30:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'push'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'U' to parameter 'v' of type 'T?'
// CHECK: :31:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'put'
// CHECK: :32:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'take'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'U' to parameter 'x' of type 'T?'
// CHECK: :33:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'take'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'T' to parameter 'x' of type 'V?'
// CHECK: :34:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'second'
// CHECK: :35:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'take'
// CHECK: :46:{{[0-9]+}}: error [SC052E]: 'a' is used after being moved in 'twice<string>'
