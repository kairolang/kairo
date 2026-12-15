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

pub fn here() -> Board<Cell(17, 10)> {
    return Board<Cell(17, 10)>()
}
