pub class Log {
    pub var n: usize = 0

    pub fn Log(self) = default

    pub fn add_all(self, const xs: [u32]) {
        self.n += xs.size()
    }
}
