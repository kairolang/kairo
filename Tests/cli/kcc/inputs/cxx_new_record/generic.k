// generic.k: `@cxx::new` / `@cxx::delete` of a type only the instance knows.
interface Blank {
    fn Blank(self)
}

pub fn <T impl Blank> new_one() -> unsafe *T { return @cxx::new T() }
pub fn <T> new_many(n: usize) -> unsafe *T { return @cxx::new [T; n] }
pub fn <T> delete_one(p: unsafe *T) { @cxx::delete p }
pub fn <T> delete_many(p: unsafe *T) { @cxx::delete [] p }
