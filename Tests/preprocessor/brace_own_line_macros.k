// The '{' of a macro body, and of a module block that scopes macros, may
// stand on a later line than its head.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %t.exe
// OK-NOT: error

macro same! {
    1
}

macro next!
{
    1
}

macro twice!(x) // why

// and why not
{
    (x + x)
}

module scoped
{
    pub macro inner!
    {
        1
    }

    pub fn f() -> i32
    {
        return inner!
    }
}

eval
{
    macro grouped!
    {
        1
    }
}

fn main() -> i32 {
    return same! + next! + twice!(1) + scoped::f() + grouped! - 6
}
