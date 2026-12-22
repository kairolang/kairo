import types::{
    Far,
    To,
}

extend Far impl To<i64> {
    pub fn get(self) -> i64 {
        return self.n + 1
    }
}
