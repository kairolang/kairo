// the headers of both.k are read first: the import order is the test
import both
import alone
import bare

fn main() -> i32 {
    return both::from_both() + alone::from_alone() + bare::from_bare()
}
