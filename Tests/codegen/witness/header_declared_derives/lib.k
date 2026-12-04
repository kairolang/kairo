pub interface <T> Container {
    fn get(const self) -> i32
}

pub interface <T> Sub derives Container<T> {
    fn more(const self) -> i32
}

// Declared as Sub only, generic: one partial for Sub and one for the
// Container it derives.
pub struct <E> Wrap {
    pub var item: E
}

extend <E> Wrap<E> impl Sub<E> {
    pub fn get(const self) -> i32 = 1
    pub fn more(const self) -> i32 = 2
}

// Declared as Sub only, concrete.
pub struct Flat {
    pub var x: i32
}

extend Flat impl Sub<i32> {
    pub fn get(const self) -> i32 = self.x
    pub fn more(const self) -> i32 = 4
}

pub fn <T impl Container<i32>> one(a: T) -> i32 {
    return a.get()
}
