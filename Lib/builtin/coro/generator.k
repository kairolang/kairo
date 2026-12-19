/// --- The Kairo Project ----------------- Lib/builtin/coro/generator.k --- ///
///
///   The Yield lang item (a generator) and its promise type, YieldPromise.
///   One file: each names the other. The file is not `yield.k` because
///   `yield` is a keyword. PanicYield, the generator that may panic, and its
///   promise follow the same shape.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "coroutine"

import base::copy::*
import builtin::Null
import coro::suspend::*

/// The coroutine promise behind a generator: coroutine plumbing for `Yield<T>`.
///
/// `yield v` is lowered to `yield_value`, which records the address of `v` in `cur`. The compiler
/// and the coroutine machinery call the other members; user code does not.
pub class <T> YieldPromise {
    /// The address of the most recently yielded value; valid until the generator resumes.
    ///
    /// Raw: it points into the suspended frame, and it is null until the first `yield`.
    pub var cur: unsafe *T

    /// Builds the `Yield<T>` handle for this coroutine's frame.
    pub inline fn get_return_object(self) -> Yield<T> {
        unsafe {
            return Yield<T>(
                __builtin_coro_promise(
                    &self as unsafe *void,
                    alignof(Self) as i32,
                    true,
                ),
            )
        }
    }

    /// What a generator returns when its frame cannot be allocated: it traps.
    ///
    /// Its presence is what matters. With it declared, the frame is allocated
    /// through the non-throwing allocator and the result tested,
    /// where otherwise the throwing one is called, which in a function that
    /// cannot unwind needs a landing pad and pulls the exception runtime
    /// into every program that holds a generator.
    pub static inline fn get_return_object_on_allocation_failure() -> Yield<T> {
        __builtin_trap()
    }

    /// Suspends at the start, so nothing runs until the first `resume()`.
    pub inline fn initial_suspend(self) -> Suspend {
        return Suspend {}
    }

    /// Suspends at the end, keeping the frame alive so `Yield` can destroy it.
    @no_unwind pub inline fn final_suspend(self) -> Suspend {
        return Suspend {}
    }

    /// Handles `yield v`: records the address of `v` and suspends.
    ///
    /// ### Parameters
    /// - `v`: Taken `@inout`: the reader sees the generator's own value, not a copy.
    pub inline fn yield_value(self, @inout v: T) -> Suspend {
        self.cur = unsafe &v
        return Suspend {}
    }

    /// Handles `yield e` of a temporary (`yield i * i`, `yield (a, b)`, a value converted to `T`):
    /// records its address and suspends.
    ///
    /// ### Parameters
    /// - `v`: Taken `@move`: the temporary lives to the end of the full `yield`
    ///   expression, which spans the suspension, so the reader sees it until the next
    ///   resume. `@inout` alone cannot bind a temporary.
    pub inline fn yield_value(self, @move v: T) -> Suspend {
        self.cur = unsafe &v
        return Suspend {}
    }

    /// Handles falling off the end of the generator body.
    pub inline fn return_void(self) { }
    /// Traps (`__builtin_trap`): generators do not propagate exceptions.
    pub inline fn unhandled_exception(self) {
        __builtin_trap()
    }
}

/// The handle a generator function returns: the `Yield` lang item, the target of `yield`.
///
/// A function containing `yield` returns one; a `for` loop over it drives `resume()` and reads
/// `current()`. Move-only; destroying the handle destroys the coroutine frame.
///
/// See `YieldPromise`.
pub class <T> Yield {
    /// The promise type the coroutine machinery looks up.
    pub type promise_type = YieldPromise<T>

    var frame: unsafe *void

    /// Wraps a coroutine frame; called by `YieldPromise::get_return_object`.
    pub inline fn Yield(self, f: unsafe *void) {
        self.frame = f
    }

    @no_unwind @move inline fn Yield(self, other: Self) {
        self.frame  = other.frame
        other.frame = &null
    }

