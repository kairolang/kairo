// The mnemonic of every operator, unary and binary forms apart, and null for
// what has none. The second check lists the rows of the compiler's operator
// table, so an operator it gains is looked at here.

import ABI::Ident::operator_mnemonic
import std

fn show(const spelled: string, unary: bool) {
    var text? = operator_mnemonic(spelled, unary)
    if text == null {
        std::println("none")
    } else {
        std::println(text)
    }
}

fn main() -> i32 {
    // CHECK: {{^}}add{{$}}
    show("+", false)
    // CHECK-NEXT: {{^}}sub{{$}}
    show("-", false)
    // CHECK-NEXT: {{^}}neg{{$}}
    show("-", true)
    // CHECK-NEXT: {{^}}pos{{$}}
    show("+", true)
    // CHECK-NEXT: {{^}}mul{{$}}
    show("*", false)
    // CHECK-NEXT: {{^}}div{{$}}
    show("/", false)
    // CHECK-NEXT: {{^}}rem{{$}}
    show("%", false)
    // CHECK-NEXT: {{^}}pow{{$}}
    show("^^", false)
    // CHECK-NEXT: {{^}}and{{$}}
    show("&", false)
    // CHECK-NEXT: {{^}}or{{$}}
    show("|", false)
    // CHECK-NEXT: {{^}}xor{{$}}
    show("^", false)
    // CHECK-NEXT: {{^}}shl{{$}}
    show("<<", false)
    // CHECK-NEXT: {{^}}shr{{$}}
    show(">>", false)
    // CHECK-NEXT: {{^}}add_set{{$}}
    show("+=", false)
    // CHECK-NEXT: {{^}}sub_set{{$}}
    show("-=", false)
    // CHECK-NEXT: {{^}}mul_set{{$}}
    show("*=", false)
    // CHECK-NEXT: {{^}}div_set{{$}}
    show("/=", false)
    // CHECK-NEXT: {{^}}rem_set{{$}}
    show("%=", false)
    // CHECK-NEXT: {{^}}pow_set{{$}}
    show("^^=", false)
    // CHECK-NEXT: {{^}}and_set{{$}}
    show("&=", false)
    // CHECK-NEXT: {{^}}or_set{{$}}
    show("|=", false)
    // CHECK-NEXT: {{^}}xor_set{{$}}
    show("^=", false)
    // CHECK-NEXT: {{^}}shl_set{{$}}
    show("<<=", false)
    // CHECK-NEXT: {{^}}shr_set{{$}}
    show(">>=", false)
    // CHECK-NEXT: {{^}}eq{{$}}
    show("==", false)
    // CHECK-NEXT: {{^}}ne{{$}}
    show("!=", false)
    // CHECK-NEXT: {{^}}cmp{{$}}
    show("<=>", false)
    // CHECK-NEXT: {{^}}lt{{$}}
    show("<", false)
    // CHECK-NEXT: {{^}}gt{{$}}
    show(">", false)
    // CHECK-NEXT: {{^}}le{{$}}
    show("<=", false)
    // CHECK-NEXT: {{^}}ge{{$}}
    show(">=", false)
    // CHECK-NEXT: {{^}}not{{$}}
    show("!", true)
    // CHECK-NEXT: {{^}}inv{{$}}
    show("~", true)
    // CHECK-NEXT: {{^}}land{{$}}
    show("&&", false)
    // CHECK-NEXT: {{^}}lor{{$}}
    show("||", false)
    // CHECK-NEXT: {{^}}index{{$}}
    show("[]", false)
    // CHECK-NEXT: {{^}}index_set{{$}}
    show("[]=", false)
    // CHECK-NEXT: {{^}}call{{$}}
    show("()", false)
    // CHECK-NEXT: {{^}}arrow{{$}}
    show("->", true)
    // CHECK-NEXT: {{^}}as{{$}}
    show("as", true)
    // CHECK-NEXT: {{^}}in{{$}}
    show("in", false)
    // CHECK-NEXT: {{^}}panic{{$}}
    show("panic", true)
    // CHECK-NEXT: {{^}}await{{$}}
    show("await", true)
    // CHECK-NEXT: {{^}}spawn{{$}}
    show("spawn", true)
    // CHECK-NEXT: {{^}}thread{{$}}
    show("thread", true)
    // CHECK-NEXT: {{^}}inc_pre{{$}}
    show("l++", true)
    // CHECK-NEXT: {{^}}inc_post{{$}}
    show("r++", true)
    // CHECK-NEXT: {{^}}dec_pre{{$}}
    show("l--", true)
    // CHECK-NEXT: {{^}}dec_post{{$}}
    show("r--", true)
    // a class cannot declare these two
    // CHECK-NEXT: {{^}}none{{$}}
    show("new", false)
    // CHECK-NEXT: {{^}}none{{$}}
    show("delete", true)
    // CHECK-NEXT: {{^}}none{{$}}
    show("*", true)
    // CHECK-NEXT: {{^}}none{{$}}
    show("&", true)
    // CHECK-NEXT: {{^}}none{{$}}
    show("=", false)
    // CHECK-NEXT: {{^}}none{{$}}
    show("===", false)
    // the prefix forms, written without `l`
    // CHECK-NEXT: {{^}}inc_pre{{$}}
    show("++", true)
    // CHECK-NEXT: {{^}}dec_pre{{$}}
    show("--", true)
    // CHECK-NEXT: {{^}}none{{$}}
    show("?", true)
    // CHECK-NEXT: {{^}}none{{$}}
    show("", false)
    return 0
}

// TABLE: {{^}}TokenKind::OpPlus{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpMinus{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpStar{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpSlash{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpPercent{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpEqualEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpExclaimEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpLess{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpLessEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpGreater{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpGreaterEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpLessEqualGreater{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpAmp{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpPipe{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpCaret{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpTilde{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpLessLess{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpGreaterGreater{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpPlusEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpMinusEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpStarEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpSlashEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpPercentEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpAmpEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpPipeEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpCaretEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpLessLessEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpGreaterGreaterEqual{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpExclaim{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpAmpAmp{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpPipePipe{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpPlusPlus{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpMinusMinus{{$}}
// TABLE-NEXT: {{^}}TokenKind::OpArrow{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwAnd{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwOr{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwNot{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwXor{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwBitand{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwBitor{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwCompl{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwNotEq{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwAndEq{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwOrEq{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwXorEq{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwAs{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwFinally{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwAwait{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwSpawn{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwThread{{$}}
// TABLE-NEXT: {{^}}TokenKind::KwPanic{{$}}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: grep -A1 'OperatorRow($' %S/../../Compiler/AST/OperatorFacts.k | grep -o 'TokenKind::[A-Za-z]*' | %FileCheck --check-prefix=TABLE %s
