pub fn <T impl Ord> bigger(a: T, b: T) -> bool {
    return a > b
}

pub fn <T impl Ord> order(a: T, b: T) -> i32 {
    return match a <=> b {
        case .Less => -1
        case .Equal => 0
        case .Greater => 1
    }
}

pub fn <T> wide(a: T, n: i32, m: i64) -> i32 {
    return match n <=> m {
        case .Less => -1
        case .Equal => 0
        case .Greater => 1
    }
}
