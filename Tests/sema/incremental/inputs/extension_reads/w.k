import lib::*

extend R {
    pub fn name(self) -> i32 {
        return 1
    }

    pub fn op == (const self, const o: Self) -> bool {
        return self.a == o.a
    }
}

extend X {
    pub type Item = i32
}

extend C {
    pub fn <> m<i32>(self) -> i32 {
        return 5
    }
}

extend D {
    pub fn nam(self) -> i32 {
        return 1
    }
}
