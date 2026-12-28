// The '{' of a declaration's body may stand on a later line than its header,
// past blank lines and comments. Each form is written once on the header's
// line and once below it.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %t.exe
// OK-NOT: error

fn same() -> i32 {
    return 1
}

fn next_line() -> i32
{
    return 1
}

fn blank_and_comments() -> i32 // about the function

// about the body

/* and a block comment */
{
    return 1
}

fn no_return_type()
{ }

static fn file_local() -> i32
{
    return 1
}

pub fn exported() -> i32
{
    return 1
}

inline fn inlined() -> i32
{
    return 1
}

fn <T> constrained(x: T) -> T
    requires true
{
    return x
}

fn guarded(x: i32) -> i32 where x > 0
{
    return x
}

fn guarded(x: i32) -> i32
{
    return 0
}

class SameClass { var a: i32 = 1 }

class NextClass
{
    var a: i32 = 1

    pub
    {
        fn get(self) -> i32
        {
            return self.a
        }
    }

    class Nested
    {
        var b: i32 = 1
    }
}

struct SameStruct { var a: i32 }

struct NextStruct
{
    var a: i32
}

union NextUnion
{
    var a: i32
    var b: u32
}

enum SameEnum { A, B }

enum NextEnum derives u8
{
    A,
    B,
}

enum Payload {
    Empty,
    Boxed
    {
        x: i32
    },
}

interface Named
{
    fn name(self) -> i32
    fn twice(self) -> i32
    {
        return 2
    }
}

interface Both derives Named
{ }

class <T> Holder
    requires true
{
    var v: T
}

class Impl impl Named
{
    fn name(self) -> i32
    {
        return 1
    }

    fn twice(self) -> i32
    {
        return 2
    }
}

extend SameStruct {
    fn same_get(self) -> i32 {
        return self.a
    }
}

extend NextStruct
{
    fn get(self) -> i32
    {
        return self.a
    }

    fn op +(self, o: NextStruct) -> NextStruct
    {
        return NextStruct{a: self.a + o.a}
    }
}

class Built {
    var a: i32

    fn Built(self, x: i32)
    {
        self.a = x
    }

    @move fn Built(self, other: Self) = default


    fn op finally(self)
    { }

    fn later(self) -> i32
}

fn Built::later(self) -> i32
{
    return self.a
}

module same_mod {
    pub fn f() -> i32 {
        return 1
    }
}

module next_mod
{
    pub fn f() -> i32
    {
        return 1
    }
}

module
{
    fn anonymous() -> i32
    {
        return 1
    }
}

pub
{
    fn grouped() -> i32
    {
        return 1
    }
}

eval
{
    const TEN: i32 = 10
}

ffi "c" fn c_linkage() -> i32
{
    return 1
}

fn main()
    -> i32
{
    fn local() -> i32
    {
        return 1
    }

    class Local
    {
        var a: i32 = 1
    }

    var sum = same() + next_line() + blank_and_comments() + file_local() + exported() + inlined()
    sum += constrained(1) + guarded(1) + local() + Local{}.a
    sum += SameClass{}.a + NextClass{}.get() + NextClass::Nested{}.b
    var a = SameStruct{a: 1}
    var b = NextStruct{a: 1}
    sum += a.same_get() + (b + b).get()
    sum += Impl{}.name() + Impl{}.twice()
    sum += same_mod::f() + next_mod::f() + anonymous() + grouped()
    var built = Built(1)
    sum += built.later() + c_linkage()
    no_return_type()
    return sum - 25
}
