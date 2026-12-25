// A class of another file whose methods give 'self' a new value, or leave it
// (param_renewed_operand_run.k).

pub var ends: [i32; 8] = [0; 8]

pub class Tag {
    pub var id:   i32
    pub var uses: i32 = 0

    pub fn Tag(self, id: i32) {
        self.id = id
    }

    @move pub fn Tag(self, other: Self) = default

    pub fn op finally(self) {
        ends[self.id as usize] += 1
    }

    pub fn renew(self) {
        self.renew_now()
    }

    fn renew_now(self) {
        var y = Tag(2)
        self = y
    }

    pub fn use(self) {
        self.uses += 1
    }
}
