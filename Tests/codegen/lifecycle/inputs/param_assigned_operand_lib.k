// Functions of another file that take a value and may give the parameter a new
// one (param_assigned_operand_other_file_run.k).

pub var ends: [i32; 8] = [0; 8]

pub class Tag {
    pub var id: i32

    pub fn Tag(self, id: i32) {
        self.id = id
    }

    @move pub fn Tag(self, other: Self) = default

    pub fn op finally(self) {
        ends[self.id as usize] += 1
    }
}

pub fn sets(x: Tag, c: bool) {
    x = Tag(0)
}

pub fn keeps(x: Tag, c: bool) { }
