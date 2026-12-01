// Tests/cli/driver/incremental_shared_extern_order.k: the generic, in the
// lower root.
pub class <T> Box {
    pub var v: T

    pub fn Box(self, v: T) {
        self.v = v
    }

    pub fn get(self) -> T {
        return self.v
    }
}
