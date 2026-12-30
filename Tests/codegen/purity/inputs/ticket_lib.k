var _count = 0

fn next_number() -> i32 {
    _count += 1
    return _count
}

pub struct Ticket { pub var number: i32 = next_number() }

pub fn taken() -> i32 {
    return _count
}
