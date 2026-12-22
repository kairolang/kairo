// second.h by itself is read first: the import order is the test
import bare
import alone
import both

fn main() -> i32 {
    return both::from_both() + alone::from_alone() + bare::from_bare()
}
