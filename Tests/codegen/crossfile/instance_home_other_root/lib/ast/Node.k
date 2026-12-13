// A second search root (-I %S/lib). use_foo's call ranks both `pick`
// candidates, which names `*Foo?` in this TU; the losing candidate is never
// emitted, so this TU never defines the nullable instance.

pub class Foo {
    pub var x: i32
}

pub fn <T> pick(p: *T?) -> i32 {
    return 1
}

pub fn <T> pick(p: *T) -> i32 {
    return 2
}

pub fn use_foo(f: *Foo) -> i32 {
    return pick<Foo>(f)
}
