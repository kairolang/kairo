// A vector that is the value of a C++ container.
//
// The walk does not follow what is read out of the container, so such a
// vector stays as it is (`Other::by_id`: the container keeps its type
// until it changes itself). A Kairo vector can be the value of an
// llvm::StringMap, though, and `Pins::by_dir` is only ever read or
// written whole, through `copy_all`. `released.tsv` records that a
// person read those uses: the vector inside the map converts with the
// rest of its class, and nothing at its uses changes.

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/StringRef.h"

fn copy_all(const xs: cxx::std::vector<u32>) -> cxx::std::vector<u32> {
    var out = cxx::std::vector<u32>()
    for x in xs {
        out.push_back(x)
    }

    return out
}

class Pins {
    var by_dir: llvm::StringMap<cxx::std::vector<u32>>

    fn Pins(self) = default

    pub fn set(self, dir: llvm::StringRef, const pin: cxx::std::vector<u32>) {
        self.by_dir[dir] = copy_all(pin)
    }

    pub fn get(self, dir: llvm::StringRef) -> cxx::std::vector<u32> {
        if self.by_dir.contains(dir) {
            return copy_all(self.by_dir[dir])
        }

        return cxx::std::vector<u32>()
    }
}

class Other {
    pub var by_id: llvm::StringMap<cxx::std::vector<u32>>

    fn Other(self) = default
}

pub fn main() -> i32 {
    var p = Pins()
    var v = cxx::std::vector<u32>()
    v.push_back(3)
    v.push_back(4)
    p.set(llvm::StringRef("a"), v)

    var o = Other()
    o.by_id[llvm::StringRef("k")].push_back(7)

    var ok = p.get(llvm::StringRef("a")).size() == 2
        && p.get(llvm::StringRef("b")).size() == 0
        && o.by_id[llvm::StringRef("k")].size() == 1
    if ok {
        return 0
    }

    return 1
}
