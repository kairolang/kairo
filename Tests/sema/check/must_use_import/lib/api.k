pub class Box {
    pub var n: i32 = 0

    @must_use
    pub fn bump(self) -> i32 {
        return 1
    }
}

@must_use
pub fn load() -> i32 {
    return 2
}

pub fn quiet() -> i32 {
    return 3
}
