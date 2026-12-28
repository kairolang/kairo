/// builtin/base/iter.k

import base::copy::*
import base::intrinsics::*
import builtin::Null
import coro::generator::*

/// A source of items that are read one at a time with `next`. The adapters of
/// `std::iter`, such as `map`, take any type that meets it. A `for` loop does
/// not: it needs an `op in`.
///
/// \example
/// ```kairo
/// import std::io::println
///
/// struct Countdown { var left: i32 }
///
/// extend Countdown impl Iterator {
///     type Item = i32
///     fn next(self) -> i32? {
///         if self.left == 0 { return null }
///         self.left -= 1
///         return self.left + 1
///     }
/// }
///
/// fn main() {
///     var c = Countdown { left: 3 }
///     loop {
///         var n? = c.next()
///         if !n? { break }
///         println(f"{n}")   // 3, 2, 1
///     }
/// }
/// ```
pub interface Iterator {
    /// The type of an item.
    type Item
    /// The next item, or null at the end. A caller stops at the first null.
    fn next(self) -> Self::Item?
}

/// An iterator that also gives its items from the back.
pub interface DoubleEnded derives Iterator {
    /// The last item not given yet, or null when none is left.
    fn next_back(self) -> Self::Item?
}

/// An iterator that knows how many items are left.
pub interface ExactSize derives Iterator {
    /// The number of items `next` has still to give.
    fn remaining(const self) -> usize
}

/// An iterator whose items are pointers to `Target`, not to be written
/// through.
///
/// It is what `copied()` asks of a chain: `Item` is `*const Target`, which
/// the user of the bound states as
/// `requires __builtin_is_same<I::Item, *const I::Target>()`.
pub interface PointerItems derives Iterator {
    /// The type the items point to.
    type Target
}

/// Collections that are built from the items of an iterator.
pub interface <T> FromIterator {
    /// Builds the collection from the items `it` gives. `hint` is a lower bound
    /// on the item count, 0 when unknown.
    static fn <J impl Iterator> from_iter(it:   J,
                                          hint: usize) -> Self requires __builtin_is_same<J::Item, T>()
}

/// Every generator is an Iterator, so `iter(xs.lines()).map(...)` works.
///
/// `next` resumes the generator to its next `yield` and returns that value,
/// or null once the body has finished. Calling it again after the first
/// null resumes a finished coroutine, which is undefined: stop at the first
/// null, as a `for` loop does.
///
/// The value is moved out of the generator's frame. A `yield` of a
/// temporary loses nothing by it; a `yield` of one of the generator's own
/// variables leaves that variable moved-from when the generator resumes, as
/// a move-only item has to.
extend <T> Yield<T> impl Iterator {
    type Item = T
    fn next(self) -> T? {
        if self.resume() {
            return move(*self.current())
        }

        return null
    }
}