    @no_unwind inline fn op finally(self) {
        unsafe {
            if self.frame != &null {
                __builtin_coro_destroy(self.frame)
            }
        }
    }

    /// Resumes the generator to its next `yield`. Returns false once the body has finished, true
    /// when
    /// `current()` holds a new value.
    ///
    /// **Note:** Resuming a finished generator is undefined in the coroutine model; stop at the
    /// first false.
    pub inline fn resume(self) -> bool {
        unsafe {
            __builtin_coro_resume(self.frame)
            return !__builtin_coro_done(self.frame)
        }
    }

    /// Returns a pointer to the most recently yielded value.
    ///
    /// Valid only after `resume()` returned true and until the next `resume()` call.
    pub inline fn current(self) -> *T {
        unsafe {
            var p = __builtin_coro_promise(self.frame, alignof(YieldPromise<T>) as i32, false) as unsafe *YieldPromise<T>
            return p->cur as *T
        }
    }
}

/// What a generator that may panic gives for its last suspension: the address of its error.
///
/// The compiler spells `co_yield PanicGiven(...)` for a `panic` in the body, over an error that
/// is a temporary of that `co_yield`, so it lives in the coroutine frame until the frame is
/// destroyed. User code does not name it.
pub class PanicGiven {
    pub var at: unsafe *void

    pub inline fn PanicGiven(self, a: unsafe *void) {
        self.at = a
    }
}

/// The coroutine promise behind a generator that may panic: `YieldPromise` with a place for the
/// error.
///
/// `E...` are the error types of the generator's panic set. A `panic` in the body is lowered to
/// a last `yield_value` of a `PanicGiven`, which records the address of the error in `err`; the
/// compiler moves it out through `PanicYield::take_error_address`. The compiler and the
/// coroutine machinery call the members; user code does not.
pub class <T, ...E> PanicYieldPromise {
    /// The address of the most recently yielded value; valid until the generator resumes.
    ///
    /// Raw: it points into the suspended frame, and it is null until the first `yield`.
    pub var cur: unsafe *T
    /// The address of the error the generator stopped on; null while it has none.
    pub var err: unsafe *void = &null
    /// The generator finished or its error was taken: it is never resumed again.
    pub var ended: bool = false

    /// Builds the `PanicYield<T, E...>` handle for this coroutine's frame.
    pub inline fn get_return_object(self) -> PanicYield<T, E...> {
        unsafe {
            return PanicYield<T, E...>(
                __builtin_coro_promise(
                    &self as unsafe *void,
                    alignof(Self) as i32,
                    true,
                ),
            )
        }
    }

    /// What a generator returns when its frame cannot be allocated: it traps (see
    /// `YieldPromise::get_return_object_on_allocation_failure`).
    pub static inline fn get_return_object_on_allocation_failure() -> PanicYield<T, E...> {
        __builtin_trap()
    }

    /// Suspends at the start, so nothing runs until the first `resume()`.
    pub inline fn initial_suspend(self) -> Suspend {
        return Suspend {}
    }

    /// Suspends at the end, keeping the frame alive so the handle can destroy it.
    @no_unwind pub inline fn final_suspend(self) -> Suspend {
        return Suspend {}
    }

    /// Handles `yield v`: records the address of `v` and suspends.
    pub inline fn yield_value(self, @inout v: T) -> Suspend {
        self.cur = unsafe &v
        return Suspend {}
    }

    /// Handles `yield e` of a temporary: records its address and suspends.
    pub inline fn yield_value(self, @move v: T) -> Suspend {
        self.cur = unsafe &v
        return Suspend {}
    }

    /// Handles a `panic` in the body: records the address of the error and suspends for the
    /// last time.
    pub inline fn yield_value(self, @move g: PanicGiven) -> Suspend {
        self.err = g.at
        return Suspend {}
    }

    /// Handles falling off the end of the generator body.
    pub inline fn return_void(self) { }
    /// Traps (`__builtin_trap`): generators do not propagate exceptions.
    pub inline fn unhandled_exception(self) {
        __builtin_trap()
    }
}

