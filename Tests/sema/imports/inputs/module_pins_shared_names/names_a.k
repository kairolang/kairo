module names

pub fn local_a() -> i32 {
    class Box {
        pub var n: i32 = 1

        pub fn get(self) -> i32 {
            return self.n
        }
    }

    return Box().get()
}

pub fn pick(x: i32, by: i32 = 10) -> i32 {
    return x + by
}

extend i32 {
    pub fn a_up(self) -> i32 {
        return self + 100
    }
}
