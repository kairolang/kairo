// Naming conventions (variables.mdx): SC388W names the kind, the convention
// and the conforming spelling, once per declaration; the names a user does
// not choose stay silent, and -A / @no_warn silence the rest.
// RUN: { %kairo %s --type-check-only -W SC388 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC388W
// RUN: { %kairo %s --type-check-only -A SC388 2>&1 || true; } | %FileCheck %s --check-prefix=ALLOW --allow-empty
// ALLOW-NOT: SC388W

const max_size: i32 = 64
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'max_size' is not UPPER_SNAKE_CASE; the convention is 'MAX_SIZE'
const MAX_COUNT: i32 = 8
eval page_size = 4096
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'page_size' is not UPPER_SNAKE_CASE; the convention is 'PAGE_SIZE'
eval CACHE_LINE = 64
var GlobalCount: i32 = 0
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'GlobalCount' is not snake_case; the convention is 'global_count'
var _hidden_count: i32 = 0
var count2: i32 = 0

fn GetName() -> i32 {
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'GetName' is not snake_case; the convention is 'get_name'
    return 0
}

fn get_value(BadParam: i32) -> i32 {
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: parameter 'BadParam' is not snake_case; the convention is 'bad_param'
    var LocalValue = BadParam
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'LocalValue' is not snake_case; the convention is 'local_value'
    const local_limit = 3
    const LocalLimit = 3
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'LocalLimit' is not snake_case; the convention is 'local_limit'
    return LocalValue + local_limit + LocalLimit
}

struct http_server {
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: struct 'http_server' is not PascalCase; the convention is 'HttpServer'
    var Port: i32
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: field 'Port' is not snake_case; the convention is 'port'
}

struct HTTPServer {
    var port: i32
}

// A forward declaration is not a second report.
class lexer_state
class lexer_state {
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: class 'lexer_state' is not PascalCase; the convention is 'LexerState'
    var pos: i32
}

class Parser {
    var pos: i32
    const depth: i32

    pub fn Parser(self) {
        self.pos   = 0
        self.depth = 4
    }

    @move
    fn Parser(self, other: Self) = default

    fn op == (const self, const o: Parser) -> bool = true
    fn op finally(self) { }
    fn PeekAt(const self) -> i32
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'PeekAt' is not snake_case; the convention is 'peek_at'
    fn seek(self, NewPos: i32)
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: parameter 'NewPos' is not snake_case; the convention is 'new_pos'
}

// Out of line: reported at the declaration in the class, above, parameters
// included.
fn Parser::PeekAt(const self) -> i32 = self.pos
fn Parser::seek(self, NewPos: i32) {
    self.pos = NewPos
}

enum color_kind {
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: enum 'color_kind' is not PascalCase; the convention is 'ColorKind'
    Red,
    dark_green,
}

union raw_bits {
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: union 'raw_bits' is not PascalCase; the convention is 'RawBits'
    var as_u32: u32
    var as_f32: f32
}

interface shape_like {
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: interface 'shape_like' is not PascalCase; the convention is 'ShapeLike'
    fn Area(const self) -> f64
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'Area' is not snake_case; the convention is 'area'
}

type meters = f64
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: type alias 'meters' is not PascalCase; the convention is 'Meters'

fn <elem_t> first(x: elem_t) -> elem_t = x
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: generic parameter 'elem_t' is not PascalCase; the convention is 'ElemT'

fn <eval n: usize> scaled() -> usize = n * 2
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: generic parameter 'n' is not UPPER_SNAKE_CASE; the convention is 'N'

fn <T, eval N: usize> fill(x: T) -> T = x

static Limit: i32 = 1
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'Limit' is not snake_case; the convention is 'limit'
thread const worker_name: string = "w"
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'worker_name' is not UPPER_SNAKE_CASE; the convention is 'WORKER_NAME'

class Shape {
    fn Shape(self) = default
    @move
    fn Shape(self, other: Self) = default
    virtual fn Describe(const self) -> i32 { return 0 }
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'Describe' is not snake_case; the convention is 'describe'
    virtual fn op finally(self) { }
}

// The base names an override.
class Square derives Shape {
    override fn Describe(const self) -> i32 { return 1 }
}

class Lanes {
    eval Wide: i32 = 4
    // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'Wide' is not UPPER_SNAKE_CASE; the convention is 'WIDE'
}

// C spells these: silent, parameters of a bodiless one included.
ffi "c" fn GetEnvValue(KeyName: i32) -> i32

@no_warn(SC388W)
fn KeepThisName() { }

@export("kairo_naming_add")
fn ExportedAdd(a: i32, b: i32) -> i32 { return a + b }

fn main() -> i32 {
    var Label = match max_size {
        // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'Label' is not snake_case; the convention is 'label'
        case var Small where Small < 10 => 1
        // CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: binding 'Small' is not snake_case; the convention is 'small'
        default => 2
    }

    return Label + GetName() + get_value(1)
}
