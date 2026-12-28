// Differential, f512: an operand table (zeros, 1, 0.1, huge, tiny,
// subnormal) and every unary op, every pair under + - * /, and a spread of
// fma triples, each as an eval constant and at run time over the same
// operands parsed from text. Every eval constant must have the run-time bits.

import std::io

eval A0:   f512 = 0.0
eval A1:   f512 = -0.0
eval A2:   f512 = 1.0
eval A3:   f512 = 1.5
eval A4:   f512 = 0.1
eval A5:   f512 = 7e100
eval A6:   f512 = 1e-5000
eval A7:   f512 = 2.0
eval A8:   f512 = 3.0
eval A9:   f512 = 1e4000
eval E0:   f512 = A0.sqrt()
eval E1:   f512 = -A0
eval E2:   f512 = A0 + A0
eval E3:   f512 = A0 - A0
eval E4:   f512 = A0 * A0
eval E5:   f512 = A0 / A0
eval E6:   f512 = A0 + A1
eval E7:   f512 = A0 - A1
eval E8:   f512 = A0 * A1
eval E9:   f512 = A0 / A1
eval E10:  f512 = A0 + A2
eval E11:  f512 = A0 - A2
eval E12:  f512 = A0 * A2
eval E13:  f512 = A0 / A2
eval E14:  f512 = A0 + A3
eval E15:  f512 = A0 - A3
eval E16:  f512 = A0 * A3
eval E17:  f512 = A0 / A3
eval E18:  f512 = A0 + A4
eval E19:  f512 = A0 - A4
eval E20:  f512 = A0 * A4
eval E21:  f512 = A0 / A4
eval E22:  f512 = A0 + A5
eval E23:  f512 = A0 - A5
eval E24:  f512 = A0 * A5
eval E25:  f512 = A0 / A5
eval E26:  f512 = A0 + A6
eval E27:  f512 = A0 - A6
eval E28:  f512 = A0 * A6
eval E29:  f512 = A0 / A6
eval E30:  f512 = A0 + A7
eval E31:  f512 = A0 - A7
eval E32:  f512 = A0 * A7
eval E33:  f512 = A0 / A7
eval E34:  f512 = A0 + A8
eval E35:  f512 = A0 - A8
eval E36:  f512 = A0 * A8
eval E37:  f512 = A0 / A8
eval E38:  f512 = A0 + A9
eval E39:  f512 = A0 - A9
eval E40:  f512 = A0 * A9
eval E41:  f512 = A0 / A9
eval E42:  f512 = A1.sqrt()
eval E43:  f512 = -A1
eval E44:  f512 = A1 + A0
eval E45:  f512 = A1 - A0
eval E46:  f512 = A1 * A0
eval E47:  f512 = A1 / A0
eval E48:  f512 = A1 + A1
eval E49:  f512 = A1 - A1
eval E50:  f512 = A1 * A1
eval E51:  f512 = A1 / A1
eval E52:  f512 = A1 + A2
eval E53:  f512 = A1 - A2
eval E54:  f512 = A1 * A2
eval E55:  f512 = A1 / A2
eval E56:  f512 = A1 + A3
eval E57:  f512 = A1 - A3
eval E58:  f512 = A1 * A3
eval E59:  f512 = A1 / A3
eval E60:  f512 = A1 + A4
eval E61:  f512 = A1 - A4
eval E62:  f512 = A1 * A4
eval E63:  f512 = A1 / A4
eval E64:  f512 = A1 + A5
eval E65:  f512 = A1 - A5
eval E66:  f512 = A1 * A5
eval E67:  f512 = A1 / A5
eval E68:  f512 = A1 + A6
eval E69:  f512 = A1 - A6
eval E70:  f512 = A1 * A6
eval E71:  f512 = A1 / A6
eval E72:  f512 = A1 + A7
eval E73:  f512 = A1 - A7
eval E74:  f512 = A1 * A7
eval E75:  f512 = A1 / A7
eval E76:  f512 = A1 + A8
eval E77:  f512 = A1 - A8
eval E78:  f512 = A1 * A8
eval E79:  f512 = A1 / A8
eval E80:  f512 = A1 + A9
eval E81:  f512 = A1 - A9
eval E82:  f512 = A1 * A9
eval E83:  f512 = A1 / A9
eval E84:  f512 = A2.sqrt()
eval E85:  f512 = -A2
eval E86:  f512 = A2 + A0
eval E87:  f512 = A2 - A0
eval E88:  f512 = A2 * A0
eval E89:  f512 = A2 / A0
eval E90:  f512 = A2 + A1
eval E91:  f512 = A2 - A1
eval E92:  f512 = A2 * A1
eval E93:  f512 = A2 / A1
eval E94:  f512 = A2 + A2
eval E95:  f512 = A2 - A2
eval E96:  f512 = A2 * A2
eval E97:  f512 = A2 / A2
eval E98:  f512 = A2 + A3
eval E99:  f512 = A2 - A3
eval E100: f512 = A2 * A3
eval E101: f512 = A2 / A3
eval E102: f512 = A2 + A4
eval E103: f512 = A2 - A4
eval E104: f512 = A2 * A4
eval E105: f512 = A2 / A4
eval E106: f512 = A2 + A5
eval E107: f512 = A2 - A5
eval E108: f512 = A2 * A5
eval E109: f512 = A2 / A5
eval E110: f512 = A2 + A6
eval E111: f512 = A2 - A6
eval E112: f512 = A2 * A6
eval E113: f512 = A2 / A6
eval E114: f512 = A2 + A7
eval E115: f512 = A2 - A7
eval E116: f512 = A2 * A7
eval E117: f512 = A2 / A7
eval E118: f512 = A2 + A8
eval E119: f512 = A2 - A8
eval E120: f512 = A2 * A8
eval E121: f512 = A2 / A8
eval E122: f512 = A2 + A9
eval E123: f512 = A2 - A9
eval E124: f512 = A2 * A9
eval E125: f512 = A2 / A9
eval E126: f512 = A3.sqrt()
eval E127: f512 = -A3
eval E128: f512 = A3 + A0
eval E129: f512 = A3 - A0
eval E130: f512 = A3 * A0
eval E131: f512 = A3 / A0
eval E132: f512 = A3 + A1
eval E133: f512 = A3 - A1
eval E134: f512 = A3 * A1
eval E135: f512 = A3 / A1
eval E136: f512 = A3 + A2
eval E137: f512 = A3 - A2
eval E138: f512 = A3 * A2
eval E139: f512 = A3 / A2
eval E140: f512 = A3 + A3
eval E141: f512 = A3 - A3
eval E142: f512 = A3 * A3
eval E143: f512 = A3 / A3
eval E144: f512 = A3 + A4
eval E145: f512 = A3 - A4
eval E146: f512 = A3 * A4
eval E147: f512 = A3 / A4
eval E148: f512 = A3 + A5
eval E149: f512 = A3 - A5
eval E150: f512 = A3 * A5
eval E151: f512 = A3 / A5
eval E152: f512 = A3 + A6
eval E153: f512 = A3 - A6
eval E154: f512 = A3 * A6
eval E155: f512 = A3 / A6
eval E156: f512 = A3 + A7
eval E157: f512 = A3 - A7
eval E158: f512 = A3 * A7
eval E159: f512 = A3 / A7
eval E160: f512 = A3 + A8
eval E161: f512 = A3 - A8
eval E162: f512 = A3 * A8
eval E163: f512 = A3 / A8
eval E164: f512 = A3 + A9
eval E165: f512 = A3 - A9
eval E166: f512 = A3 * A9
eval E167: f512 = A3 / A9
eval E168: f512 = A4.sqrt()
eval E169: f512 = -A4
eval E170: f512 = A4 + A0
eval E171: f512 = A4 - A0
eval E172: f512 = A4 * A0
eval E173: f512 = A4 / A0
eval E174: f512 = A4 + A1
eval E175: f512 = A4 - A1
eval E176: f512 = A4 * A1
eval E177: f512 = A4 / A1
eval E178: f512 = A4 + A2
eval E179: f512 = A4 - A2
eval E180: f512 = A4 * A2
eval E181: f512 = A4 / A2
eval E182: f512 = A4 + A3
eval E183: f512 = A4 - A3
eval E184: f512 = A4 * A3
eval E185: f512 = A4 / A3
eval E186: f512 = A4 + A4
eval E187: f512 = A4 - A4
eval E188: f512 = A4 * A4
eval E189: f512 = A4 / A4
eval E190: f512 = A4 + A5
eval E191: f512 = A4 - A5
eval E192: f512 = A4 * A5
eval E193: f512 = A4 / A5
eval E194: f512 = A4 + A6
eval E195: f512 = A4 - A6
eval E196: f512 = A4 * A6
eval E197: f512 = A4 / A6
eval E198: f512 = A4 + A7
eval E199: f512 = A4 - A7
eval E200: f512 = A4 * A7
eval E201: f512 = A4 / A7
eval E202: f512 = A4 + A8
eval E203: f512 = A4 - A8
eval E204: f512 = A4 * A8
eval E205: f512 = A4 / A8
eval E206: f512 = A4 + A9
eval E207: f512 = A4 - A9
eval E208: f512 = A4 * A9
eval E209: f512 = A4 / A9
eval E210: f512 = A5.sqrt()
eval E211: f512 = -A5
eval E212: f512 = A5 + A0
eval E213: f512 = A5 - A0
eval E214: f512 = A5 * A0
eval E215: f512 = A5 / A0
eval E216: f512 = A5 + A1
eval E217: f512 = A5 - A1
eval E218: f512 = A5 * A1
eval E219: f512 = A5 / A1
eval E220: f512 = A5 + A2
eval E221: f512 = A5 - A2
eval E222: f512 = A5 * A2
eval E223: f512 = A5 / A2
eval E224: f512 = A5 + A3
eval E225: f512 = A5 - A3
eval E226: f512 = A5 * A3
eval E227: f512 = A5 / A3
eval E228: f512 = A5 + A4
eval E229: f512 = A5 - A4
eval E230: f512 = A5 * A4
eval E231: f512 = A5 / A4
eval E232: f512 = A5 + A5
eval E233: f512 = A5 - A5
eval E234: f512 = A5 * A5
eval E235: f512 = A5 / A5
eval E236: f512 = A5 + A6
eval E237: f512 = A5 - A6
eval E238: f512 = A5 * A6
eval E239: f512 = A5 / A6
eval E240: f512 = A5 + A7
eval E241: f512 = A5 - A7
eval E242: f512 = A5 * A7
eval E243: f512 = A5 / A7
eval E244: f512 = A5 + A8
eval E245: f512 = A5 - A8
eval E246: f512 = A5 * A8
eval E247: f512 = A5 / A8
eval E248: f512 = A5 + A9
eval E249: f512 = A5 - A9
eval E250: f512 = A5 * A9
eval E251: f512 = A5 / A9
eval E252: f512 = A6.sqrt()
eval E253: f512 = -A6
eval E254: f512 = A6 + A0
eval E255: f512 = A6 - A0
eval E256: f512 = A6 * A0
eval E257: f512 = A6 / A0
eval E258: f512 = A6 + A1
eval E259: f512 = A6 - A1
eval E260: f512 = A6 * A1
eval E261: f512 = A6 / A1
eval E262: f512 = A6 + A2
eval E263: f512 = A6 - A2
eval E264: f512 = A6 * A2
eval E265: f512 = A6 / A2
eval E266: f512 = A6 + A3
eval E267: f512 = A6 - A3
eval E268: f512 = A6 * A3
eval E269: f512 = A6 / A3
eval E270: f512 = A6 + A4
eval E271: f512 = A6 - A4
eval E272: f512 = A6 * A4
eval E273: f512 = A6 / A4
eval E274: f512 = A6 + A5
eval E275: f512 = A6 - A5
eval E276: f512 = A6 * A5
eval E277: f512 = A6 / A5
eval E278: f512 = A6 + A6
eval E279: f512 = A6 - A6
eval E280: f512 = A6 * A6
eval E281: f512 = A6 / A6
eval E282: f512 = A6 + A7
eval E283: f512 = A6 - A7
eval E284: f512 = A6 * A7
eval E285: f512 = A6 / A7
eval E286: f512 = A6 + A8
eval E287: f512 = A6 - A8
eval E288: f512 = A6 * A8
eval E289: f512 = A6 / A8
eval E290: f512 = A6 + A9
eval E291: f512 = A6 - A9
eval E292: f512 = A6 * A9
eval E293: f512 = A6 / A9
eval E294: f512 = A7.sqrt()
eval E295: f512 = -A7
eval E296: f512 = A7 + A0
eval E297: f512 = A7 - A0
eval E298: f512 = A7 * A0
eval E299: f512 = A7 / A0
eval E300: f512 = A7 + A1
eval E301: f512 = A7 - A1
eval E302: f512 = A7 * A1
eval E303: f512 = A7 / A1
eval E304: f512 = A7 + A2
eval E305: f512 = A7 - A2
eval E306: f512 = A7 * A2
eval E307: f512 = A7 / A2
eval E308: f512 = A7 + A3
eval E309: f512 = A7 - A3
eval E310: f512 = A7 * A3
eval E311: f512 = A7 / A3
eval E312: f512 = A7 + A4
eval E313: f512 = A7 - A4
eval E314: f512 = A7 * A4
eval E315: f512 = A7 / A4
eval E316: f512 = A7 + A5
eval E317: f512 = A7 - A5
eval E318: f512 = A7 * A5
eval E319: f512 = A7 / A5
eval E320: f512 = A7 + A6
eval E321: f512 = A7 - A6
eval E322: f512 = A7 * A6
eval E323: f512 = A7 / A6
eval E324: f512 = A7 + A7
eval E325: f512 = A7 - A7
eval E326: f512 = A7 * A7
eval E327: f512 = A7 / A7
eval E328: f512 = A7 + A8
eval E329: f512 = A7 - A8
eval E330: f512 = A7 * A8
eval E331: f512 = A7 / A8
eval E332: f512 = A7 + A9
eval E333: f512 = A7 - A9
eval E334: f512 = A7 * A9
eval E335: f512 = A7 / A9
eval E336: f512 = A8.sqrt()
eval E337: f512 = -A8
eval E338: f512 = A8 + A0
eval E339: f512 = A8 - A0
eval E340: f512 = A8 * A0
eval E341: f512 = A8 / A0
eval E342: f512 = A8 + A1
eval E343: f512 = A8 - A1
eval E344: f512 = A8 * A1
eval E345: f512 = A8 / A1
eval E346: f512 = A8 + A2
eval E347: f512 = A8 - A2
eval E348: f512 = A8 * A2
eval E349: f512 = A8 / A2
eval E350: f512 = A8 + A3
eval E351: f512 = A8 - A3
eval E352: f512 = A8 * A3
eval E353: f512 = A8 / A3
eval E354: f512 = A8 + A4
eval E355: f512 = A8 - A4
eval E356: f512 = A8 * A4
eval E357: f512 = A8 / A4
eval E358: f512 = A8 + A5
eval E359: f512 = A8 - A5
eval E360: f512 = A8 * A5
eval E361: f512 = A8 / A5
eval E362: f512 = A8 + A6
eval E363: f512 = A8 - A6
eval E364: f512 = A8 * A6
eval E365: f512 = A8 / A6
eval E366: f512 = A8 + A7
eval E367: f512 = A8 - A7
eval E368: f512 = A8 * A7
eval E369: f512 = A8 / A7
eval E370: f512 = A8 + A8
eval E371: f512 = A8 - A8
eval E372: f512 = A8 * A8
eval E373: f512 = A8 / A8
eval E374: f512 = A8 + A9
eval E375: f512 = A8 - A9
eval E376: f512 = A8 * A9
eval E377: f512 = A8 / A9
eval E378: f512 = A9.sqrt()
eval E379: f512 = -A9
eval E380: f512 = A9 + A0
eval E381: f512 = A9 - A0
eval E382: f512 = A9 * A0
eval E383: f512 = A9 / A0
eval E384: f512 = A9 + A1
eval E385: f512 = A9 - A1
eval E386: f512 = A9 * A1
eval E387: f512 = A9 / A1
eval E388: f512 = A9 + A2
eval E389: f512 = A9 - A2
eval E390: f512 = A9 * A2
eval E391: f512 = A9 / A2
eval E392: f512 = A9 + A3
eval E393: f512 = A9 - A3
eval E394: f512 = A9 * A3
eval E395: f512 = A9 / A3
eval E396: f512 = A9 + A4
eval E397: f512 = A9 - A4
eval E398: f512 = A9 * A4
eval E399: f512 = A9 / A4
eval E400: f512 = A9 + A5
eval E401: f512 = A9 - A5
eval E402: f512 = A9 * A5
eval E403: f512 = A9 / A5
eval E404: f512 = A9 + A6
eval E405: f512 = A9 - A6
eval E406: f512 = A9 * A6
eval E407: f512 = A9 / A6
eval E408: f512 = A9 + A7
eval E409: f512 = A9 - A7
eval E410: f512 = A9 * A7
eval E411: f512 = A9 / A7
eval E412: f512 = A9 + A8
eval E413: f512 = A9 - A8
eval E414: f512 = A9 * A8
eval E415: f512 = A9 / A8
eval E416: f512 = A9 + A9
eval E417: f512 = A9 - A9
eval E418: f512 = A9 * A9
eval E419: f512 = A9 / A9
eval E420: f512 = A0.fma(A1, A3)
eval E421: f512 = A1.fma(A6, A0)
eval E422: f512 = A2.fma(A1, A7)
eval E423: f512 = A3.fma(A6, A4)
eval E424: f512 = A4.fma(A1, A1)
eval E425: f512 = A5.fma(A6, A8)
eval E426: f512 = A6.fma(A1, A5)
eval E427: f512 = A7.fma(A6, A2)
eval E428: f512 = A8.fma(A1, A9)
eval E429: f512 = A9.fma(A6, A6)

