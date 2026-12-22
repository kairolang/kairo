module names

pub fn local_b() -> i32 {
    class Box {
        pub var n: i64 = 2

        pub fn get(self) -> i32 {
            return self.n as i32
        }
    }

    return Box().get()
}

pub fn pick(x: f64, by: i32 = 20) -> i32 {
    return (x as i32) + by
}

extend i32 {
    pub fn b_up(self) -> i32 {
        return self + 200
    }
}
