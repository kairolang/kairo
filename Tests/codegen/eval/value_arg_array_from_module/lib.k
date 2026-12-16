pub class <eval N: usize> Table {
    pub var data: [i32; N]
    pub eval fn Table(self, base: i32) {
        for var i: usize = 0; i < N; ++i {
            self.data[i] = base + i as i32
        }
    }
}

pub class <eval B: Table<3>> Reader {
    pub fn Reader(self) { }
    pub fn at(const self, i: usize) -> i32 {
        return B.data[i]
    }
}
