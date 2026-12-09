// The module transitive.k imports: no line of its own. Its record points at
// a record of wide_line.k, which has one.

import self::wide_line

pub struct W {
    pub var s: *wide_line::S
}
