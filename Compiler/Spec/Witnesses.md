# Witnesses

Document identifier: KS-GEN-0004  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: WITNESS  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 What this document specifies

A generic body that calls through an interface bound reaches the implementation of the conforming type through a witness. A *witness* holds, for one interface and one conforming type, the declarations that meet the requirements of the interface. This page specifies which calls go through a witness and the rules that a witness follows. KS-FFI-0001 specifies what a C++ host sees of a witness.

Four neighboring subjects of semantic analysis have their own pages. KS-GEN-0003 1.0-w01 3.1 specifies the conformance table and its rows. KS-GEN-0003 1.0-w01 3.2 specifies interface composition, and KS-GEN-0003 1.0-w01 3.3 specifies associated types. KS-GEN-0002 specifies generic instances.

## 3 Requirements

### 3.1 Why a witness is needed

WITNESS-1 Conformance is structural, and an extension member can supply it.

An extension member is not a member of the conforming type (see KS-TYP-0008 1.0-w01 3.2). A generic body exists once for all its instances, so a call in the body cannot name the implementation of one type.

WITNESS-2 The conforming type selects the witness, so each instance calls the implementation of its own type.

EXAMPLE: In `twice`, the call `a.scale(2)` goes through the witness of `Scalable` for `T`. For `Metric` that witness names the extension member.

```text
pub interface Scalable { fn scale(const self, factor: i32) -> i32 }
pub struct Metric { pub var base: i32 }
extend Metric { pub fn scale(const self, factor: i32) -> i32 = self.base * factor }
pub fn <T impl Scalable> twice(a: T) -> i32 = a.scale(2)
```

### 3.2 The rules a witness follows

WITNESS-3 A witness belongs to the bound.

EXAMPLE: A call bound to the `read` requirement of `Read` through `T impl Stream` goes through the witness of `Stream`.

WITNESS-4 The one row of an interface for a conformer covers the whole requirement list of that interface.

WITNESS-5 Each call is bound to one requirement and goes through the bound whose list contains that requirement.

WITNESS-6 When more than one bound contains the requirement, the call uses the first of them.

WITNESS-7 In the taken branch of an `eval if T impl I`, the witness is that of `I`.

WITNESS-8 A generic interface has one witness for each conformer and list of interface arguments.

EXAMPLE: The conformances `impl Container<i32>` and `impl Container<string>` of one type are two witnesses.

For this reason an interface bound names every interface argument (see KS-TLC-0009 1.0-w01 3.4).

WITNESS-9 An interface has no default methods, so a witness holds no default body.

WITNESS-10 A const-qualified conformer meets the row of the unqualified type.

WITNESS-11 A conformer that meets a requirement structurally keeps its own result type.

WITNESS-12 Where the result of such a conformer differs from the result of a panicking requirement, the witness converts it.

The result differs when the conformer has a smaller panic set or no panic. KS-ERR-0001 specifies panics.

WITNESS-13 A constructor never goes through the witness.

WITNESS-14 A constructor of the type itself meets an ordinary constructor requirement, because an extension cannot add a constructor.

WITNESS-15 A record with no declared constructor meets a constructor requirement with zero parameters.

WITNESS-16 The lifecycle category of the type meets a `@copy` or `@move` lifecycle requirement.

WITNESS-17 A primitive meets every lifecycle requirement.

WITNESS-18 A primitive meets no ordinary constructor requirement, because the name of a primitive type is not callable (`SC037E`).

### 3.3 Requirements that are their own witness

WITNESS-19 A requirement is its own witness in each of these cases:

a. An operator requirement that a builtin type or a pointer provides natively, with the shape of the requirement.

b. The requirement `op ==(const self, other: Self) -> bool` on an imported C++ record with no matching member.

c. The `hash` requirement of the Hash lang item, on a pointer or an imported C++ type with no `hash` member.

d. The `op ==` of Eq and the `hash` of Hash, on a tuple whose every element meets that requirement.

e. The `op ==` of Eq and the `hash` of Hash, on an enum with payloads that has no member for them.

f. The `copy` requirement of the Copyable lang item, on a COPY type with no member `copy`.


KS-GEN-0003 1.0-w01 3.4 specifies the operators that a type provides natively.

WITNESS-20 The witness of `hash` on a pointer hashes the address.

WITNESS-21 The witness of `hash` on an imported C++ type with no `hash` member uses the hash of the C++ standard library for that type.

