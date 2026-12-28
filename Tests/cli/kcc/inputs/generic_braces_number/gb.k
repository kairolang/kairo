struct <T> G { pub var v: T; pub var k: i32 }
struct <T> G<*T> { pub var v: *T; pub var k: T }

struct <T> F { pub var v: T; pub var k: f64 }
struct <T> F<*T> { pub var v: *T; pub var k: T }

pub fn <T> seven(t: T) -> G<T> {
    return G<T> { v: t, k: 7 }
}

pub fn <T> sum(t: T) -> G<T> {
    return G<T> { v: t, k: 1 + 2 }
}

pub fn <T> half(t: T) -> F<T> {
    return F<T> { v: t, k: 0.5 }
}

pub fn <T> halves(t: T) -> F<T> {
    return F<T> { v: t, k: 0.5 + 0.5 }
}

pub fn <T> minus(t: T) -> F<T> {
    return F<T> { v: t, k: -0.5 }
}

pub fn zero() -> f256 {
    return 0.0
}
