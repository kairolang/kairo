// `@create T(args)` builds a T through a generic function, so the walk
// does not see which constructor takes the arguments.
//
// The text does: `@create Owner(given)` names `Owner`, and `Owner` has
// one constructor that takes a vector as its one argument, so `given` is
// tied to its parameter and the class converts. `Keeper` takes its
// vector by value: C++ copied the argument there, so the argument gets
// `.copy()`, or the Kairo vector would be moved out of `kept`, which is
// read afterwards. `Either` has two constructors that take a vector
// there: the text cannot choose, and its vectors stay as they are.

ffi "c++" import "vector"

class Owner {
    pub var ids: cxx::std::vector<u32>

    fn Owner(self, const ids: cxx::std::vector<u32>) {
        self.ids = ids
    }
}

class Keeper {
    pub var ids: cxx::std::vector<u32>

    fn Keeper(self, ids: cxx::std::vector<u32>) {
        self.ids = ids
    }
}

class Either {
    pub var ids: cxx::std::vector<u32>

    fn Either(self, const ids: cxx::std::vector<u32>) {
        self.ids = ids
    }

    fn Either(self, const wide: cxx::std::vector<u64>) {
        for x in wide {
            self.ids.push_back(x as u32)
        }
    }
}

pub fn main() -> i32 {
    var given = cxx::std::vector<u32>()
    given.push_back(8)
    var *owner = @create Owner(given)
    var owned  = owner->ids.size()
    @destroy owner

    var kept = cxx::std::vector<u32>()
    kept.push_back(5)
    var *keeper = @create Keeper(kept)
    var both    = keeper->ids.size() + kept.size()
    @destroy keeper

    var other = cxx::std::vector<u32>()
    other.push_back(9)
    var *either = @create Either(other)
    var held    = either->ids.size()
    @destroy either

    if owned == 1 && held == 1 && both == 2 {
        return 0
    }

    return 1
}
