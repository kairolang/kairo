// Several blank lines, a comment line and spaces stand between a header and
// its '{'. A declaration that ends in ';' takes no body: the block under it is
// a block of the script.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %t.exe
// OK-NOT: error

fn one() -> i32    


// a comment


      {
    return 1
}

class Box    


// a comment


      {
    var a: i32 = 1
}

eval if true    


// a comment


      {
    const ONE: i32 = 1
}

var total = 0

class Later;    

{
    total += 1
}

class Later { var a: i32 = 1 }

if total == 1    


// a comment


      {
    total += one()
}
else    


// a comment


      {
    total = 100
}

for i in 0..2    


// a comment


      {
    total += 1
}

while total < 5    


// a comment


      {
    total += 1
}

fn fails() panic(Box) -> i32 {
    panic Box{}
}

try    


// a comment


      {
    total += fails()
}
catch e    


// a comment


      {
    total += 1
}

match total    


// a comment


      {
    case 6    


// a comment


      {
        total += ONE + Box{}.a + Later{}.a
    }
    default { total = 100 }
}

assert total == 9
