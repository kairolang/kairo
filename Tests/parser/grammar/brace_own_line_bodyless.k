// A declaration without a body stays one unless the next token after the
// line breaks is '{': then the '{' opens its body. In a script, a bare block
// written under such a declaration is therefore the declaration's body.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %t.exe
// OK-NOT: error

// Forward declarations followed by something else stay forward declarations.
class Later
struct Other
fn later(x: i32) -> i32

fn later(x: i32) -> i32 {
    return x
}

class Later { var a: i32 = 2 }
struct Other { var b: i32 }

// The '{' below a head is its body, not a block of the script.
class Empty

{
    var a: i32 = 3
}

fn twice(x: i32) -> i32

// a comment between
{
    return x + x
}

// A block under anything that is not a header is a block of its own.
var total = 0
{
    total = later(1) + Later{}.a + Empty{}.a + twice(2)
}

// A head's operand never runs on into the block under it.
var n = 0
var flag = true
match n
{
    default { total += 1 }
}
if flag
{
    total += 1
}
for i in 0..n + 1
{
    total += 1
}
assert total == 13
