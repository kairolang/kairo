// Imported by param_assigned_through_value_other_file_run.k.

pub var ends: [i32; 3] = [0; 3]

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

@no_inline
pub fn sink(t: Tag) { }

pub fn assign(a: Tag, take: bool) {
    if take {
        sink(a)
    }

    a = Tag(0)
}
