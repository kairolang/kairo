// A path to a module the file does not import is also a type: uses in a
// type and in an expression count together, and `self::` shortens to the
// module's own name.

fn width(p: self::lib::shapes::Point) -> i32 {
    return p.x
}

fn main() -> i32 {
    var p: self::lib::shapes::Point = self::lib::shapes::make(3)
    return width(p) + self::lib::shapes::twice(1) - 5
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: type_position.k:11:23: warning [R079W]: 'self::lib::shapes' is named by its full path 4 times in this file, with no import of it
// CHECK: fix-it:"{{.*}}type_position.k":{3:{{[0-9]+}}-3:{{[0-9]+}}}:"\n\nimport self::lib::shapes"
// CHECK: fix-it:"{{.*}}type_position.k":{5:13-5:24}:""
// CHECK: fix-it:"{{.*}}type_position.k":{10:12-10:23}:""
// CHECK: fix-it:"{{.*}}type_position.k":{10:39-10:50}:""
// CHECK: fix-it:"{{.*}}type_position.k":{11:23-11:34}:""
// CHECK: type_position.k:5:13: note [R079N]: named by its full path here
// CHECK: type_position.k:10:12: note [R079N]: named by its full path here
// CHECK: type_position.k:10:39: note [R079N]: named by its full path here
