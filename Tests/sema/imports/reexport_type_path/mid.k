// The module under test: what it declares, what it re-exports with
// `pub import inner::*`, a module it re-exports by name, and a private
// import that is not surface.

pub import inner::*
pub import nested
import secret::*

pub class Own {
    pub var v: i32 = 0
}
