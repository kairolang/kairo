// A parameter only a bound mentions is deduced from the one instance of that
// bound the deduced type conforms to. Two such instances, or none, are an
// error that names them.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s

interface <U> To {
    fn get(self) -> U
}

interface <U> Put {
    fn put(self, v: U) -> i32
}

struct S {
    var n: i64
}

extend S impl Put<i64> {
    fn put(self, v: i64) -> i32 {
        return 1
    }
}

extend S impl Put<bool> {
    fn put(self, v: bool) -> i32 {
        return 2
    }
}

struct Bare {
    var n: i64
}

fn <T impl To<U>, U> take(x: T) -> U {
    return x.get()
}

fn <T impl Put<U>, U> store(x: T) -> i32 {
    return 0
}

fn main() -> i32 {
    var none = take(Bare { n: 7 })
    // CHECK: [[@LINE-1]]:16: error [SC063E]: no matching overload for call to 'take'
    // CHECK: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments; 'U' is not deduced, write it, 'take<...>'; 'Bare' gives no 'To<U>'
    var two = store(S { n: 7 })
    // CHECK: [[@LINE-1]]:15: error [SC063E]: no matching overload for call to 'store'
    // CHECK: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments; 'U' is not deduced, write it, 'store<...>'; 'S' conforms to 'Put<{{i64|bool}}>' and 'Put<{{i64|bool}}>'
    var written = store<S, bool>(S { n: 7 })
    // CHECK-NOT: error
    return 0
}
