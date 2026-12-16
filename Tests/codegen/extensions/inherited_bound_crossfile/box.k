// Corpus for main.k: a bounded generic class and its interface.

pub interface Loud {
    fn loud(const self) -> i32
}

pub class <T impl Loud> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }
}
