// A library whose public functions return tuples, and one whose body prints them
pub fn made(n: i32) -> (i32, i64) = (n, 2)

pub fn three(n: i32) -> (i32, bool, i32) = (n, true, 4)

pub fn text(n: i32) -> string {
    return f"{made(n)}|{three(n)}"
}
