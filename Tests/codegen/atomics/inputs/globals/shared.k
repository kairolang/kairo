fn first() -> i64 {
    return 40
}

pub var total: atomic i64      = first()
pub var marks: [atomic i32; 2] = [1, 2]

pub fn read_total() -> i64 {
    return total
}
