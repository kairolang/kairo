pub enum Level {
    Low,
    High,
}

pub enum Event {
    Quit,
    Key { code: i32 },
}
