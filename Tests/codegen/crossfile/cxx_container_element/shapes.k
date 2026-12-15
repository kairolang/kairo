// The records of main.k, in a file that sorts before their element's.

ffi "c++" import "optional"
ffi "c++" import "vector"

import token::Token

pub class Path {
    pub var segs: cxx::std::vector<Token>

    pub fn Path(self) = default
    @move fn Path(self, other: Self) = default
}

// The element is stored inside the container.
pub class Inline {
    pub var held: cxx::std::optional<Token>

    pub fn Inline(self) { }
}

pub class DefaultArg {
    pub var n: i32 = 4

    pub fn DefaultArg(self) { }
    pub fn count(self, p: Path = Path()) -> i32 {
        return self.n + p.segs.size() as i32
    }
}

pub enum Payload {
    Held { p: Path },
    Empty,
}

// No default constructor: `flag` has no value to assume.
pub struct Memberwise {
    var p:    Path
    var flag: bool
}

// The element reaches the vector through a type parameter.
pub class <T> Box {
    pub var v: cxx::std::vector<T>

    pub fn Box(self) = default
    @move fn Box(self, other: Self) = default
}

pub enum BoxPayload {
    Held { b: Box<Token> },
    Empty,
}

pub interface Remake {
    fn remake(const self) -> Self
}

extend Path impl Remake {
    pub fn remake(const self) -> Self {
        return Path()
    }
}

pub fn <T impl Remake> again(const t: T) -> i32 {
    var made = t.remake()
    return 1
}

// Link holds a Ring by value, so Ring comes first although its vector holds
// Links: the only order there is.
pub class Ring {
    pub var links: cxx::std::vector<Link>

    pub fn Ring(self) = default
    @move fn Ring(self, other: Self) = default
}

pub class Link {
    pub var ring: Ring

    pub fn Link(self) = default
    @move fn Link(self, other: Self) = default
}

pub fn payload() -> Payload {
    return Payload::Empty
}

pub fn box_payload() -> BoxPayload {
    return BoxPayload::Empty
}

pub fn memberwise() -> Memberwise {
    return Memberwise { p: Path(), flag: true }
}

pub fn link() -> Link {
    return Link()
}
