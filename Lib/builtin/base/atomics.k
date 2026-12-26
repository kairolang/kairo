/// --- The Kairo Project ------------------- Lib/builtin/base/atomics.k --- ///
///
/// The methods of an `atomic T`: what `n.fetch_add(1)` and `n.load()` name
/// when `n` is an atomic.
///
///   \detail
///     Each method is declared here once, with its parameters, its defaults
///     and, in its `requires` clause, the T that has it. None has a body: the
///     compiler makes every call the atomic operation itself, on the atomic's
///     own storage. A method of `T` with the same name is reached through the
///     value: `n.load().load()`.
///
///     The memory order of a call is a constant. An order that an operation
///     cannot have is an error at the call.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import base::intrinsics::*
import base::ops::*

/// The type whose methods an `atomic T` has. The compiler looks them up here. No value of it exists
/// and no program can name it: it is `prot`, and module.k imports it without `pub`.
///
/// `D` is what `fetch_add` and `fetch_sub` move the value by: `isize`, a count of elements, for a
/// pointer, and `T` for every other type.
///
/// `T impl Add` in a clause leaves out the integral types that do no arithmetic: `bool`, `char` and
/// C's character types.
prot class <T, D> Atomic {
    fn Atomic(self) = delete

    /// Returns the value.
    ///
    /// ### Parameters
    /// - `order`: `Relaxed`, `Consume`, `Acquire` or `SeqCst`.
    pub fn load(const self, order: MemoryOrder = MemoryOrder::SeqCst) -> T

    /// Replaces the value with `value`.
    ///
    /// ### Parameters
    /// - `order`: `Relaxed`, `Release` or `SeqCst`.
    pub fn store(self, value: T, order: MemoryOrder = MemoryOrder::SeqCst)

    /// Replaces the value with `value` and returns the one before.
    pub fn swap(self, value: T, order: MemoryOrder = MemoryOrder::SeqCst) -> T

    /// Replaces the value with `desired` if it equals `expected`, and returns true. Otherwise
    /// writes the value found into `expected` and returns false.
    ///
    /// The values are compared as bits, so `0.0` and `-0.0` differ. The read of a failed exchange
    /// has the strongest order that `success` allows: `Acquire` for `AcqRel`, `Relaxed` for
    /// `Release`, and `success` itself for the others.
    pub fn compare_exchange(self,
                            @inout expected: T,
                            desired:         T,
                            success:         MemoryOrder = MemoryOrder::SeqCst) -> bool

    /// `compare_exchange` with an order of its own for a failed exchange.
    ///
    /// ### Parameters
    /// - `failure`: `Relaxed`, `Consume`, `Acquire` or `SeqCst`, and not stronger than `success`.
    pub fn compare_exchange(self,
                            @inout expected: T,
                            desired:         T,
                            success:         MemoryOrder = MemoryOrder::SeqCst,
                            failure:         MemoryOrder) -> bool

    /// `compare_exchange` that may fail although the value equals `expected`; use it in a retry
    /// loop.
    pub fn compare_exchange_weak(self,
                                 @inout expected: T,
                                 desired:         T,
                                 success:         MemoryOrder = MemoryOrder::SeqCst) -> bool

    /// `compare_exchange_weak` with an order of its own for a failed exchange, as in
    /// `compare_exchange`.
    pub fn compare_exchange_weak(self,
                                 @inout expected: T,
                                 desired:         T,
                                 success:         MemoryOrder = MemoryOrder::SeqCst,
                                 failure:         MemoryOrder) -> bool

    /// Adds `value` and returns the value before. An integer wraps; a pointer moves by `value`
    /// elements.
    pub fn fetch_add(self, value: D, order: MemoryOrder = MemoryOrder::SeqCst) -> T
        requires (T impl Add && (__builtin_is_integral<T>() || __builtin_is_floating_point<T>()))
                 || __builtin_is_pointer<T>()

    /// Subtracts `value` and returns the value before. An integer wraps; a pointer moves back by
    /// `value` elements.
    pub fn fetch_sub(self, value: D, order: MemoryOrder = MemoryOrder::SeqCst) -> T
        requires (T impl Add && (__builtin_is_integral<T>() || __builtin_is_floating_point<T>()))
                 || __builtin_is_pointer<T>()

    /// Applies `&` with `value` and returns the value before.
    pub fn fetch_and(self, value: T, order: MemoryOrder = MemoryOrder::SeqCst) -> T
        requires (T impl Add && __builtin_is_integral<T>()) || __builtin_is_same<T, bool>()

    /// Applies `|` with `value` and returns the value before.
    pub fn fetch_or(self, value: T, order: MemoryOrder = MemoryOrder::SeqCst) -> T
        requires (T impl Add && __builtin_is_integral<T>()) || __builtin_is_same<T, bool>()

    /// Applies `^` with `value` and returns the value before.
    pub fn fetch_xor(self, value: T, order: MemoryOrder = MemoryOrder::SeqCst) -> T
        requires (T impl Add && __builtin_is_integral<T>()) || __builtin_is_same<T, bool>()

    /// Keeps the larger of the value and `value`, and returns the value before.
    ///
    /// Of a number and a quiet NaN, the number is kept; with a signaling NaN, either may be. Which
    /// of `0.0` and `-0.0` is kept is not fixed.
    pub fn fetch_max(self, value: T, order: MemoryOrder = MemoryOrder::SeqCst) -> T
        requires T impl Add && (__builtin_is_integral<T>() || __builtin_is_floating_point<T>())

    /// Keeps the smaller of the value and `value`, and returns the value before. A NaN and the two
    /// zeros are treated as in `fetch_max`.
    pub fn fetch_min(self, value: T, order: MemoryOrder = MemoryOrder::SeqCst) -> T
        requires T impl Add && (__builtin_is_integral<T>() || __builtin_is_floating_point<T>())
}
