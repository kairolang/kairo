// RUN: %kfmt --stdout %s | diff -u %S/expected/match_arm_odd.k -
// RUN: %kfmt --check %S/expected/match_arm_odd.k
//
// Rule 8.4: an arm whose head is more than 16 columns from the median head
// breaks onto lines; the other one-line arms stay folded and aligned.

fn wide(k: Kind) {
    match k {
        case Kind::A  { a() }
        case Kind::B  { b() }
        case Kind::Cx { c() }
        case SomeVeryLongNamespace::SomeVeryLongKindName::Variant {
            d()
        }
        default       { e() }
    }
}

fn narrow(k: Kind) {
    match k {
        case Kind::AlphaBetaGamma   { a() }
        case Kind::DeltaEpsilonZeta { b() }
        case Kind::EtaThetaIota     { c() }
        case X {
            d()
        }
    }
}