WITNESS-22 A tuple of any arity meets the two requirements of item d.

WITNESS-23 The witness of a tuple compares the elements in order and stops at the first that differs.

WITNESS-24 The witness of a tuple feeds every element to the one hasher in order, so the order of the elements is part of the hash.

WITNESS-25 The witness of an enum with payloads compares the variants that the two values hold, and feeds the variant to the hasher.

WITNESS-26 The payloads of an enum take no part in the comparison or in the hash, so equal values have equal hashes.

### 3.4 Associated types

WITNESS-27 In a bounded body, `T::Node` is the type that the row of the conformer supplies for `Node`.

WITNESS-28 The row supplies the alias of the conformer, or the default that an explicit conformance took.

WITNESS-29 One body serves every instance, and each instance selects its own type.

WITNESS-30 The form `T::Node{}` is value-initialization of that type, and `T::Node(args)` is its construction.

WITNESS-31 Both forms are accepted only where a bound on `Node` declares that constructor (see KS-GEN-0002 1.0-w01 3.1.2).

WITNESS-32 A generic associated type takes the parameters of the alias that supplies it.

WITNESS-33 An associated type reached through another, such as `T::Item::Inner`, goes through the bound of the base that requires it.

WITNESS-34 The proofs that the supplied types meet their bounds go with the row.

### 3.5 Calls through a bound

WITNESS-35 A call on a concrete receiver is bound to the implementing declaration and does not go through a witness, except in two forms.

The two exceptions are the natively met `x.copy()` of WITNESS-50 and the qualified form `I::m(x)` of WITNESS-51.

WITNESS-36 A call `a.m(x)` on a value of a bounded parameter is bound to the requirement of the bound.

WITNESS-37 A member found in a `derives` base is an ordinary member and not a requirement.

WITNESS-38 The call passes the receiver unchanged to an extension member (see KS-TLC-0007 1.0-w01 3.3.2).

WITNESS-39 A static requirement is called as `T::make(x)` and takes no receiver. Its `Self` is the qualifier.

WITNESS-40 A type parameter used as an expression denotes its type.

For this reason `T::` reaches the bound, and `-> Self` reads back as `T`.

WITNESS-41 An operator on a value of a bounded `T` binds to the requirement of the bound.

WITNESS-42 An operator that no bound declares is an error at the definition: `R025E`, or `R051E` for an unbounded parameter.

WITNESS-43 The operator `in` belongs to its right operand, so WITNESS-42 applies to `in` when its right operand is a `T`.

WITNESS-44 The operators `in` and `??` are deferred to the instance on a `T?` operand. On another dependent operand, such as `[T]` or `Pair<T>`, they are judged at the definition.

WITNESS-45 The operator `===` is not overloadable. On a `T?` it uses the `op ==` that the bounds declare (see KS-TYP-0002 1.0-w01 3.2.3).

WITNESS-46 The operator `===` on operands that cannot be null is `SC034E`.

WITNESS-47 An operator found in a `derives` base is an ordinary member.

WITNESS-48 A generic requirement is called with its own arguments.

WITNESS-49 A static requirement used as a value, as in `var f: fn(usize) -> usize = A::alloc`, names the function of the witness.

WITNESS-50 A concrete `x.copy()` on a natively copied type meets the requirement of the Copyable lang item natively. The call yields a copy of `x`.

A natively copied type is a COPY type with no member `copy`.

WITNESS-51 The qualified form `I::m(x)` takes `Self` from the type of the first argument.

WITNESS-52 The qualified form of a generic interface, such as `Container<i32>::get(x, 0)`, names the interface arguments.

WITNESS-53 On a bounded parameter the qualified form uses the bound that the qualifier names, and it is `SC155E` when no bound does.

WITNESS-54 A bare qualified call to a requirement of a generic interface, such as `Container::get(c, 0)`, is `SC248E`, which asks for the arguments.

WITNESS-55 The form `T::m(a)` for a method is `R027E`. A method is called with `.`.

### 3.6 Errors

WITNESS-56 An instantiation whose argument does not conform is `SC162E` at the call.

WITNESS-57 An instantiation whose argument misses only associated types is `SC161E` at the call.

WITNESS-58 The errors `SC162E` and `SC161E` carry notes at the bound and at the requirement.

WITNESS-59 A conformance whose implementing declarations are outside the import set of the instantiating translation unit is an error.

WITNESS-60 A bound on a generic interface that gives fewer arguments than the interface requires is `R032E`.
