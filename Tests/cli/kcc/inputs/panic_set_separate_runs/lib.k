import other
import sqrt

pub fn risky0(k: i32) panic(sqrt::Bad, other::Closed) -> i32 {
    if k == 1 {
        panic sqrt::Bad()
    }

    if k == 2 {
        panic other::Closed()
    }

    return k
}

pub fn risky1(k: i32) panic(sqrt::Worse, other::Closed) -> i32 {
    if k == 1 {
        panic sqrt::Worse()
    }

    if k == 2 {
        panic other::Closed()
    }

    return k
}

pub fn risky2(k: i32) panic(sqrt::Lost, other::Closed) -> i32 {
    if k == 1 {
        panic sqrt::Lost()
    }

    if k == 2 {
        panic other::Closed()
    }

    return k
}

pub fn risky3(k: i32) panic(sqrt::Torn, other::Closed) -> i32 {
    if k == 1 {
        panic sqrt::Torn()
    }

    if k == 2 {
        panic other::Closed()
    }

    return k
}
