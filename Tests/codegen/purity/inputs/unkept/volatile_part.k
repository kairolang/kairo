pub struct Regs { pub var st: i32 }

pub struct Dev { pub var regs: volatile Regs }

@no_inline
pub fn plain(d: *Dev) -> i32 {
    return d->regs.st
}
