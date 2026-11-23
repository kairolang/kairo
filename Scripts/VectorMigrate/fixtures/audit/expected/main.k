// The survey files next to the tool's own verdicts (see args). Each
// vector has its own element type, which is how a survey row names it.
//
//   seen    survey: kairo-set, a container the tool does not write (MANUAL)
//   kept    survey: keep-c++ (KEEP)
//   small   survey: llvm::SmallVector (LLVM)
//   walked  survey: kairo-vector, but its iterator has no Kairo spelling
//   agreed  survey: kairo-vector, and the tool converts it: no DISAGREE
//   open    survey: unsure, which is no verdict: no DISAGREE
//   late    the deferred list gives a reason a flow class does not answer

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

class Index {
    pub var seen: cxx::std::vector<u64>

    fn Index(self) = default
}

pub fn main() -> i32 {
    var index = Index()
    index.seen.push_back(1)

    var kept = cxx::std::vector<u32>()
    kept.push_back(2)

    var small = llvm::SmallVector<u16, 8>()
    small.push_back(3)

    var walked = cxx::std::vector<u8>()
    walked.push_back(4)
    var it = walked.begin()

    var agreed: [i32]
    agreed.push(5)

    var open: [i64]
    open.push(6)

    var late = cxx::std::vector<i16>()
    late.push_back(7)

    var ok = index.seen.size() == 1
        && kept.size() == 1
        && small.size() == 1
        && *it == 4
        && agreed.size() == 1
        && open.size() == 1
        && late.size() == 1
    if ok {
        return 0
    }

    return 1
}
