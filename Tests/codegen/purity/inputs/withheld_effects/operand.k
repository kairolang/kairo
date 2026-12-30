pub var operands: i32 = 0

pub class Operand {
    pub var x: i32
    pub fn Operand(self, x: i32) {
        self.x = x
    }

    @copy pub fn Operand(self, const o: Self) {
        self.x = o.x
        operands += 1
    }

    @pure pub fn op + (const self, o: Operand) -> i32 {
        return self.x + o.x
    }
}
