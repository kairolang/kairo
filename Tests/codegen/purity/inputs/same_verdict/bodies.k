// Bodies that keep a promise, in functions that make none, and what they use.

ffi "c++" import "pack.hh"

pub fn two() const -> i32 {
    return 2
}

extend string {
    @pure
    pub fn length(const self) -> usize {
        return self.size()
    }

    @pure
    pub fn op % (const self, n: usize) -> usize {
        return self.size() % n
    }
}

pub struct <T> Box {
    pub var value: i32 = two()
    pub var count: i32 = 1
}

pub struct Next {
    pub var first:  i32 = two()
    pub var second: i32 = first + 1
}

pub enum Color {
    Red,
    Green,
}

pub struct Limits {
    pub var ratio: f32      = 1.5
    pub var color: Color    = Color::Green
    pub var steps: [i32; 2] = [1, 3]
    pub var code:  i32      = Color::Green as i32
}

pub thread limits: Limits = Limits {}

pub eval WIDE: bool = true

pub var grid: [i32; 2] = [5, 6]

pub fn some() const -> i32? {
    return 4
}

pub enum Level derives i32 {
    Low  = 1,
    High = 2,
}

pub struct Chosen { pub var level: Level = two() as Level }

pub enum Shape {
    Dot,
    Circle { r: i32 },
}

pub struct Drawn {
    pub var shape: Shape = Shape::Circle { r: two() }
    pub var sides: i32   = 5
}

pub enum Season {
    Spring,
    Summer,
    Autumn,
}

pub fn circle() const -> Shape {
    return Shape::Circle { r: 3 }
}

pub struct Picked {
    pub var size: i32 = match Season::Summer {
        case .Spring => 1
        case .Summer => 2
        case .Autumn => 3
    }

    pub var radius: i32 = match circle() {
        case .Dot           => 0
        case .Circle(var r) => r
    }
}

pub struct Maybe {
    pub var given:  i32  = some() ?? 3
    pub var absent: bool = some() == null
}

@no_inline
pub fn receiver(const s: string) -> usize {
    return s.length()
}

@no_inline
pub fn operand(const s: string) -> usize {
    return s % 4
}

@no_inline
pub fn pack(n: i32) -> i32 {
    return first_of(n, 2)
}

@no_inline
pub fn generic_default() -> i32 {
    var b: Box<i32>
    return b.value
}

@no_inline
pub fn sibling_default() -> i32 {
    var n: Next
    return n.second
}

@no_inline
pub fn static_default() -> i32 {
    static l: Limits
    return l.steps[1] + l.code
}

@no_inline
pub fn static_variant() -> bool {
    static c: Color = Color::Green
    return c == Color::Green
}

@no_inline
pub fn static_constants() -> i32 {
    static at:     *i32 = &grid[1]
    static narrow: bool = !WIDE
    static step:   i32  = if WIDE => 4 else if !WIDE => 5 else => 6
    static code:   i32  = Color::Green as i32
    static none:   i32  = (!WIDE) as i32
    static back:   i32  = -(if WIDE => 3 else => 2)
    return if narrow => 0 else => *at + step + code + none + back
}

@no_inline
pub fn nullable_default() -> i32 {
    var m: Maybe
    return if m.absent => 0 else => m.given
}

@no_inline
pub fn cast_default() -> bool {
    var c: Chosen
    return c.level == Level::High
}

@no_inline
pub fn variant_default() -> i32 {
    var d: Drawn
    return d.sides
}

@no_inline
pub fn variant_body() -> i32 {
    var d = Drawn { shape: Shape::Circle { r: two() }, sides: 2 }
    return d.sides
}

@no_inline
pub fn match_default() -> i32 {
    var p: Picked
    return p.size + p.radius
}

@no_inline
pub fn static_address() -> bool {
    static at: usize = unsafe (&grid as usize)
    return at != 0
}

@no_inline
pub fn thread_default() -> f32 {
    return limits.ratio
}