/// The handle a generator that may panic returns: `Yield` whose steps can fail.
///
/// `E...` are the error types of the generator's panic set, so `fn f() panic(A, B) -> yield T`
/// returns a `PanicYield<T, A, B>`: held in a variable, passed or returned, the handle keeps the
/// set. A `for` loop over it, or a call of `next()`, is a call that may panic with that set: the
/// compiler tests `failed()` after each step and delivers the error. Move-only; destroying the
/// handle destroys the coroutine frame.
///
/// See `PanicYieldPromise`.
pub class <T, ...E> PanicYield {
    /// The promise type the coroutine machinery looks up.
    pub type promise_type = PanicYieldPromise<T, E...>

    var frame: unsafe *void

    /// Wraps a coroutine frame; called by `PanicYieldPromise::get_return_object`.
    pub inline fn PanicYield(self, f: unsafe *void) {
        self.frame = f
    }

    @no_unwind @move inline fn PanicYield(self, other: Self) {
        self.frame  = other.frame
        other.frame = &null
    }

    /// Widens a handle whose panic set is within `E...` to one of `E...`: the frame moves over
    /// and `other` stops owning it. The error types are only a name on the handle (the promise
    /// holds a raw error address), so the frame serves any set. The compiler forms it, where a
    /// conformer's smaller handle meets its requirement's; the subset rule is its to keep.
    @no_unwind pub inline fn <...F> PanicYield(self, other: PanicYield<T, F...>) {
        unsafe {
            self.frame = other.release_frame()
        }
    }

    /// Gives up the frame to a widened handle (see the converting constructor). Public: the
    /// widened handle is another instantiation of this class, which C++ treats as a stranger.
    @no_unwind pub inline fn release_frame(self) -> unsafe *void {
        var unsafe *f = self.frame
        self.frame = &null
        return f
    }

    @no_unwind inline fn op finally(self) {
        unsafe {
            if self.frame != &null {
                __builtin_coro_destroy(self.frame)
            }
        }
    }

    inline fn promise(self) -> unsafe *PanicYieldPromise<T, E...> {
        unsafe {
            return __builtin_coro_promise(self.frame, alignof(PanicYieldPromise<T, E...>) as i32, false) as unsafe *PanicYieldPromise<T, E...>
        }
    }

    /// Resumes the generator to its next `yield`. Returns false once the body has finished or
    /// its error was taken, true when `current()` holds a new value or `failed()` is true.
    pub inline fn resume(self) -> bool {
        unsafe {
            var p = self.promise()
            if p->ended {
                return false
            }

            __builtin_coro_resume(self.frame)
            if __builtin_coro_done(self.frame) {
                p->ended = true
                return false
            }

            return true
        }
    }

    /// Returns a pointer to the most recently yielded value.
    ///
    /// Valid only after `resume()` returned true with `failed()` false, until the next `resume()`.
    pub inline fn current(self) -> *T {
        unsafe {
            return self.promise()->cur as *T
        }
    }

    /// True when the last `resume()` stopped on an error that was not taken yet.
    pub inline fn failed(self) -> bool {
        unsafe {
            return self.promise()->err != &null
        }
    }

    /// The address of the error the generator stopped on, which the compiler moves out of the
    /// frame; ends the generator. Called once, when `failed()` is true.
    pub inline fn take_error_address(self) -> unsafe *void {
        unsafe {
            var        p  = self.promise()
            var unsafe *e = p->err
            p->err   = &null
            p->ended = true
            return e
        }
    }

    /// Resumes the generator and returns the value it yields, or null once it has finished.
    ///
    /// A call may panic with the generator's set: the compiler tests `failed()` after it and
    /// delivers the error.
    pub inline fn next(self) -> T? {
        if self.resume() && !self.failed() {
            return move(*self.current())
        }

        return null
    }
}
