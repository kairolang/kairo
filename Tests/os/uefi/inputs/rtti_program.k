// Shared by rtti_uefi.k (no RUN line).
// Classes with virtual methods on a target with no libc++abi: virtual
// dispatch, and checked downcasts through single, multiple and virtual
// inheritance. The results go out through ConOut and ResetSystem powers the
// machine off.
import os::uefi::image as uefi_image
import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{
    EFI_HANDLE,
    EFI_STATUS,
    EFI_SUCCESS,
}
import os::uefi::uefispec::EFI_SYSTEM_TABLE

fn say(const s: string) {
    var unsafe *st       = uefi_image::system_table()
    var        w:  [u16]
    for ch in s {
        w.push(ch as u16)
    }

    w.push(13)
    w.push(10)
    w.push(0)
    unsafe {
        st->ConOut->OutputString(st->ConOut, unsafe &w[0])
    }
}

class Animal {
    fn Animal(self) { }
    virtual fn noise(const self) -> i64 {
        return 1
    }
}

class Dog derives Animal {
    fn Dog(self) { }
    override fn noise(const self) -> i64 {
        return 2
    }
}

class Cat derives Animal {
    fn Cat(self) { }
    override fn noise(const self) -> i64 {
        return 3
    }
}

class Left {
    var l: i64 = 10
    fn Left(self) { }
    virtual fn left(const self) -> i64 {
        return self.l
    }
}

class Right {
    var r: i64 = 20
    fn Right(self) { }
    virtual fn right(const self) -> i64 {
        return self.r
    }
}

class Both derives Left, Right {
    fn Both(self) { }
    override fn left(const self) -> i64 {
        return 11
    }
}

class Root {
    var v: i64 = 5
    fn Root(self) { }
    virtual fn root(const self) -> i64 {
        return self.v
    }
}

class LeftV derives virtual Root {
    fn LeftV(self) { }
}

class RightV derives virtual Root {
    fn RightV(self) { }
}

class Diamond derives LeftV, RightV {
    fn Diamond(self) { }
}

fn hit(const label: string, ok: bool) {
    if ok {
        say(f"{label}: yes")
    } else {
        say(f"{label}: no")
    }
}

fn is_dog(a: *Animal) -> bool {
    var *d? = a as *Dog?
    return d != null
}

fn right_of_both(r: *Right) -> bool {
    var *b? = r as *Both?
    return b != null && b->left() == 11 && b->r == 20
}

fn diamond_of_root(r: *Root) -> bool {
    var *d? = r as *Diamond?
    return d != null && d->v == 5
}

fn left_of_diamond(r: *LeftV) -> bool {
    var *d? = r as *Diamond?
    return d != null && d->root() == 5
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    var dog   = Dog()
    var cat   = Cat()
    var both  = Both()
    var left  = Left()
    var right = Right()
    var dia   = Diamond()
    var root  = Root()
    say(f"noise {dog.noise()} {cat.noise()}")
    hit("dog is a Dog", is_dog(&dog))
    hit("cat is a Dog", is_dog(&cat))
    hit("Right of a Both is a Both", right_of_both(&both))
    hit("plain Right is a Both", right_of_both(&right))
    hit("Root of a Diamond is a Diamond", diamond_of_root(&dia))
    hit("plain Root is a Diamond", diamond_of_root(&root))
    hit("LeftV of a Diamond is a Diamond", left_of_diamond(&dia))
    unsafe {
        st->RuntimeServices->ResetSystem(
            EfiResetShutdown,
            EFI_SUCCESS,
            0,
            &null,
        )
    }

    return EFI_SUCCESS
}
