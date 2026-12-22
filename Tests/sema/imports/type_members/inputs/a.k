pub enum Col {
    Red,
    Green,
}

pub class Box {
    pub static fn make() -> i32 {
        return 3
    }
}

pub module inner {
    pub enum Deep {
        Low,
        High,
    }
}
