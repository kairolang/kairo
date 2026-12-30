pub ffi "c++" import "equation.hh"

pub interface Number {
    eval(maybe) fn op-(const self, const other: self) -> self
    eval(maybe) fn op*(const self, const other: self) -> self
    eval(maybe) fn op/(const self, const other: self) -> self
    eval(maybe) fn op==(const self, const other: self) -> bool
}

pub class <T impl Number> Secant derives Equation<T> {
    pub eval(maybe) fn Secant(self) = default

    pub override eval(maybe) fn solve(const self, a: T, b: T) -> T {
        var x0 = a
        var x1 = b

        for _ in 0..64 {
            const y0 = self.f(x0)
            const y1 = self.f(x1)
            if y0 == y1 {
                break
            }

            const next = x1 - y1 * (x1 - x0) / (y1 - y0)
            x0 = x1
            x1 = next
        }

        return x1
    }
}
