// What main.cpp reaches into: a `T?` result and a `string` field.
pub fn find(x: i32) -> i32? {
    if x > 0 { return x }
    return null
}

pub class Account {
    pub var owner: string
}
