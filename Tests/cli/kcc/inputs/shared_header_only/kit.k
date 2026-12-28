pub class Person {
    pub var name: string
    pub var age:  i32

    pub fn Person(self, name: string, age: i32) {
        self.name = name
        self.age  = age
    }

    pub fn greet(const self) -> string {
        return f"hello {self.name}, {self.age}"
    }
}

pub fn word() -> string {
    return "hello"
}

pub fn long_word() -> string {
    return "a string that is longer than any inline buffer could hold"
}

pub fn numbers() -> [i32] {
    return [1, 2, 3]
}

pub fn words() -> [string] {
    return ["a", "bb", "a third word that does not fit in place"]
}

pub fn ages() -> {string: i32} {
    return {"ann": 30, "bob": 40}
}

pub fn find(n: i32) -> string? {
    if n < 0 {
        return null
    }

    return "found"
}

pub fn person() -> Person {
    return Person("ann", 30)
}

pub fn length(const s: string) -> usize {
    return s.size()
}
