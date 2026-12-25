pub struct Regs { pub var st: i32 }

pub struct Dev { pub var regs: volatile Regs }

@pure
@no_inline
pub fn written(d: *Dev) -> i32 {
    return d->regs.st
}

@pure
@no_inline
pub fn of_a_parameter(x: volatile i32) -> i32 {
    return x
}

@pure
@no_inline
pub fn behind_a_pointer(p: *volatile Regs) -> i32 {
    return p->st
}

@no_inline
pub fn plain(d: *Dev) -> i32 {
    return d->regs.st
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
