// A '{' written on a later line than its header moves up to it. A comment
// between the two moves into the block. The ';' of a header with no body stays
// where a bare block follows it.
//
// RUN: %kfmt --stdout %s | diff -u %S/expected/brace_own_line.k -
// RUN: %kfmt --check %S/expected/brace_own_line.k

class Counter
{
    var n: i32

    pub fn get(self) -> i32 // about get

    // and more
    {
        return self.n
    }

    pub fn none(self) /* a block comment */
    { }
}

struct Point // about Point
{
    var x: i32
}

enum Color derives u8
{
    Red,
    Green,
}

fn loops(n: i32) -> i32
{
    var total = 0
    for i in 0..n
    {
        total += 1
    }
    while total < n // why

    {
        total += 1
    }
    if total == n // then
    {
        total += 1
    }
    else
    {
        total += 2
    }
    match total
    {
        case 0 // nothing to add
        {
            total = 1
        }
        default
        {
            total += 1
        }
    }
    unsafe
    {
        total += 1
    }
    var add = fn (x: i32) -> i32
    {
        return x + total
    }
    var sub = fn (x: i32) -> i32 // about sub
    {
        return x - total
    }
    return add(sub(total))
}

module inner
{
    fn f() -> i32
    {
        return 1
    }
}

fn bare() -> i32
{
    var n = 0
    fn later() -> i32;
    {
        n = 1
    }
    class Later;
    {
        n += 1
    }
    n += 1;
    return n
}
