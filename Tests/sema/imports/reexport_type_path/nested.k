// Re-exported by name from mid.k (`pub import nested`): reached as
// `mid::nested::Deep`. Its own `pub import inner::*` makes `Box` reachable
// as `mid::nested::Box` too.

pub import inner::*

pub class Deep {
    pub var v: i32 = 0
}
