// Imported by use.k.
pub struct Cell {
    pub var row: i32
    pub var col: i32
    eval fn Cell(self, at: i32, width: i32) {
        self.row = 0
        var rest = at
        while rest >= width {
            rest -= width
            self.row += 1
        }

        self.col = match self.row {
            case 0 => rest
            case 1, 2 => clamp(rest, 3)
            default => 0
        }
    }
}

eval fn clamp(n: i32, top: i32) -> i32 {
    if n > top {
        return top
    }

    return n
}

pub class <eval C: Cell> Board {
    pub fn Board(self) { }
    pub fn at(const self) -> i32 {
        return C.row * 10 + C.col
    }
}

// operands that keep an order, and a place written after what it is indexed by
pub struct Mix {
    pub var a: i32
    pub var b: i32
    eval fn Mix(self, n: i32) {
        var xs: [i32; 3] = [4, 5, 6]
        var i:  usize    = 0
        xs[i]  = ++i as i32
        self.a = clamp(n, 3) + clamp(n, 9) * clamp(2, 5)
        self.b = xs[0] * 100 + xs[1]
    }
}

pub class <eval M: Mix> Pick {
    pub fn Pick(self) { }
    pub fn a(const self) -> i32 {
        return M.a
    }

    pub fn b(const self) -> i32 {
        return M.b
    }
}

pub fn here() -> Board<Cell(17, 10)> {
    return Board<Cell(17, 10)>()
}
