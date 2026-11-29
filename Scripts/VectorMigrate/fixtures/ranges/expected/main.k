// A vector LLVM takes a range of, which is no temp on its own: a helper
// fills it through a pointer parameter, so the parameter is of its class
// and every declaration of the class is written with one inline size.
//
// The size comes from the profile when that many elements fit inline
// (`few`: 16), and is the default when they do not (`many`: the profile
// saw hundreds, so the buffer spills to the heap whatever its size) or
// when nothing measured it (`unseen`).

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

fn put(argv: *llvm::SmallVector<u32, 16>, x: u32) {
    argv->push_back(x)
}

fn put_many(argv: *llvm::SmallVector<u32, 8>, x: u32) {
    argv->push_back(x)
}

fn put_unseen(argv: *llvm::SmallVector<u32, 8>, x: u32) {
    argv->push_back(x)
}

fn few() -> usize {
    var argv = llvm::SmallVector<u32, 16>()
    put(&argv, 1)
    put(&argv, 2)
    var view = llvm::ArrayRef<u32>(argv)
    return view.size()
}

fn many() -> usize {
    var argv = llvm::SmallVector<u32, 8>()
    for var i: u32 = 0; i < 20; ++i {
        put_many(&argv, i)
    }

    var view = llvm::ArrayRef<u32>(argv)
    return view.size()
}

fn unseen() -> usize {
    var argv = llvm::SmallVector<u32, 8>()
    put_unseen(&argv, 7)
    var view = llvm::ArrayRef<u32>(argv)
    return view.size()
}

pub fn main() -> i32 {
    if few() == 2 && many() == 20 && unseen() == 1 {
        return 0
    }

    return 1
}
