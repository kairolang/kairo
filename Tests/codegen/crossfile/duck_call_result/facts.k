pub class Facts {
    pub var n: i32 = 4

    pub fn Facts(self) { }
    pub fn copy_count(const self) -> i32 {
        return self.n
    }
}

pub class Form {
    pub var ok: bool = true
}

pub class Ctx {
    pub var id: i32 = 1

    pub fn Ctx(self) { }
}

pub class Ops {
    pub var id: i32 = 0

    pub fn Ops(self, c: *Ctx) {
        self.id = c->id
    }
}

extend Ops {
    pub fn form_of(const self, id: i32) -> Form {
        return Form{}
    }
}

var facts: Facts = Facts()

pub fn facts_of(c: *Ctx) -> *Facts {
    return &facts
}
