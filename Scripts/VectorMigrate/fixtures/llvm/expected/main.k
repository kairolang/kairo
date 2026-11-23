ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

/// How many of `names` are not empty.
fn filled(const names: llvm::ArrayRef<llvm::StringRef>) -> usize {
    var view         = llvm::ArrayRef<llvm::StringRef>(names)
    var count: usize = 0
    for var i: usize = 0; i < view.size(); ++i {
        if !names[i].empty() {
            count += 1
        }
    }

    return count
}

pub fn main() -> i32 {
    // LLVM: its element is a view, and an ArrayRef is taken of it.
    var names = llvm::SmallVector<llvm::StringRef, 8>()
    names.push_back(llvm::StringRef("a"))
    names.push_back(llvm::StringRef(""))
    names.push_back(llvm::StringRef("c"))

    // LLVM: an ArrayRef is taken of it.
    var ids = llvm::SmallVector<u32, 8>()
    ids.push_back(3)
    ids.push_back(4)
    var view = llvm::ArrayRef<u32>(ids)

    if filled(llvm::ArrayRef<llvm::StringRef>(names)) == 2 && view.size() == 2 && ids.back() == 4 {
        return 0
    }

    return 1
}
