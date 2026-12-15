import facts::{
    Ctx,
    Ops,
    facts_of,
}

pub class <T: type> Duck {
    pub var d: unsafe *T = &null

    pub fn Duck(self) { }

    pub fn through_pointer(self) -> i32 {
        return facts_of(self.d->sc)->copy_count()
    }

    pub fn by_value(self) -> i32 {
        var id  = self.d->sc->id
        var ops = Ops(self.d->sc)
        var f   = ops.form_of(id)
        return if (f.ok) => 1 else => 0
    }
}
