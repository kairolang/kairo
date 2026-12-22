import other
import sqrt

pub fn risky0(k: i32) panic(other::Closed, sqrt::Bad) -> i32 {
    if k == 1 {
        panic sqrt::Bad()
    }

    if k == 2 {
        panic other::Closed()
    }

    return k
}

pub fn risky1(k: i32) panic(other::Closed, sqrt::Worse) -> i32 {
    if k == 1 {
        panic sqrt::Worse()
    }

    if k == 2 {
        panic other::Closed()
    }

    return k
}

pub fn risky2(k: i32) panic(other::Closed, sqrt::Lost) -> i32 {
    if k == 1 {
        panic sqrt::Lost()
    }

    if k == 2 {
        panic other::Closed()
    }

    return k
}
