// Naming conventions (variables.mdx): SC388W names the kind, the convention
// and the conforming spelling, once per declaration, and carries the rename
// of the declaration and of every name in the file bound to it as fix-its;
// the names a user does not choose stay silent, and -A / @no_warn silence
// the rest.
// RUN: { %kairo %s --type-check-only -W SC388 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC388W
// RUN: { %kairo %s --type-check-only -A SC388 2>&1 || true; } | %FileCheck %s --check-prefix=ALLOW --allow-empty
// ALLOW-NOT: SC388W

const max_size: i32 = 64
// CHECK: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'max_size' is not UPPER_SNAKE_CASE; the convention is 'MAX_SIZE'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{10:7-10:15}:"MAX_SIZE"
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{181:23-181:31}:"MAX_SIZE"
const MAX_COUNT: i32 = 8
eval page_size = 4096
// CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'page_size' is not UPPER_SNAKE_CASE; the convention is 'PAGE_SIZE'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{15:6-15:15}:"PAGE_SIZE"
eval CACHE_LINE = 64
// Declared once, used twice: three edits.
var GlobalCount: i32 = 0
// CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'GlobalCount' is not snake_case; the convention is 'global_count'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{20:5-20:16}:"global_count"
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{180:5-180:16}:"global_count"
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{180:19-180:30}:"global_count"
var _hidden_count: i32 = 0
var count2: i32 = 0

fn GetName() -> i32 {
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'GetName' is not snake_case; the convention is 'get_name'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{28:4-28:11}:"get_name"
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{192:20-192:27}:"get_name"
    return 0
}

fn get_value(BadParam: i32) -> i32 {
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: parameter 'BadParam' is not snake_case; the convention is 'bad_param'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{35:14-35:22}:"bad_param"
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{39:22-39:30}:"bad_param"
    var LocalValue = BadParam
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'LocalValue' is not snake_case; the convention is 'local_value'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{39:9-39:19}:"local_value"
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{47:12-47:22}:"local_value"
    const local_limit = 3
    // 'local_limit' is taken: no fix-it.
    const LocalLimit = 3
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'LocalLimit' is not snake_case; the convention is 'local_limit'
    return LocalValue + local_limit + LocalLimit
}

struct http_server {
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: struct 'http_server' is not PascalCase; the convention is 'HttpServer'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{50:8-50:19}:"HttpServer"
    var Port: i32
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: field 'Port' is not snake_case; the convention is 'port'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{53:9-53:13}:"port"
}

struct HTTPServer {
    var listen_port: i32
}

// A forward declaration is not a second report; the rename covers it.
class lexer_state
class lexer_state {
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: class 'lexer_state' is not PascalCase; the convention is 'LexerState'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{63:7-63:18}:"LexerState"
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{64:7-64:18}:"LexerState"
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
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'PeekAt' is not snake_case; the convention is 'peek_at'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{85:8-85:14}:"peek_at"
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{98:12-98:18}:"peek_at"
    fn seek(self, NewPos: i32)
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: parameter 'NewPos' is not snake_case; the convention is 'new_pos'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{89:19-89:25}:"new_pos"
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{99:23-99:29}:"new_pos"
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{100:16-100:22}:"new_pos"
}

// Out of line: reported at the declaration in the class, above, parameters
// included; the rename covers the definition.
fn Parser::PeekAt(const self) -> i32 = self.pos
fn Parser::seek(self, NewPos: i32) {
    self.pos = NewPos
}

enum color_kind {
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: enum 'color_kind' is not PascalCase; the convention is 'ColorKind'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{103:6-103:16}:"ColorKind"
    Red,
    dark_green,
}

union raw_bits {
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: union 'raw_bits' is not PascalCase; the convention is 'RawBits'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{110:7-110:15}:"RawBits"
    var as_u32: u32
    var as_f32: f32
}

interface shape_like {
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: interface 'shape_like' is not PascalCase; the convention is 'ShapeLike'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{117:11-117:21}:"ShapeLike"
    fn Area(const self) -> f64
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'Area' is not snake_case; the convention is 'area'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{120:8-120:12}:"area"
}

type meters = f64
// CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: type alias 'meters' is not PascalCase; the convention is 'Meters'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{125:6-125:12}:"Meters"

fn <elem_t> first(x: elem_t) -> elem_t = x
// CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: generic parameter 'elem_t' is not PascalCase; the convention is 'ElemT'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{129:5-129:11}:"ElemT"
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{129:22-129:28}:"ElemT"
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{129:33-129:39}:"ElemT"

fn <eval n: usize> scaled() -> usize = n * 2
// CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: generic parameter 'n' is not UPPER_SNAKE_CASE; the convention is 'N'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{135:10-135:11}:"N"
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{135:40-135:41}:"N"

fn <T, eval SIZE: usize> fill(x: T) -> T = x

static Limit: i32 = 1
// CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'Limit' is not snake_case; the convention is 'limit'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{142:8-142:13}:"limit"
thread const worker_name: string = "w"
// CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'worker_name' is not UPPER_SNAKE_CASE; the convention is 'WORKER_NAME'
// CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{145:14-145:25}:"WORKER_NAME"

class Shape {
    fn Shape(self) = default
    @move
    fn Shape(self, other: Self) = default
    // The override below follows this name: no fix-it.
    virtual fn Describe(const self) -> i32 { return 0 }
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'Describe' is not snake_case; the convention is 'describe'
    virtual fn op finally(self) { }
}

// The base names an override.
class Square derives Shape {
    override fn Describe(const self) -> i32 { return 1 }
}

class Lanes {
    eval Wide: i32 = 4
    // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'Wide' is not UPPER_SNAKE_CASE; the convention is 'WIDE'
    // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{165:10-165:14}:"WIDE"
}

// C spells these: silent, parameters of a bodiless one included.
ffi "c" fn GetEnvValue(KeyName: i32) -> i32

@no_warn(SC388W)
fn KeepThisName() { }

@export("kairo_naming_add")
fn ExportedAdd(a: i32, b: i32) -> i32 { return a + b }

fn main() -> i32 {
    GlobalCount = GlobalCount + 1
    var Label = match max_size {
        // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'Label' is not snake_case; the convention is 'label'
        // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{181:9-181:14}:"label"
        // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{192:12-192:17}:"label"
        case var Small where Small < 10 => 1
        // CHECK-NEXT: naming_conventions.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: binding 'Small' is not snake_case; the convention is 'small'
        // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{185:18-185:23}:"small"
        // CHECK-NEXT: fix-it:"{{.*}}naming_conventions.k":{185:30-185:35}:"small"
        default => 2
    }

    return Label + GetName() + get_value(1)
}