fn main() -> i32 {
    var rt: [F512]
    var strs: [string] = [
        "0.0", "-0.0",   "1.0", "1.5", "0.1", "7e100", "1e-5000", "2.0",
        "3.0", "1e4000",
    ]

    for var i: usize = 0; i < strs.size(); ++i {
        rt.push(unwrap!(F512::from_string(strs[i])))
    }

    var bad = 0
    if E0.to_bits() != (rt[0].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 0")
    }

    if E1.to_bits() != (-rt[0]).bits {
        bad += 1
        io::println("MISMATCH neg 0")
    }

    if E2.to_bits() != (rt[0] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 0 0")
    }

    if E3.to_bits() != (rt[0] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 0 0")
    }

    if E4.to_bits() != (rt[0] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 0 0")
    }

    if E5.to_bits() != (rt[0] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 0 0")
    }

    if E6.to_bits() != (rt[0] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 0 1")
    }

    if E7.to_bits() != (rt[0] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 0 1")
    }

    if E8.to_bits() != (rt[0] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 0 1")
    }

    if E9.to_bits() != (rt[0] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 0 1")
    }

    if E10.to_bits() != (rt[0] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 0 2")
    }

    if E11.to_bits() != (rt[0] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 0 2")
    }

    if E12.to_bits() != (rt[0] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 0 2")
    }

    if E13.to_bits() != (rt[0] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 0 2")
    }

    if E14.to_bits() != (rt[0] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 0 3")
    }

    if E15.to_bits() != (rt[0] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 0 3")
    }

    if E16.to_bits() != (rt[0] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 0 3")
    }

    if E17.to_bits() != (rt[0] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 0 3")
    }

    if E18.to_bits() != (rt[0] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 0 4")
    }

    if E19.to_bits() != (rt[0] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 0 4")
    }

    if E20.to_bits() != (rt[0] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 0 4")
    }

    if E21.to_bits() != (rt[0] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 0 4")
    }

    if E22.to_bits() != (rt[0] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 0 5")
    }

    if E23.to_bits() != (rt[0] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 0 5")
    }

    if E24.to_bits() != (rt[0] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 0 5")
    }

    if E25.to_bits() != (rt[0] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 0 5")
    }

    if E26.to_bits() != (rt[0] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 0 6")
    }

    if E27.to_bits() != (rt[0] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 0 6")
    }

    if E28.to_bits() != (rt[0] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 0 6")
    }

    if E29.to_bits() != (rt[0] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 0 6")
    }

    if E30.to_bits() != (rt[0] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 0 7")
    }

    if E31.to_bits() != (rt[0] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 0 7")
    }

    if E32.to_bits() != (rt[0] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 0 7")
    }

    if E33.to_bits() != (rt[0] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 0 7")
    }

    if E34.to_bits() != (rt[0] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 0 8")
    }

    if E35.to_bits() != (rt[0] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 0 8")
    }

    if E36.to_bits() != (rt[0] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 0 8")
    }

    if E37.to_bits() != (rt[0] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 0 8")
    }

    if E38.to_bits() != (rt[0] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 0 9")
    }

    if E39.to_bits() != (rt[0] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 0 9")
    }

    if E40.to_bits() != (rt[0] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 0 9")
    }

    if E41.to_bits() != (rt[0] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 0 9")
    }

    if E42.to_bits() != (rt[1].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 1")
    }

    if E43.to_bits() != (-rt[1]).bits {
        bad += 1
        io::println("MISMATCH neg 1")
    }

    if E44.to_bits() != (rt[1] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 1 0")
    }

    if E45.to_bits() != (rt[1] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 1 0")
    }

    if E46.to_bits() != (rt[1] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 1 0")
    }

    if E47.to_bits() != (rt[1] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 1 0")
    }

    if E48.to_bits() != (rt[1] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 1 1")
    }

    if E49.to_bits() != (rt[1] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 1 1")
    }

    if E50.to_bits() != (rt[1] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 1 1")
    }

    if E51.to_bits() != (rt[1] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 1 1")
    }

    if E52.to_bits() != (rt[1] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 1 2")
    }

    if E53.to_bits() != (rt[1] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 1 2")
    }

    if E54.to_bits() != (rt[1] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 1 2")
    }

    if E55.to_bits() != (rt[1] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 1 2")
    }

    if E56.to_bits() != (rt[1] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 1 3")
    }

    if E57.to_bits() != (rt[1] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 1 3")
    }

    if E58.to_bits() != (rt[1] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 1 3")
    }

    if E59.to_bits() != (rt[1] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 1 3")
    }

    if E60.to_bits() != (rt[1] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 1 4")
    }

    if E61.to_bits() != (rt[1] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 1 4")
    }

    if E62.to_bits() != (rt[1] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 1 4")
    }

    if E63.to_bits() != (rt[1] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 1 4")
    }

    if E64.to_bits() != (rt[1] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 1 5")
    }

    if E65.to_bits() != (rt[1] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 1 5")
    }

    if E66.to_bits() != (rt[1] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 1 5")
    }

    if E67.to_bits() != (rt[1] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 1 5")
    }

    if E68.to_bits() != (rt[1] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 1 6")
    }

    if E69.to_bits() != (rt[1] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 1 6")
    }

    if E70.to_bits() != (rt[1] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 1 6")
    }

    if E71.to_bits() != (rt[1] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 1 6")
    }

    if E72.to_bits() != (rt[1] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 1 7")
    }

    if E73.to_bits() != (rt[1] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 1 7")
    }

    if E74.to_bits() != (rt[1] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 1 7")
    }

    if E75.to_bits() != (rt[1] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 1 7")
    }

    if E76.to_bits() != (rt[1] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 1 8")
    }

    if E77.to_bits() != (rt[1] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 1 8")
    }

    if E78.to_bits() != (rt[1] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 1 8")
    }

    if E79.to_bits() != (rt[1] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 1 8")
    }

    if E80.to_bits() != (rt[1] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 1 9")
    }

    if E81.to_bits() != (rt[1] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 1 9")
    }

    if E82.to_bits() != (rt[1] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 1 9")
    }

    if E83.to_bits() != (rt[1] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 1 9")
    }

    if E84.to_bits() != (rt[2].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 2")
    }

    if E85.to_bits() != (-rt[2]).bits {
        bad += 1
        io::println("MISMATCH neg 2")
    }

    if E86.to_bits() != (rt[2] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 2 0")
    }

    if E87.to_bits() != (rt[2] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 2 0")
    }

    if E88.to_bits() != (rt[2] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 2 0")
    }

    if E89.to_bits() != (rt[2] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 2 0")
    }

    if E90.to_bits() != (rt[2] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 2 1")
    }

    if E91.to_bits() != (rt[2] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 2 1")
    }

    if E92.to_bits() != (rt[2] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 2 1")
    }

    if E93.to_bits() != (rt[2] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 2 1")
    }

    if E94.to_bits() != (rt[2] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 2 2")
    }

    if E95.to_bits() != (rt[2] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 2 2")
    }

    if E96.to_bits() != (rt[2] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 2 2")
    }

    if E97.to_bits() != (rt[2] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 2 2")
    }

    if E98.to_bits() != (rt[2] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 2 3")
    }

    if E99.to_bits() != (rt[2] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 2 3")
    }

    if E100.to_bits() != (rt[2] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 2 3")
    }

    if E101.to_bits() != (rt[2] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 2 3")
    }

    if E102.to_bits() != (rt[2] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 2 4")
    }

    if E103.to_bits() != (rt[2] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 2 4")
    }

    if E104.to_bits() != (rt[2] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 2 4")
    }

    if E105.to_bits() != (rt[2] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 2 4")
    }

    if E106.to_bits() != (rt[2] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 2 5")
    }

    if E107.to_bits() != (rt[2] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 2 5")
    }

    if E108.to_bits() != (rt[2] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 2 5")
    }

    if E109.to_bits() != (rt[2] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 2 5")
    }

    if E110.to_bits() != (rt[2] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 2 6")
    }

    if E111.to_bits() != (rt[2] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 2 6")
    }

    if E112.to_bits() != (rt[2] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 2 6")
    }

    if E113.to_bits() != (rt[2] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 2 6")
    }

    if E114.to_bits() != (rt[2] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 2 7")
    }

    if E115.to_bits() != (rt[2] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 2 7")
    }

    if E116.to_bits() != (rt[2] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 2 7")
    }

    if E117.to_bits() != (rt[2] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 2 7")
    }

    if E118.to_bits() != (rt[2] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 2 8")
    }

    if E119.to_bits() != (rt[2] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 2 8")
    }

    if E120.to_bits() != (rt[2] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 2 8")
    }

    if E121.to_bits() != (rt[2] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 2 8")
    }

    if E122.to_bits() != (rt[2] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 2 9")
    }

    if E123.to_bits() != (rt[2] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 2 9")
    }

    if E124.to_bits() != (rt[2] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 2 9")
    }

    if E125.to_bits() != (rt[2] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 2 9")
    }

    if E126.to_bits() != (rt[3].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 3")
    }

    if E127.to_bits() != (-rt[3]).bits {
        bad += 1
        io::println("MISMATCH neg 3")
    }

    if E128.to_bits() != (rt[3] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 3 0")
    }

    if E129.to_bits() != (rt[3] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 3 0")
    }

    if E130.to_bits() != (rt[3] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 3 0")
    }

    if E131.to_bits() != (rt[3] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 3 0")
    }

    if E132.to_bits() != (rt[3] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 3 1")
    }

    if E133.to_bits() != (rt[3] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 3 1")
    }

    if E134.to_bits() != (rt[3] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 3 1")
    }

    if E135.to_bits() != (rt[3] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 3 1")
    }

    if E136.to_bits() != (rt[3] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 3 2")
    }

    if E137.to_bits() != (rt[3] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 3 2")
    }

    if E138.to_bits() != (rt[3] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 3 2")
    }

    if E139.to_bits() != (rt[3] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 3 2")
    }

    if E140.to_bits() != (rt[3] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 3 3")
    }

    if E141.to_bits() != (rt[3] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 3 3")
    }

    if E142.to_bits() != (rt[3] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 3 3")
    }

    if E143.to_bits() != (rt[3] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 3 3")
    }

    if E144.to_bits() != (rt[3] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 3 4")
    }

    if E145.to_bits() != (rt[3] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 3 4")
    }

    if E146.to_bits() != (rt[3] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 3 4")
    }

    if E147.to_bits() != (rt[3] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 3 4")
    }

    if E148.to_bits() != (rt[3] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 3 5")
    }

    if E149.to_bits() != (rt[3] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 3 5")
    }

    if E150.to_bits() != (rt[3] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 3 5")
    }

    if E151.to_bits() != (rt[3] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 3 5")
    }

    if E152.to_bits() != (rt[3] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 3 6")
    }

    if E153.to_bits() != (rt[3] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 3 6")
    }

    if E154.to_bits() != (rt[3] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 3 6")
    }

    if E155.to_bits() != (rt[3] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 3 6")
    }

    if E156.to_bits() != (rt[3] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 3 7")
    }

    if E157.to_bits() != (rt[3] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 3 7")
    }

    if E158.to_bits() != (rt[3] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 3 7")
    }

    if E159.to_bits() != (rt[3] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 3 7")
    }

    if E160.to_bits() != (rt[3] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 3 8")
    }

    if E161.to_bits() != (rt[3] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 3 8")
    }

    if E162.to_bits() != (rt[3] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 3 8")
    }

    if E163.to_bits() != (rt[3] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 3 8")
    }

    if E164.to_bits() != (rt[3] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 3 9")
    }

    if E165.to_bits() != (rt[3] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 3 9")
    }

    if E166.to_bits() != (rt[3] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 3 9")
    }

    if E167.to_bits() != (rt[3] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 3 9")
    }

    if E168.to_bits() != (rt[4].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 4")
    }

    if E169.to_bits() != (-rt[4]).bits {
        bad += 1
        io::println("MISMATCH neg 4")
    }

    if E170.to_bits() != (rt[4] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 4 0")
    }

    if E171.to_bits() != (rt[4] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 4 0")
    }

    if E172.to_bits() != (rt[4] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 4 0")
    }

    if E173.to_bits() != (rt[4] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 4 0")
    }

    if E174.to_bits() != (rt[4] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 4 1")
    }

    if E175.to_bits() != (rt[4] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 4 1")
    }

    if E176.to_bits() != (rt[4] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 4 1")
    }

    if E177.to_bits() != (rt[4] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 4 1")
    }

    if E178.to_bits() != (rt[4] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 4 2")
    }

    if E179.to_bits() != (rt[4] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 4 2")
    }

    if E180.to_bits() != (rt[4] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 4 2")
    }

    if E181.to_bits() != (rt[4] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 4 2")
    }

    if E182.to_bits() != (rt[4] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 4 3")
    }

    if E183.to_bits() != (rt[4] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 4 3")
    }

    if E184.to_bits() != (rt[4] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 4 3")
    }

    if E185.to_bits() != (rt[4] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 4 3")
    }

    if E186.to_bits() != (rt[4] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 4 4")
    }

    if E187.to_bits() != (rt[4] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 4 4")
    }

    if E188.to_bits() != (rt[4] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 4 4")
    }

    if E189.to_bits() != (rt[4] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 4 4")
    }

    if E190.to_bits() != (rt[4] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 4 5")
    }

    if E191.to_bits() != (rt[4] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 4 5")
    }

    if E192.to_bits() != (rt[4] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 4 5")
    }

    if E193.to_bits() != (rt[4] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 4 5")
    }

    if E194.to_bits() != (rt[4] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 4 6")
    }

    if E195.to_bits() != (rt[4] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 4 6")
    }

    if E196.to_bits() != (rt[4] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 4 6")
    }

    if E197.to_bits() != (rt[4] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 4 6")
    }

    if E198.to_bits() != (rt[4] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 4 7")
    }

    if E199.to_bits() != (rt[4] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 4 7")
    }

    if E200.to_bits() != (rt[4] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 4 7")
    }

    if E201.to_bits() != (rt[4] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 4 7")
    }

    if E202.to_bits() != (rt[4] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 4 8")
    }

    if E203.to_bits() != (rt[4] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 4 8")
    }

    if E204.to_bits() != (rt[4] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 4 8")
    }

    if E205.to_bits() != (rt[4] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 4 8")
    }

    if E206.to_bits() != (rt[4] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 4 9")
    }

    if E207.to_bits() != (rt[4] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 4 9")
    }

    if E208.to_bits() != (rt[4] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 4 9")
    }

    if E209.to_bits() != (rt[4] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 4 9")
    }

    if E210.to_bits() != (rt[5].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 5")
    }

    if E211.to_bits() != (-rt[5]).bits {
        bad += 1
        io::println("MISMATCH neg 5")
    }

    if E212.to_bits() != (rt[5] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 5 0")
    }

    if E213.to_bits() != (rt[5] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 5 0")
    }

    if E214.to_bits() != (rt[5] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 5 0")
    }

    if E215.to_bits() != (rt[5] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 5 0")
    }

    if E216.to_bits() != (rt[5] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 5 1")
    }

    if E217.to_bits() != (rt[5] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 5 1")
    }

    if E218.to_bits() != (rt[5] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 5 1")
    }

    if E219.to_bits() != (rt[5] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 5 1")
    }

    if E220.to_bits() != (rt[5] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 5 2")
    }

    if E221.to_bits() != (rt[5] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 5 2")
    }

    if E222.to_bits() != (rt[5] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 5 2")
    }

    if E223.to_bits() != (rt[5] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 5 2")
    }

    if E224.to_bits() != (rt[5] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 5 3")
    }

    if E225.to_bits() != (rt[5] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 5 3")
    }

    if E226.to_bits() != (rt[5] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 5 3")
    }

    if E227.to_bits() != (rt[5] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 5 3")
    }

    if E228.to_bits() != (rt[5] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 5 4")
    }

    if E229.to_bits() != (rt[5] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 5 4")
    }

    if E230.to_bits() != (rt[5] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 5 4")
    }

    if E231.to_bits() != (rt[5] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 5 4")
    }

    if E232.to_bits() != (rt[5] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 5 5")
    }

    if E233.to_bits() != (rt[5] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 5 5")
    }

    if E234.to_bits() != (rt[5] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 5 5")
    }

    if E235.to_bits() != (rt[5] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 5 5")
    }

    if E236.to_bits() != (rt[5] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 5 6")
    }

    if E237.to_bits() != (rt[5] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 5 6")
    }

    if E238.to_bits() != (rt[5] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 5 6")
    }

    if E239.to_bits() != (rt[5] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 5 6")
    }

    if E240.to_bits() != (rt[5] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 5 7")
    }

    if E241.to_bits() != (rt[5] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 5 7")
    }

    if E242.to_bits() != (rt[5] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 5 7")
    }

    if E243.to_bits() != (rt[5] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 5 7")
    }

    if E244.to_bits() != (rt[5] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 5 8")
    }

    if E245.to_bits() != (rt[5] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 5 8")
    }

    if E246.to_bits() != (rt[5] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 5 8")
    }

    if E247.to_bits() != (rt[5] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 5 8")
    }

    if E248.to_bits() != (rt[5] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 5 9")
    }

    if E249.to_bits() != (rt[5] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 5 9")
    }

    if E250.to_bits() != (rt[5] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 5 9")
    }

    if E251.to_bits() != (rt[5] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 5 9")
    }

    if E252.to_bits() != (rt[6].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 6")
    }

    if E253.to_bits() != (-rt[6]).bits {
        bad += 1
        io::println("MISMATCH neg 6")
    }

    if E254.to_bits() != (rt[6] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 6 0")
    }

    if E255.to_bits() != (rt[6] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 6 0")
    }

    if E256.to_bits() != (rt[6] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 6 0")
    }

    if E257.to_bits() != (rt[6] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 6 0")
    }

    if E258.to_bits() != (rt[6] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 6 1")
    }

    if E259.to_bits() != (rt[6] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 6 1")
    }

    if E260.to_bits() != (rt[6] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 6 1")
    }

    if E261.to_bits() != (rt[6] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 6 1")
    }

    if E262.to_bits() != (rt[6] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 6 2")
    }

    if E263.to_bits() != (rt[6] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 6 2")
    }

    if E264.to_bits() != (rt[6] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 6 2")
    }

    if E265.to_bits() != (rt[6] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 6 2")
    }

    if E266.to_bits() != (rt[6] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 6 3")
    }

    if E267.to_bits() != (rt[6] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 6 3")
    }

    if E268.to_bits() != (rt[6] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 6 3")
    }

    if E269.to_bits() != (rt[6] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 6 3")
    }

    if E270.to_bits() != (rt[6] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 6 4")
    }

    if E271.to_bits() != (rt[6] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 6 4")
    }

    if E272.to_bits() != (rt[6] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 6 4")
    }

    if E273.to_bits() != (rt[6] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 6 4")
    }

    if E274.to_bits() != (rt[6] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 6 5")
    }

    if E275.to_bits() != (rt[6] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 6 5")
    }

    if E276.to_bits() != (rt[6] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 6 5")
    }

    if E277.to_bits() != (rt[6] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 6 5")
    }

    if E278.to_bits() != (rt[6] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 6 6")
    }

    if E279.to_bits() != (rt[6] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 6 6")
    }

    if E280.to_bits() != (rt[6] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 6 6")
    }

    if E281.to_bits() != (rt[6] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 6 6")
    }

    if E282.to_bits() != (rt[6] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 6 7")
    }

    if E283.to_bits() != (rt[6] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 6 7")
    }

    if E284.to_bits() != (rt[6] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 6 7")
    }

    if E285.to_bits() != (rt[6] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 6 7")
    }

    if E286.to_bits() != (rt[6] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 6 8")
    }

    if E287.to_bits() != (rt[6] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 6 8")
    }

    if E288.to_bits() != (rt[6] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 6 8")
    }

    if E289.to_bits() != (rt[6] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 6 8")
    }

    if E290.to_bits() != (rt[6] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 6 9")
    }

    if E291.to_bits() != (rt[6] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 6 9")
    }

    if E292.to_bits() != (rt[6] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 6 9")
    }

    if E293.to_bits() != (rt[6] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 6 9")
    }

    if E294.to_bits() != (rt[7].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 7")
    }

    if E295.to_bits() != (-rt[7]).bits {
        bad += 1
        io::println("MISMATCH neg 7")
    }

    if E296.to_bits() != (rt[7] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 7 0")
    }

    if E297.to_bits() != (rt[7] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 7 0")
    }

    if E298.to_bits() != (rt[7] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 7 0")
    }

    if E299.to_bits() != (rt[7] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 7 0")
    }

    if E300.to_bits() != (rt[7] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 7 1")
    }

    if E301.to_bits() != (rt[7] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 7 1")
    }

    if E302.to_bits() != (rt[7] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 7 1")
    }

    if E303.to_bits() != (rt[7] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 7 1")
    }

    if E304.to_bits() != (rt[7] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 7 2")
    }

    if E305.to_bits() != (rt[7] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 7 2")
    }

    if E306.to_bits() != (rt[7] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 7 2")
    }

    if E307.to_bits() != (rt[7] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 7 2")
    }

    if E308.to_bits() != (rt[7] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 7 3")
    }

    if E309.to_bits() != (rt[7] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 7 3")
    }

    if E310.to_bits() != (rt[7] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 7 3")
    }

    if E311.to_bits() != (rt[7] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 7 3")
    }

    if E312.to_bits() != (rt[7] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 7 4")
    }

    if E313.to_bits() != (rt[7] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 7 4")
    }

    if E314.to_bits() != (rt[7] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 7 4")
    }

    if E315.to_bits() != (rt[7] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 7 4")
    }

    if E316.to_bits() != (rt[7] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 7 5")
    }

    if E317.to_bits() != (rt[7] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 7 5")
    }

    if E318.to_bits() != (rt[7] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 7 5")
    }

    if E319.to_bits() != (rt[7] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 7 5")
    }

    if E320.to_bits() != (rt[7] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 7 6")
    }

    if E321.to_bits() != (rt[7] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 7 6")
    }

    if E322.to_bits() != (rt[7] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 7 6")
    }

    if E323.to_bits() != (rt[7] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 7 6")
    }

    if E324.to_bits() != (rt[7] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 7 7")
    }

    if E325.to_bits() != (rt[7] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 7 7")
    }

    if E326.to_bits() != (rt[7] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 7 7")
    }

    if E327.to_bits() != (rt[7] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 7 7")
    }

    if E328.to_bits() != (rt[7] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 7 8")
    }

    if E329.to_bits() != (rt[7] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 7 8")
    }

    if E330.to_bits() != (rt[7] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 7 8")
    }

    if E331.to_bits() != (rt[7] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 7 8")
    }

    if E332.to_bits() != (rt[7] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 7 9")
    }

    if E333.to_bits() != (rt[7] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 7 9")
    }

    if E334.to_bits() != (rt[7] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 7 9")
    }

    if E335.to_bits() != (rt[7] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 7 9")
    }

    if E336.to_bits() != (rt[8].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 8")
    }

    if E337.to_bits() != (-rt[8]).bits {
        bad += 1
        io::println("MISMATCH neg 8")
    }

    if E338.to_bits() != (rt[8] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 8 0")
    }

    if E339.to_bits() != (rt[8] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 8 0")
    }

    if E340.to_bits() != (rt[8] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 8 0")
    }

    if E341.to_bits() != (rt[8] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 8 0")
    }

    if E342.to_bits() != (rt[8] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 8 1")
    }

    if E343.to_bits() != (rt[8] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 8 1")
    }

    if E344.to_bits() != (rt[8] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 8 1")
    }

    if E345.to_bits() != (rt[8] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 8 1")
    }

    if E346.to_bits() != (rt[8] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 8 2")
    }

    if E347.to_bits() != (rt[8] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 8 2")
    }

    if E348.to_bits() != (rt[8] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 8 2")
    }

    if E349.to_bits() != (rt[8] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 8 2")
    }

    if E350.to_bits() != (rt[8] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 8 3")
    }

    if E351.to_bits() != (rt[8] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 8 3")
    }

    if E352.to_bits() != (rt[8] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 8 3")
    }

    if E353.to_bits() != (rt[8] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 8 3")
    }

    if E354.to_bits() != (rt[8] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 8 4")
    }

    if E355.to_bits() != (rt[8] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 8 4")
    }

    if E356.to_bits() != (rt[8] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 8 4")
    }

    if E357.to_bits() != (rt[8] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 8 4")
    }

    if E358.to_bits() != (rt[8] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 8 5")
    }

    if E359.to_bits() != (rt[8] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 8 5")
    }

    if E360.to_bits() != (rt[8] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 8 5")
    }

    if E361.to_bits() != (rt[8] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 8 5")
    }

    if E362.to_bits() != (rt[8] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 8 6")
    }

    if E363.to_bits() != (rt[8] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 8 6")
    }

    if E364.to_bits() != (rt[8] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 8 6")
    }

    if E365.to_bits() != (rt[8] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 8 6")
    }

    if E366.to_bits() != (rt[8] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 8 7")
    }

    if E367.to_bits() != (rt[8] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 8 7")
    }

    if E368.to_bits() != (rt[8] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 8 7")
    }

    if E369.to_bits() != (rt[8] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 8 7")
    }

    if E370.to_bits() != (rt[8] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 8 8")
    }

    if E371.to_bits() != (rt[8] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 8 8")
    }

    if E372.to_bits() != (rt[8] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 8 8")
    }

    if E373.to_bits() != (rt[8] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 8 8")
    }

    if E374.to_bits() != (rt[8] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 8 9")
    }

    if E375.to_bits() != (rt[8] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 8 9")
    }

    if E376.to_bits() != (rt[8] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 8 9")
    }

    if E377.to_bits() != (rt[8] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 8 9")
    }

    if E378.to_bits() != (rt[9].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 9")
    }

    if E379.to_bits() != (-rt[9]).bits {
        bad += 1
        io::println("MISMATCH neg 9")
    }

    if E380.to_bits() != (rt[9] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 9 0")
    }

    if E381.to_bits() != (rt[9] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 9 0")
    }

    if E382.to_bits() != (rt[9] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 9 0")
    }

    if E383.to_bits() != (rt[9] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 9 0")
    }

    if E384.to_bits() != (rt[9] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 9 1")
    }

    if E385.to_bits() != (rt[9] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 9 1")
    }

    if E386.to_bits() != (rt[9] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 9 1")
    }

    if E387.to_bits() != (rt[9] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 9 1")
    }

    if E388.to_bits() != (rt[9] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 9 2")
    }

    if E389.to_bits() != (rt[9] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 9 2")
    }

    if E390.to_bits() != (rt[9] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 9 2")
    }

    if E391.to_bits() != (rt[9] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 9 2")
    }

    if E392.to_bits() != (rt[9] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 9 3")
    }

    if E393.to_bits() != (rt[9] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 9 3")
    }

    if E394.to_bits() != (rt[9] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 9 3")
    }

    if E395.to_bits() != (rt[9] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 9 3")
    }

    if E396.to_bits() != (rt[9] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 9 4")
    }

    if E397.to_bits() != (rt[9] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 9 4")
    }

    if E398.to_bits() != (rt[9] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 9 4")
    }

    if E399.to_bits() != (rt[9] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 9 4")
    }

    if E400.to_bits() != (rt[9] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 9 5")
    }

    if E401.to_bits() != (rt[9] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 9 5")
    }

    if E402.to_bits() != (rt[9] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 9 5")
    }

    if E403.to_bits() != (rt[9] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 9 5")
    }

    if E404.to_bits() != (rt[9] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 9 6")
    }

    if E405.to_bits() != (rt[9] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 9 6")
    }

    if E406.to_bits() != (rt[9] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 9 6")
    }

    if E407.to_bits() != (rt[9] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 9 6")
    }

    if E408.to_bits() != (rt[9] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 9 7")
    }

    if E409.to_bits() != (rt[9] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 9 7")
    }

    if E410.to_bits() != (rt[9] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 9 7")
    }

    if E411.to_bits() != (rt[9] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 9 7")
    }

    if E412.to_bits() != (rt[9] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 9 8")
    }

    if E413.to_bits() != (rt[9] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 9 8")
    }

    if E414.to_bits() != (rt[9] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 9 8")
    }

    if E415.to_bits() != (rt[9] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 9 8")
    }

    if E416.to_bits() != (rt[9] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 9 9")
    }

    if E417.to_bits() != (rt[9] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 9 9")
    }

    if E418.to_bits() != (rt[9] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 9 9")
    }

    if E419.to_bits() != (rt[9] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 9 9")
    }

    if E420.to_bits() != (rt[0].fma(rt[1], rt[3])).bits {
        bad += 1
        io::println("MISMATCH fma 0 1 3")
    }

    if E421.to_bits() != (rt[1].fma(rt[6], rt[0])).bits {
        bad += 1
        io::println("MISMATCH fma 1 6 0")
    }

    if E422.to_bits() != (rt[2].fma(rt[1], rt[7])).bits {
        bad += 1
        io::println("MISMATCH fma 2 1 7")
    }

    if E423.to_bits() != (rt[3].fma(rt[6], rt[4])).bits {
        bad += 1
        io::println("MISMATCH fma 3 6 4")
    }

    if E424.to_bits() != (rt[4].fma(rt[1], rt[1])).bits {
        bad += 1
        io::println("MISMATCH fma 4 1 1")
    }

    if E425.to_bits() != (rt[5].fma(rt[6], rt[8])).bits {
        bad += 1
        io::println("MISMATCH fma 5 6 8")
    }

    if E426.to_bits() != (rt[6].fma(rt[1], rt[5])).bits {
        bad += 1
        io::println("MISMATCH fma 6 1 5")
    }

    if E427.to_bits() != (rt[7].fma(rt[6], rt[2])).bits {
        bad += 1
        io::println("MISMATCH fma 7 6 2")
    }

    if E428.to_bits() != (rt[8].fma(rt[1], rt[9])).bits {
        bad += 1
        io::println("MISMATCH fma 8 1 9")
    }

    if E429.to_bits() != (rt[9].fma(rt[6], rt[6])).bits {
        bad += 1
        io::println("MISMATCH fma 9 6 6")
    }

    io::println(f"mismatches {bad} of 430")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: long-tests
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --implicit-check-not=MISMATCH
// CHECK: mismatches 0 of 430
