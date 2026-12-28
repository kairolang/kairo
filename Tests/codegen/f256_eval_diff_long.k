// Differential, f256: an operand table (zeros, 1, 0.1, huge, tiny,
// subnormal) and every unary op, every pair under + - * /, and a spread of
// fma triples, each as an eval constant and at run time over the same
// operands parsed from text. Every eval constant must have the run-time bits.

import std::io

eval A0:   f256 = 0.0
eval A1:   f256 = -0.0
eval A2:   f256 = 1.0
eval A3:   f256 = 1.5
eval A4:   f256 = 3.0
eval A5:   f256 = 0.1
eval A6:   f256 = 7e100
eval A7:   f256 = -2.5e-100
eval A8:   f256 = 1e-78984
eval A9:   f256 = 1e-78950
eval A10:  f256 = 1e78900
eval A11:  f256 = 2.0
eval E0:   f256 = A0.sqrt()
eval E1:   f256 = -A0
eval E2:   f256 = A0 + A0
eval E3:   f256 = A0 - A0
eval E4:   f256 = A0 * A0
eval E5:   f256 = A0 / A0
eval E6:   f256 = A0 + A1
eval E7:   f256 = A0 - A1
eval E8:   f256 = A0 * A1
eval E9:   f256 = A0 / A1
eval E10:  f256 = A0 + A2
eval E11:  f256 = A0 - A2
eval E12:  f256 = A0 * A2
eval E13:  f256 = A0 / A2
eval E14:  f256 = A0 + A3
eval E15:  f256 = A0 - A3
eval E16:  f256 = A0 * A3
eval E17:  f256 = A0 / A3
eval E18:  f256 = A0 + A4
eval E19:  f256 = A0 - A4
eval E20:  f256 = A0 * A4
eval E21:  f256 = A0 / A4
eval E22:  f256 = A0 + A5
eval E23:  f256 = A0 - A5
eval E24:  f256 = A0 * A5
eval E25:  f256 = A0 / A5
eval E26:  f256 = A0 + A6
eval E27:  f256 = A0 - A6
eval E28:  f256 = A0 * A6
eval E29:  f256 = A0 / A6
eval E30:  f256 = A0 + A7
eval E31:  f256 = A0 - A7
eval E32:  f256 = A0 * A7
eval E33:  f256 = A0 / A7
eval E34:  f256 = A0 + A8
eval E35:  f256 = A0 - A8
eval E36:  f256 = A0 * A8
eval E37:  f256 = A0 / A8
eval E38:  f256 = A0 + A9
eval E39:  f256 = A0 - A9
eval E40:  f256 = A0 * A9
eval E41:  f256 = A0 / A9
eval E42:  f256 = A0 + A10
eval E43:  f256 = A0 - A10
eval E44:  f256 = A0 * A10
eval E45:  f256 = A0 / A10
eval E46:  f256 = A0 + A11
eval E47:  f256 = A0 - A11
eval E48:  f256 = A0 * A11
eval E49:  f256 = A0 / A11
eval E50:  f256 = A1.sqrt()
eval E51:  f256 = -A1
eval E52:  f256 = A1 + A0
eval E53:  f256 = A1 - A0
eval E54:  f256 = A1 * A0
eval E55:  f256 = A1 / A0
eval E56:  f256 = A1 + A1
eval E57:  f256 = A1 - A1
eval E58:  f256 = A1 * A1
eval E59:  f256 = A1 / A1
eval E60:  f256 = A1 + A2
eval E61:  f256 = A1 - A2
eval E62:  f256 = A1 * A2
eval E63:  f256 = A1 / A2
eval E64:  f256 = A1 + A3
eval E65:  f256 = A1 - A3
eval E66:  f256 = A1 * A3
eval E67:  f256 = A1 / A3
eval E68:  f256 = A1 + A4
eval E69:  f256 = A1 - A4
eval E70:  f256 = A1 * A4
eval E71:  f256 = A1 / A4
eval E72:  f256 = A1 + A5
eval E73:  f256 = A1 - A5
eval E74:  f256 = A1 * A5
eval E75:  f256 = A1 / A5
eval E76:  f256 = A1 + A6
eval E77:  f256 = A1 - A6
eval E78:  f256 = A1 * A6
eval E79:  f256 = A1 / A6
eval E80:  f256 = A1 + A7
eval E81:  f256 = A1 - A7
eval E82:  f256 = A1 * A7
eval E83:  f256 = A1 / A7
eval E84:  f256 = A1 + A8
eval E85:  f256 = A1 - A8
eval E86:  f256 = A1 * A8
eval E87:  f256 = A1 / A8
eval E88:  f256 = A1 + A9
eval E89:  f256 = A1 - A9
eval E90:  f256 = A1 * A9
eval E91:  f256 = A1 / A9
eval E92:  f256 = A1 + A10
eval E93:  f256 = A1 - A10
eval E94:  f256 = A1 * A10
eval E95:  f256 = A1 / A10
eval E96:  f256 = A1 + A11
eval E97:  f256 = A1 - A11
eval E98:  f256 = A1 * A11
eval E99:  f256 = A1 / A11
eval E100: f256 = A2.sqrt()
eval E101: f256 = -A2
eval E102: f256 = A2 + A0
eval E103: f256 = A2 - A0
eval E104: f256 = A2 * A0
eval E105: f256 = A2 / A0
eval E106: f256 = A2 + A1
eval E107: f256 = A2 - A1
eval E108: f256 = A2 * A1
eval E109: f256 = A2 / A1
eval E110: f256 = A2 + A2
eval E111: f256 = A2 - A2
eval E112: f256 = A2 * A2
eval E113: f256 = A2 / A2
eval E114: f256 = A2 + A3
eval E115: f256 = A2 - A3
eval E116: f256 = A2 * A3
eval E117: f256 = A2 / A3
eval E118: f256 = A2 + A4
eval E119: f256 = A2 - A4
eval E120: f256 = A2 * A4
eval E121: f256 = A2 / A4
eval E122: f256 = A2 + A5
eval E123: f256 = A2 - A5
eval E124: f256 = A2 * A5
eval E125: f256 = A2 / A5
eval E126: f256 = A2 + A6
eval E127: f256 = A2 - A6
eval E128: f256 = A2 * A6
eval E129: f256 = A2 / A6
eval E130: f256 = A2 + A7
eval E131: f256 = A2 - A7
eval E132: f256 = A2 * A7
eval E133: f256 = A2 / A7
eval E134: f256 = A2 + A8
eval E135: f256 = A2 - A8
eval E136: f256 = A2 * A8
eval E137: f256 = A2 / A8
eval E138: f256 = A2 + A9
eval E139: f256 = A2 - A9
eval E140: f256 = A2 * A9
eval E141: f256 = A2 / A9
eval E142: f256 = A2 + A10
eval E143: f256 = A2 - A10
eval E144: f256 = A2 * A10
eval E145: f256 = A2 / A10
eval E146: f256 = A2 + A11
eval E147: f256 = A2 - A11
eval E148: f256 = A2 * A11
eval E149: f256 = A2 / A11
eval E150: f256 = A3.sqrt()
eval E151: f256 = -A3
eval E152: f256 = A3 + A0
eval E153: f256 = A3 - A0
eval E154: f256 = A3 * A0
eval E155: f256 = A3 / A0
eval E156: f256 = A3 + A1
eval E157: f256 = A3 - A1
eval E158: f256 = A3 * A1
eval E159: f256 = A3 / A1
eval E160: f256 = A3 + A2
eval E161: f256 = A3 - A2
eval E162: f256 = A3 * A2
eval E163: f256 = A3 / A2
eval E164: f256 = A3 + A3
eval E165: f256 = A3 - A3
eval E166: f256 = A3 * A3
eval E167: f256 = A3 / A3
eval E168: f256 = A3 + A4
eval E169: f256 = A3 - A4
eval E170: f256 = A3 * A4
eval E171: f256 = A3 / A4
eval E172: f256 = A3 + A5
eval E173: f256 = A3 - A5
eval E174: f256 = A3 * A5
eval E175: f256 = A3 / A5
eval E176: f256 = A3 + A6
eval E177: f256 = A3 - A6
eval E178: f256 = A3 * A6
eval E179: f256 = A3 / A6
eval E180: f256 = A3 + A7
eval E181: f256 = A3 - A7
eval E182: f256 = A3 * A7
eval E183: f256 = A3 / A7
eval E184: f256 = A3 + A8
eval E185: f256 = A3 - A8
eval E186: f256 = A3 * A8
eval E187: f256 = A3 / A8
eval E188: f256 = A3 + A9
eval E189: f256 = A3 - A9
eval E190: f256 = A3 * A9
eval E191: f256 = A3 / A9
eval E192: f256 = A3 + A10
eval E193: f256 = A3 - A10
eval E194: f256 = A3 * A10
eval E195: f256 = A3 / A10
eval E196: f256 = A3 + A11
eval E197: f256 = A3 - A11
eval E198: f256 = A3 * A11
eval E199: f256 = A3 / A11
eval E200: f256 = A4.sqrt()
eval E201: f256 = -A4
eval E202: f256 = A4 + A0
eval E203: f256 = A4 - A0
eval E204: f256 = A4 * A0
eval E205: f256 = A4 / A0
eval E206: f256 = A4 + A1
eval E207: f256 = A4 - A1
eval E208: f256 = A4 * A1
eval E209: f256 = A4 / A1
eval E210: f256 = A4 + A2
eval E211: f256 = A4 - A2
eval E212: f256 = A4 * A2
eval E213: f256 = A4 / A2
eval E214: f256 = A4 + A3
eval E215: f256 = A4 - A3
eval E216: f256 = A4 * A3
eval E217: f256 = A4 / A3
eval E218: f256 = A4 + A4
eval E219: f256 = A4 - A4
eval E220: f256 = A4 * A4
eval E221: f256 = A4 / A4
eval E222: f256 = A4 + A5
eval E223: f256 = A4 - A5
eval E224: f256 = A4 * A5
eval E225: f256 = A4 / A5
eval E226: f256 = A4 + A6
eval E227: f256 = A4 - A6
eval E228: f256 = A4 * A6
eval E229: f256 = A4 / A6
eval E230: f256 = A4 + A7
eval E231: f256 = A4 - A7
eval E232: f256 = A4 * A7
eval E233: f256 = A4 / A7
eval E234: f256 = A4 + A8
eval E235: f256 = A4 - A8
eval E236: f256 = A4 * A8
eval E237: f256 = A4 / A8
eval E238: f256 = A4 + A9
eval E239: f256 = A4 - A9
eval E240: f256 = A4 * A9
eval E241: f256 = A4 / A9
eval E242: f256 = A4 + A10
eval E243: f256 = A4 - A10
eval E244: f256 = A4 * A10
eval E245: f256 = A4 / A10
eval E246: f256 = A4 + A11
eval E247: f256 = A4 - A11
eval E248: f256 = A4 * A11
eval E249: f256 = A4 / A11
eval E250: f256 = A5.sqrt()
eval E251: f256 = -A5
eval E252: f256 = A5 + A0
eval E253: f256 = A5 - A0
eval E254: f256 = A5 * A0
eval E255: f256 = A5 / A0
eval E256: f256 = A5 + A1
eval E257: f256 = A5 - A1
eval E258: f256 = A5 * A1
eval E259: f256 = A5 / A1
eval E260: f256 = A5 + A2
eval E261: f256 = A5 - A2
eval E262: f256 = A5 * A2
eval E263: f256 = A5 / A2
eval E264: f256 = A5 + A3
eval E265: f256 = A5 - A3
eval E266: f256 = A5 * A3
eval E267: f256 = A5 / A3
eval E268: f256 = A5 + A4
eval E269: f256 = A5 - A4
eval E270: f256 = A5 * A4
eval E271: f256 = A5 / A4
eval E272: f256 = A5 + A5
eval E273: f256 = A5 - A5
eval E274: f256 = A5 * A5
eval E275: f256 = A5 / A5
eval E276: f256 = A5 + A6
eval E277: f256 = A5 - A6
eval E278: f256 = A5 * A6
eval E279: f256 = A5 / A6
eval E280: f256 = A5 + A7
eval E281: f256 = A5 - A7
eval E282: f256 = A5 * A7
eval E283: f256 = A5 / A7
eval E284: f256 = A5 + A8
eval E285: f256 = A5 - A8
eval E286: f256 = A5 * A8
eval E287: f256 = A5 / A8
eval E288: f256 = A5 + A9
eval E289: f256 = A5 - A9
eval E290: f256 = A5 * A9
eval E291: f256 = A5 / A9
eval E292: f256 = A5 + A10
eval E293: f256 = A5 - A10
eval E294: f256 = A5 * A10
eval E295: f256 = A5 / A10
eval E296: f256 = A5 + A11
eval E297: f256 = A5 - A11
eval E298: f256 = A5 * A11
eval E299: f256 = A5 / A11
eval E300: f256 = A6.sqrt()
eval E301: f256 = -A6
eval E302: f256 = A6 + A0
eval E303: f256 = A6 - A0
eval E304: f256 = A6 * A0
eval E305: f256 = A6 / A0
eval E306: f256 = A6 + A1
eval E307: f256 = A6 - A1
eval E308: f256 = A6 * A1
eval E309: f256 = A6 / A1
eval E310: f256 = A6 + A2
eval E311: f256 = A6 - A2
eval E312: f256 = A6 * A2
eval E313: f256 = A6 / A2
eval E314: f256 = A6 + A3
eval E315: f256 = A6 - A3
eval E316: f256 = A6 * A3
eval E317: f256 = A6 / A3
eval E318: f256 = A6 + A4
eval E319: f256 = A6 - A4
eval E320: f256 = A6 * A4
eval E321: f256 = A6 / A4
eval E322: f256 = A6 + A5
eval E323: f256 = A6 - A5
eval E324: f256 = A6 * A5
eval E325: f256 = A6 / A5
eval E326: f256 = A6 + A6
eval E327: f256 = A6 - A6
eval E328: f256 = A6 * A6
eval E329: f256 = A6 / A6
eval E330: f256 = A6 + A7
eval E331: f256 = A6 - A7
eval E332: f256 = A6 * A7
eval E333: f256 = A6 / A7
eval E334: f256 = A6 + A8
eval E335: f256 = A6 - A8
eval E336: f256 = A6 * A8
eval E337: f256 = A6 / A8
eval E338: f256 = A6 + A9
eval E339: f256 = A6 - A9
eval E340: f256 = A6 * A9
eval E341: f256 = A6 / A9
eval E342: f256 = A6 + A10
eval E343: f256 = A6 - A10
eval E344: f256 = A6 * A10
eval E345: f256 = A6 / A10
eval E346: f256 = A6 + A11
eval E347: f256 = A6 - A11
eval E348: f256 = A6 * A11
eval E349: f256 = A6 / A11
eval E350: f256 = A7.sqrt()
eval E351: f256 = -A7
eval E352: f256 = A7 + A0
eval E353: f256 = A7 - A0
eval E354: f256 = A7 * A0
eval E355: f256 = A7 / A0
eval E356: f256 = A7 + A1
eval E357: f256 = A7 - A1
eval E358: f256 = A7 * A1
eval E359: f256 = A7 / A1
eval E360: f256 = A7 + A2
eval E361: f256 = A7 - A2
eval E362: f256 = A7 * A2
eval E363: f256 = A7 / A2
eval E364: f256 = A7 + A3
eval E365: f256 = A7 - A3
eval E366: f256 = A7 * A3
eval E367: f256 = A7 / A3
eval E368: f256 = A7 + A4
eval E369: f256 = A7 - A4
eval E370: f256 = A7 * A4
eval E371: f256 = A7 / A4
eval E372: f256 = A7 + A5
eval E373: f256 = A7 - A5
eval E374: f256 = A7 * A5
eval E375: f256 = A7 / A5
eval E376: f256 = A7 + A6
eval E377: f256 = A7 - A6
eval E378: f256 = A7 * A6
eval E379: f256 = A7 / A6
eval E380: f256 = A7 + A7
eval E381: f256 = A7 - A7
eval E382: f256 = A7 * A7
eval E383: f256 = A7 / A7
eval E384: f256 = A7 + A8
eval E385: f256 = A7 - A8
eval E386: f256 = A7 * A8
eval E387: f256 = A7 / A8
eval E388: f256 = A7 + A9
eval E389: f256 = A7 - A9
eval E390: f256 = A7 * A9
eval E391: f256 = A7 / A9
eval E392: f256 = A7 + A10
eval E393: f256 = A7 - A10
eval E394: f256 = A7 * A10
eval E395: f256 = A7 / A10
eval E396: f256 = A7 + A11
eval E397: f256 = A7 - A11
eval E398: f256 = A7 * A11
eval E399: f256 = A7 / A11
eval E400: f256 = A8.sqrt()
eval E401: f256 = -A8
eval E402: f256 = A8 + A0
eval E403: f256 = A8 - A0
eval E404: f256 = A8 * A0
eval E405: f256 = A8 / A0
eval E406: f256 = A8 + A1
eval E407: f256 = A8 - A1
eval E408: f256 = A8 * A1
eval E409: f256 = A8 / A1
eval E410: f256 = A8 + A2
eval E411: f256 = A8 - A2
eval E412: f256 = A8 * A2
eval E413: f256 = A8 / A2
eval E414: f256 = A8 + A3
eval E415: f256 = A8 - A3
eval E416: f256 = A8 * A3
eval E417: f256 = A8 / A3
eval E418: f256 = A8 + A4
eval E419: f256 = A8 - A4
eval E420: f256 = A8 * A4
eval E421: f256 = A8 / A4
eval E422: f256 = A8 + A5
eval E423: f256 = A8 - A5
eval E424: f256 = A8 * A5
eval E425: f256 = A8 / A5
eval E426: f256 = A8 + A6
eval E427: f256 = A8 - A6
eval E428: f256 = A8 * A6
eval E429: f256 = A8 / A6
eval E430: f256 = A8 + A7
eval E431: f256 = A8 - A7
eval E432: f256 = A8 * A7
eval E433: f256 = A8 / A7
eval E434: f256 = A8 + A8
eval E435: f256 = A8 - A8
eval E436: f256 = A8 * A8
eval E437: f256 = A8 / A8
eval E438: f256 = A8 + A9
eval E439: f256 = A8 - A9
eval E440: f256 = A8 * A9
eval E441: f256 = A8 / A9
eval E442: f256 = A8 + A10
eval E443: f256 = A8 - A10
eval E444: f256 = A8 * A10
eval E445: f256 = A8 / A10
eval E446: f256 = A8 + A11
eval E447: f256 = A8 - A11
eval E448: f256 = A8 * A11
eval E449: f256 = A8 / A11
eval E450: f256 = A9.sqrt()
eval E451: f256 = -A9
eval E452: f256 = A9 + A0
eval E453: f256 = A9 - A0
eval E454: f256 = A9 * A0
eval E455: f256 = A9 / A0
eval E456: f256 = A9 + A1
eval E457: f256 = A9 - A1
eval E458: f256 = A9 * A1
eval E459: f256 = A9 / A1
eval E460: f256 = A9 + A2
eval E461: f256 = A9 - A2
eval E462: f256 = A9 * A2
eval E463: f256 = A9 / A2
eval E464: f256 = A9 + A3
eval E465: f256 = A9 - A3
eval E466: f256 = A9 * A3
eval E467: f256 = A9 / A3
eval E468: f256 = A9 + A4
eval E469: f256 = A9 - A4
eval E470: f256 = A9 * A4
eval E471: f256 = A9 / A4
eval E472: f256 = A9 + A5
eval E473: f256 = A9 - A5
eval E474: f256 = A9 * A5
eval E475: f256 = A9 / A5
eval E476: f256 = A9 + A6
eval E477: f256 = A9 - A6
eval E478: f256 = A9 * A6
eval E479: f256 = A9 / A6
eval E480: f256 = A9 + A7
eval E481: f256 = A9 - A7
eval E482: f256 = A9 * A7
eval E483: f256 = A9 / A7
eval E484: f256 = A9 + A8
eval E485: f256 = A9 - A8
eval E486: f256 = A9 * A8
eval E487: f256 = A9 / A8
eval E488: f256 = A9 + A9
eval E489: f256 = A9 - A9
eval E490: f256 = A9 * A9
eval E491: f256 = A9 / A9
eval E492: f256 = A9 + A10
eval E493: f256 = A9 - A10
eval E494: f256 = A9 * A10
eval E495: f256 = A9 / A10
eval E496: f256 = A9 + A11
eval E497: f256 = A9 - A11
eval E498: f256 = A9 * A11
eval E499: f256 = A9 / A11
eval E500: f256 = A10.sqrt()
eval E501: f256 = -A10
eval E502: f256 = A10 + A0
eval E503: f256 = A10 - A0
eval E504: f256 = A10 * A0
eval E505: f256 = A10 / A0
eval E506: f256 = A10 + A1
eval E507: f256 = A10 - A1
eval E508: f256 = A10 * A1
eval E509: f256 = A10 / A1
eval E510: f256 = A10 + A2
eval E511: f256 = A10 - A2
eval E512: f256 = A10 * A2
eval E513: f256 = A10 / A2
eval E514: f256 = A10 + A3
eval E515: f256 = A10 - A3
eval E516: f256 = A10 * A3
eval E517: f256 = A10 / A3
eval E518: f256 = A10 + A4
eval E519: f256 = A10 - A4
eval E520: f256 = A10 * A4
eval E521: f256 = A10 / A4
eval E522: f256 = A10 + A5
eval E523: f256 = A10 - A5
eval E524: f256 = A10 * A5
eval E525: f256 = A10 / A5
eval E526: f256 = A10 + A6
eval E527: f256 = A10 - A6
eval E528: f256 = A10 * A6
eval E529: f256 = A10 / A6
eval E530: f256 = A10 + A7
eval E531: f256 = A10 - A7
eval E532: f256 = A10 * A7
eval E533: f256 = A10 / A7
eval E534: f256 = A10 + A8
eval E535: f256 = A10 - A8
eval E536: f256 = A10 * A8
eval E537: f256 = A10 / A8
eval E538: f256 = A10 + A9
eval E539: f256 = A10 - A9
eval E540: f256 = A10 * A9
eval E541: f256 = A10 / A9
eval E542: f256 = A10 + A10
eval E543: f256 = A10 - A10
eval E544: f256 = A10 * A10
eval E545: f256 = A10 / A10
eval E546: f256 = A10 + A11
eval E547: f256 = A10 - A11
eval E548: f256 = A10 * A11
eval E549: f256 = A10 / A11
eval E550: f256 = A11.sqrt()
eval E551: f256 = -A11
eval E552: f256 = A11 + A0
eval E553: f256 = A11 - A0
eval E554: f256 = A11 * A0
eval E555: f256 = A11 / A0
eval E556: f256 = A11 + A1
eval E557: f256 = A11 - A1
eval E558: f256 = A11 * A1
eval E559: f256 = A11 / A1
eval E560: f256 = A11 + A2
eval E561: f256 = A11 - A2
eval E562: f256 = A11 * A2
eval E563: f256 = A11 / A2
eval E564: f256 = A11 + A3
eval E565: f256 = A11 - A3
eval E566: f256 = A11 * A3
eval E567: f256 = A11 / A3
eval E568: f256 = A11 + A4
eval E569: f256 = A11 - A4
eval E570: f256 = A11 * A4
eval E571: f256 = A11 / A4
eval E572: f256 = A11 + A5
eval E573: f256 = A11 - A5
eval E574: f256 = A11 * A5
eval E575: f256 = A11 / A5
eval E576: f256 = A11 + A6
eval E577: f256 = A11 - A6
eval E578: f256 = A11 * A6
eval E579: f256 = A11 / A6
eval E580: f256 = A11 + A7
eval E581: f256 = A11 - A7
eval E582: f256 = A11 * A7
eval E583: f256 = A11 / A7
eval E584: f256 = A11 + A8
eval E585: f256 = A11 - A8
eval E586: f256 = A11 * A8
eval E587: f256 = A11 / A8
eval E588: f256 = A11 + A9
eval E589: f256 = A11 - A9
eval E590: f256 = A11 * A9
eval E591: f256 = A11 / A9
eval E592: f256 = A11 + A10
eval E593: f256 = A11 - A10
eval E594: f256 = A11 * A10
eval E595: f256 = A11 / A10
eval E596: f256 = A11 + A11
eval E597: f256 = A11 - A11
eval E598: f256 = A11 * A11
eval E599: f256 = A11 / A11
eval E600: f256 = A0.fma(A1, A3)
eval E601: f256 = A1.fma(A6, A10)
eval E602: f256 = A2.fma(A11, A5)
eval E603: f256 = A3.fma(A4, A0)
eval E604: f256 = A4.fma(A9, A7)
eval E605: f256 = A5.fma(A2, A2)
eval E606: f256 = A6.fma(A7, A9)
eval E607: f256 = A7.fma(A0, A4)
eval E608: f256 = A8.fma(A5, A11)
eval E609: f256 = A9.fma(A10, A6)
eval E610: f256 = A10.fma(A3, A1)
eval E611: f256 = A11.fma(A8, A8)

fn main() -> i32 {
    var rt: [F256]
    var strs: [string] = [
        "0.0",      "-0.0",     "1.0",     "1.5", "3.0", "0.1", "7e100", "-2.5e-100",
        "1e-78984", "1e-78950", "1e78900", "2.0",
    ]

    for var i: usize = 0; i < strs.size(); ++i {
        rt.push(unwrap!(F256::from_string(strs[i])))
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

    if E42.to_bits() != (rt[0] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 0 10")
    }

    if E43.to_bits() != (rt[0] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 0 10")
    }

    if E44.to_bits() != (rt[0] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 0 10")
    }

    if E45.to_bits() != (rt[0] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 0 10")
    }

    if E46.to_bits() != (rt[0] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 0 11")
    }

    if E47.to_bits() != (rt[0] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 0 11")
    }

    if E48.to_bits() != (rt[0] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 0 11")
    }

    if E49.to_bits() != (rt[0] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 0 11")
    }

    if E50.to_bits() != (rt[1].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 1")
    }

    if E51.to_bits() != (-rt[1]).bits {
        bad += 1
        io::println("MISMATCH neg 1")
    }

    if E52.to_bits() != (rt[1] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 1 0")
    }

    if E53.to_bits() != (rt[1] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 1 0")
    }

    if E54.to_bits() != (rt[1] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 1 0")
    }

    if E55.to_bits() != (rt[1] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 1 0")
    }

    if E56.to_bits() != (rt[1] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 1 1")
    }

    if E57.to_bits() != (rt[1] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 1 1")
    }

    if E58.to_bits() != (rt[1] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 1 1")
    }

    if E59.to_bits() != (rt[1] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 1 1")
    }

    if E60.to_bits() != (rt[1] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 1 2")
    }

    if E61.to_bits() != (rt[1] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 1 2")
    }

    if E62.to_bits() != (rt[1] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 1 2")
    }

    if E63.to_bits() != (rt[1] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 1 2")
    }

    if E64.to_bits() != (rt[1] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 1 3")
    }

    if E65.to_bits() != (rt[1] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 1 3")
    }

    if E66.to_bits() != (rt[1] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 1 3")
    }

    if E67.to_bits() != (rt[1] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 1 3")
    }

    if E68.to_bits() != (rt[1] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 1 4")
    }

    if E69.to_bits() != (rt[1] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 1 4")
    }

    if E70.to_bits() != (rt[1] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 1 4")
    }

    if E71.to_bits() != (rt[1] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 1 4")
    }

    if E72.to_bits() != (rt[1] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 1 5")
    }

    if E73.to_bits() != (rt[1] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 1 5")
    }

    if E74.to_bits() != (rt[1] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 1 5")
    }

    if E75.to_bits() != (rt[1] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 1 5")
    }

    if E76.to_bits() != (rt[1] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 1 6")
    }

    if E77.to_bits() != (rt[1] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 1 6")
    }

    if E78.to_bits() != (rt[1] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 1 6")
    }

    if E79.to_bits() != (rt[1] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 1 6")
    }

    if E80.to_bits() != (rt[1] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 1 7")
    }

    if E81.to_bits() != (rt[1] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 1 7")
    }

    if E82.to_bits() != (rt[1] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 1 7")
    }

    if E83.to_bits() != (rt[1] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 1 7")
    }

    if E84.to_bits() != (rt[1] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 1 8")
    }

    if E85.to_bits() != (rt[1] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 1 8")
    }

    if E86.to_bits() != (rt[1] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 1 8")
    }

    if E87.to_bits() != (rt[1] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 1 8")
    }

    if E88.to_bits() != (rt[1] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 1 9")
    }

    if E89.to_bits() != (rt[1] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 1 9")
    }

    if E90.to_bits() != (rt[1] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 1 9")
    }

    if E91.to_bits() != (rt[1] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 1 9")
    }

    if E92.to_bits() != (rt[1] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 1 10")
    }

    if E93.to_bits() != (rt[1] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 1 10")
    }

    if E94.to_bits() != (rt[1] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 1 10")
    }

    if E95.to_bits() != (rt[1] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 1 10")
    }

    if E96.to_bits() != (rt[1] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 1 11")
    }

    if E97.to_bits() != (rt[1] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 1 11")
    }

    if E98.to_bits() != (rt[1] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 1 11")
    }

    if E99.to_bits() != (rt[1] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 1 11")
    }

    if E100.to_bits() != (rt[2].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 2")
    }

    if E101.to_bits() != (-rt[2]).bits {
        bad += 1
        io::println("MISMATCH neg 2")
    }

    if E102.to_bits() != (rt[2] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 2 0")
    }

    if E103.to_bits() != (rt[2] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 2 0")
    }

    if E104.to_bits() != (rt[2] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 2 0")
    }

    if E105.to_bits() != (rt[2] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 2 0")
    }

    if E106.to_bits() != (rt[2] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 2 1")
    }

    if E107.to_bits() != (rt[2] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 2 1")
    }

    if E108.to_bits() != (rt[2] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 2 1")
    }

    if E109.to_bits() != (rt[2] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 2 1")
    }

    if E110.to_bits() != (rt[2] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 2 2")
    }

    if E111.to_bits() != (rt[2] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 2 2")
    }

    if E112.to_bits() != (rt[2] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 2 2")
    }

    if E113.to_bits() != (rt[2] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 2 2")
    }

    if E114.to_bits() != (rt[2] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 2 3")
    }

    if E115.to_bits() != (rt[2] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 2 3")
    }

    if E116.to_bits() != (rt[2] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 2 3")
    }

    if E117.to_bits() != (rt[2] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 2 3")
    }

    if E118.to_bits() != (rt[2] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 2 4")
    }

    if E119.to_bits() != (rt[2] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 2 4")
    }

    if E120.to_bits() != (rt[2] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 2 4")
    }

    if E121.to_bits() != (rt[2] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 2 4")
    }

    if E122.to_bits() != (rt[2] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 2 5")
    }

    if E123.to_bits() != (rt[2] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 2 5")
    }

    if E124.to_bits() != (rt[2] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 2 5")
    }

    if E125.to_bits() != (rt[2] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 2 5")
    }

    if E126.to_bits() != (rt[2] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 2 6")
    }

    if E127.to_bits() != (rt[2] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 2 6")
    }

    if E128.to_bits() != (rt[2] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 2 6")
    }

    if E129.to_bits() != (rt[2] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 2 6")
    }

    if E130.to_bits() != (rt[2] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 2 7")
    }

    if E131.to_bits() != (rt[2] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 2 7")
    }

    if E132.to_bits() != (rt[2] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 2 7")
    }

    if E133.to_bits() != (rt[2] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 2 7")
    }

    if E134.to_bits() != (rt[2] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 2 8")
    }

    if E135.to_bits() != (rt[2] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 2 8")
    }

    if E136.to_bits() != (rt[2] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 2 8")
    }

    if E137.to_bits() != (rt[2] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 2 8")
    }

    if E138.to_bits() != (rt[2] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 2 9")
    }

    if E139.to_bits() != (rt[2] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 2 9")
    }

    if E140.to_bits() != (rt[2] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 2 9")
    }

    if E141.to_bits() != (rt[2] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 2 9")
    }

    if E142.to_bits() != (rt[2] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 2 10")
    }

    if E143.to_bits() != (rt[2] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 2 10")
    }

    if E144.to_bits() != (rt[2] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 2 10")
    }

    if E145.to_bits() != (rt[2] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 2 10")
    }

    if E146.to_bits() != (rt[2] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 2 11")
    }

    if E147.to_bits() != (rt[2] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 2 11")
    }

    if E148.to_bits() != (rt[2] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 2 11")
    }

    if E149.to_bits() != (rt[2] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 2 11")
    }

    if E150.to_bits() != (rt[3].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 3")
    }

    if E151.to_bits() != (-rt[3]).bits {
        bad += 1
        io::println("MISMATCH neg 3")
    }

    if E152.to_bits() != (rt[3] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 3 0")
    }

    if E153.to_bits() != (rt[3] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 3 0")
    }

    if E154.to_bits() != (rt[3] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 3 0")
    }

    if E155.to_bits() != (rt[3] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 3 0")
    }

    if E156.to_bits() != (rt[3] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 3 1")
    }

    if E157.to_bits() != (rt[3] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 3 1")
    }

    if E158.to_bits() != (rt[3] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 3 1")
    }

    if E159.to_bits() != (rt[3] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 3 1")
    }

    if E160.to_bits() != (rt[3] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 3 2")
    }

    if E161.to_bits() != (rt[3] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 3 2")
    }

    if E162.to_bits() != (rt[3] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 3 2")
    }

    if E163.to_bits() != (rt[3] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 3 2")
    }

    if E164.to_bits() != (rt[3] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 3 3")
    }

    if E165.to_bits() != (rt[3] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 3 3")
    }

    if E166.to_bits() != (rt[3] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 3 3")
    }

    if E167.to_bits() != (rt[3] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 3 3")
    }

    if E168.to_bits() != (rt[3] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 3 4")
    }

    if E169.to_bits() != (rt[3] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 3 4")
    }

    if E170.to_bits() != (rt[3] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 3 4")
    }

    if E171.to_bits() != (rt[3] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 3 4")
    }

    if E172.to_bits() != (rt[3] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 3 5")
    }

    if E173.to_bits() != (rt[3] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 3 5")
    }

    if E174.to_bits() != (rt[3] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 3 5")
    }

    if E175.to_bits() != (rt[3] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 3 5")
    }

    if E176.to_bits() != (rt[3] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 3 6")
    }

    if E177.to_bits() != (rt[3] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 3 6")
    }

    if E178.to_bits() != (rt[3] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 3 6")
    }

    if E179.to_bits() != (rt[3] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 3 6")
    }

    if E180.to_bits() != (rt[3] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 3 7")
    }

    if E181.to_bits() != (rt[3] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 3 7")
    }

    if E182.to_bits() != (rt[3] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 3 7")
    }

    if E183.to_bits() != (rt[3] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 3 7")
    }

    if E184.to_bits() != (rt[3] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 3 8")
    }

    if E185.to_bits() != (rt[3] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 3 8")
    }

    if E186.to_bits() != (rt[3] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 3 8")
    }

    if E187.to_bits() != (rt[3] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 3 8")
    }

    if E188.to_bits() != (rt[3] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 3 9")
    }

    if E189.to_bits() != (rt[3] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 3 9")
    }

    if E190.to_bits() != (rt[3] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 3 9")
    }

    if E191.to_bits() != (rt[3] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 3 9")
    }

    if E192.to_bits() != (rt[3] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 3 10")
    }

    if E193.to_bits() != (rt[3] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 3 10")
    }

    if E194.to_bits() != (rt[3] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 3 10")
    }

    if E195.to_bits() != (rt[3] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 3 10")
    }

    if E196.to_bits() != (rt[3] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 3 11")
    }

    if E197.to_bits() != (rt[3] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 3 11")
    }

    if E198.to_bits() != (rt[3] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 3 11")
    }

    if E199.to_bits() != (rt[3] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 3 11")
    }

    if E200.to_bits() != (rt[4].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 4")
    }

    if E201.to_bits() != (-rt[4]).bits {
        bad += 1
        io::println("MISMATCH neg 4")
    }

    if E202.to_bits() != (rt[4] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 4 0")
    }

    if E203.to_bits() != (rt[4] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 4 0")
    }

    if E204.to_bits() != (rt[4] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 4 0")
    }

    if E205.to_bits() != (rt[4] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 4 0")
    }

    if E206.to_bits() != (rt[4] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 4 1")
    }

    if E207.to_bits() != (rt[4] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 4 1")
    }

    if E208.to_bits() != (rt[4] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 4 1")
    }

    if E209.to_bits() != (rt[4] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 4 1")
    }

    if E210.to_bits() != (rt[4] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 4 2")
    }

    if E211.to_bits() != (rt[4] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 4 2")
    }

    if E212.to_bits() != (rt[4] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 4 2")
    }

    if E213.to_bits() != (rt[4] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 4 2")
    }

    if E214.to_bits() != (rt[4] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 4 3")
    }

    if E215.to_bits() != (rt[4] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 4 3")
    }

    if E216.to_bits() != (rt[4] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 4 3")
    }

    if E217.to_bits() != (rt[4] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 4 3")
    }

    if E218.to_bits() != (rt[4] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 4 4")
    }

    if E219.to_bits() != (rt[4] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 4 4")
    }

    if E220.to_bits() != (rt[4] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 4 4")
    }

    if E221.to_bits() != (rt[4] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 4 4")
    }

    if E222.to_bits() != (rt[4] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 4 5")
    }

    if E223.to_bits() != (rt[4] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 4 5")
    }

    if E224.to_bits() != (rt[4] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 4 5")
    }

    if E225.to_bits() != (rt[4] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 4 5")
    }

    if E226.to_bits() != (rt[4] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 4 6")
    }

    if E227.to_bits() != (rt[4] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 4 6")
    }

    if E228.to_bits() != (rt[4] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 4 6")
    }

    if E229.to_bits() != (rt[4] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 4 6")
    }

    if E230.to_bits() != (rt[4] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 4 7")
    }

    if E231.to_bits() != (rt[4] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 4 7")
    }

    if E232.to_bits() != (rt[4] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 4 7")
    }

    if E233.to_bits() != (rt[4] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 4 7")
    }

    if E234.to_bits() != (rt[4] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 4 8")
    }

    if E235.to_bits() != (rt[4] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 4 8")
    }

    if E236.to_bits() != (rt[4] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 4 8")
    }

    if E237.to_bits() != (rt[4] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 4 8")
    }

    if E238.to_bits() != (rt[4] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 4 9")
    }

    if E239.to_bits() != (rt[4] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 4 9")
    }

    if E240.to_bits() != (rt[4] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 4 9")
    }

    if E241.to_bits() != (rt[4] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 4 9")
    }

    if E242.to_bits() != (rt[4] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 4 10")
    }

    if E243.to_bits() != (rt[4] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 4 10")
    }

    if E244.to_bits() != (rt[4] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 4 10")
    }

    if E245.to_bits() != (rt[4] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 4 10")
    }

    if E246.to_bits() != (rt[4] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 4 11")
    }

    if E247.to_bits() != (rt[4] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 4 11")
    }

    if E248.to_bits() != (rt[4] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 4 11")
    }

    if E249.to_bits() != (rt[4] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 4 11")
    }

    if E250.to_bits() != (rt[5].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 5")
    }

    if E251.to_bits() != (-rt[5]).bits {
        bad += 1
        io::println("MISMATCH neg 5")
    }

    if E252.to_bits() != (rt[5] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 5 0")
    }

    if E253.to_bits() != (rt[5] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 5 0")
    }

    if E254.to_bits() != (rt[5] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 5 0")
    }

    if E255.to_bits() != (rt[5] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 5 0")
    }

    if E256.to_bits() != (rt[5] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 5 1")
    }

    if E257.to_bits() != (rt[5] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 5 1")
    }

    if E258.to_bits() != (rt[5] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 5 1")
    }

    if E259.to_bits() != (rt[5] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 5 1")
    }

    if E260.to_bits() != (rt[5] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 5 2")
    }

    if E261.to_bits() != (rt[5] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 5 2")
    }

    if E262.to_bits() != (rt[5] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 5 2")
    }

    if E263.to_bits() != (rt[5] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 5 2")
    }

    if E264.to_bits() != (rt[5] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 5 3")
    }

    if E265.to_bits() != (rt[5] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 5 3")
    }

    if E266.to_bits() != (rt[5] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 5 3")
    }

    if E267.to_bits() != (rt[5] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 5 3")
    }

    if E268.to_bits() != (rt[5] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 5 4")
    }

    if E269.to_bits() != (rt[5] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 5 4")
    }

    if E270.to_bits() != (rt[5] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 5 4")
    }

    if E271.to_bits() != (rt[5] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 5 4")
    }

    if E272.to_bits() != (rt[5] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 5 5")
    }

    if E273.to_bits() != (rt[5] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 5 5")
    }

    if E274.to_bits() != (rt[5] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 5 5")
    }

    if E275.to_bits() != (rt[5] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 5 5")
    }

    if E276.to_bits() != (rt[5] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 5 6")
    }

    if E277.to_bits() != (rt[5] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 5 6")
    }

    if E278.to_bits() != (rt[5] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 5 6")
    }

    if E279.to_bits() != (rt[5] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 5 6")
    }

    if E280.to_bits() != (rt[5] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 5 7")
    }

    if E281.to_bits() != (rt[5] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 5 7")
    }

    if E282.to_bits() != (rt[5] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 5 7")
    }

    if E283.to_bits() != (rt[5] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 5 7")
    }

    if E284.to_bits() != (rt[5] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 5 8")
    }

    if E285.to_bits() != (rt[5] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 5 8")
    }

    if E286.to_bits() != (rt[5] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 5 8")
    }

    if E287.to_bits() != (rt[5] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 5 8")
    }

    if E288.to_bits() != (rt[5] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 5 9")
    }

    if E289.to_bits() != (rt[5] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 5 9")
    }

    if E290.to_bits() != (rt[5] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 5 9")
    }

    if E291.to_bits() != (rt[5] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 5 9")
    }

    if E292.to_bits() != (rt[5] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 5 10")
    }

    if E293.to_bits() != (rt[5] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 5 10")
    }

    if E294.to_bits() != (rt[5] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 5 10")
    }

    if E295.to_bits() != (rt[5] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 5 10")
    }

    if E296.to_bits() != (rt[5] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 5 11")
    }

    if E297.to_bits() != (rt[5] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 5 11")
    }

    if E298.to_bits() != (rt[5] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 5 11")
    }

    if E299.to_bits() != (rt[5] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 5 11")
    }

    if E300.to_bits() != (rt[6].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 6")
    }

    if E301.to_bits() != (-rt[6]).bits {
        bad += 1
        io::println("MISMATCH neg 6")
    }

    if E302.to_bits() != (rt[6] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 6 0")
    }

    if E303.to_bits() != (rt[6] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 6 0")
    }

    if E304.to_bits() != (rt[6] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 6 0")
    }

    if E305.to_bits() != (rt[6] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 6 0")
    }

    if E306.to_bits() != (rt[6] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 6 1")
    }

    if E307.to_bits() != (rt[6] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 6 1")
    }

    if E308.to_bits() != (rt[6] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 6 1")
    }

    if E309.to_bits() != (rt[6] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 6 1")
    }

    if E310.to_bits() != (rt[6] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 6 2")
    }

    if E311.to_bits() != (rt[6] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 6 2")
    }

    if E312.to_bits() != (rt[6] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 6 2")
    }

    if E313.to_bits() != (rt[6] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 6 2")
    }

    if E314.to_bits() != (rt[6] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 6 3")
    }

    if E315.to_bits() != (rt[6] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 6 3")
    }

    if E316.to_bits() != (rt[6] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 6 3")
    }

    if E317.to_bits() != (rt[6] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 6 3")
    }

    if E318.to_bits() != (rt[6] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 6 4")
    }

    if E319.to_bits() != (rt[6] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 6 4")
    }

    if E320.to_bits() != (rt[6] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 6 4")
    }

    if E321.to_bits() != (rt[6] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 6 4")
    }

    if E322.to_bits() != (rt[6] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 6 5")
    }

    if E323.to_bits() != (rt[6] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 6 5")
    }

    if E324.to_bits() != (rt[6] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 6 5")
    }

    if E325.to_bits() != (rt[6] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 6 5")
    }

    if E326.to_bits() != (rt[6] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 6 6")
    }

    if E327.to_bits() != (rt[6] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 6 6")
    }

    if E328.to_bits() != (rt[6] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 6 6")
    }

    if E329.to_bits() != (rt[6] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 6 6")
    }

    if E330.to_bits() != (rt[6] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 6 7")
    }

    if E331.to_bits() != (rt[6] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 6 7")
    }

    if E332.to_bits() != (rt[6] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 6 7")
    }

    if E333.to_bits() != (rt[6] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 6 7")
    }

    if E334.to_bits() != (rt[6] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 6 8")
    }

    if E335.to_bits() != (rt[6] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 6 8")
    }

    if E336.to_bits() != (rt[6] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 6 8")
    }

    if E337.to_bits() != (rt[6] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 6 8")
    }

    if E338.to_bits() != (rt[6] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 6 9")
    }

    if E339.to_bits() != (rt[6] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 6 9")
    }

    if E340.to_bits() != (rt[6] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 6 9")
    }

    if E341.to_bits() != (rt[6] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 6 9")
    }

    if E342.to_bits() != (rt[6] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 6 10")
    }

    if E343.to_bits() != (rt[6] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 6 10")
    }

    if E344.to_bits() != (rt[6] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 6 10")
    }

    if E345.to_bits() != (rt[6] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 6 10")
    }

    if E346.to_bits() != (rt[6] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 6 11")
    }

    if E347.to_bits() != (rt[6] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 6 11")
    }

    if E348.to_bits() != (rt[6] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 6 11")
    }

    if E349.to_bits() != (rt[6] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 6 11")
    }

    if E350.to_bits() != (rt[7].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 7")
    }

    if E351.to_bits() != (-rt[7]).bits {
        bad += 1
        io::println("MISMATCH neg 7")
    }

    if E352.to_bits() != (rt[7] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 7 0")
    }

    if E353.to_bits() != (rt[7] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 7 0")
    }

    if E354.to_bits() != (rt[7] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 7 0")
    }

    if E355.to_bits() != (rt[7] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 7 0")
    }

    if E356.to_bits() != (rt[7] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 7 1")
    }

    if E357.to_bits() != (rt[7] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 7 1")
    }

    if E358.to_bits() != (rt[7] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 7 1")
    }

    if E359.to_bits() != (rt[7] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 7 1")
    }

    if E360.to_bits() != (rt[7] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 7 2")
    }

    if E361.to_bits() != (rt[7] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 7 2")
    }

    if E362.to_bits() != (rt[7] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 7 2")
    }

    if E363.to_bits() != (rt[7] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 7 2")
    }

    if E364.to_bits() != (rt[7] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 7 3")
    }

    if E365.to_bits() != (rt[7] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 7 3")
    }

    if E366.to_bits() != (rt[7] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 7 3")
    }

    if E367.to_bits() != (rt[7] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 7 3")
    }

    if E368.to_bits() != (rt[7] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 7 4")
    }

    if E369.to_bits() != (rt[7] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 7 4")
    }

    if E370.to_bits() != (rt[7] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 7 4")
    }

    if E371.to_bits() != (rt[7] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 7 4")
    }

    if E372.to_bits() != (rt[7] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 7 5")
    }

    if E373.to_bits() != (rt[7] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 7 5")
    }

    if E374.to_bits() != (rt[7] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 7 5")
    }

    if E375.to_bits() != (rt[7] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 7 5")
    }

    if E376.to_bits() != (rt[7] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 7 6")
    }

    if E377.to_bits() != (rt[7] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 7 6")
    }

    if E378.to_bits() != (rt[7] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 7 6")
    }

    if E379.to_bits() != (rt[7] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 7 6")
    }

    if E380.to_bits() != (rt[7] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 7 7")
    }

    if E381.to_bits() != (rt[7] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 7 7")
    }

    if E382.to_bits() != (rt[7] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 7 7")
    }

    if E383.to_bits() != (rt[7] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 7 7")
    }

    if E384.to_bits() != (rt[7] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 7 8")
    }

    if E385.to_bits() != (rt[7] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 7 8")
    }

    if E386.to_bits() != (rt[7] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 7 8")
    }

    if E387.to_bits() != (rt[7] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 7 8")
    }

    if E388.to_bits() != (rt[7] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 7 9")
    }

    if E389.to_bits() != (rt[7] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 7 9")
    }

    if E390.to_bits() != (rt[7] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 7 9")
    }

    if E391.to_bits() != (rt[7] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 7 9")
    }

    if E392.to_bits() != (rt[7] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 7 10")
    }

    if E393.to_bits() != (rt[7] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 7 10")
    }

    if E394.to_bits() != (rt[7] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 7 10")
    }

    if E395.to_bits() != (rt[7] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 7 10")
    }

    if E396.to_bits() != (rt[7] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 7 11")
    }

    if E397.to_bits() != (rt[7] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 7 11")
    }

    if E398.to_bits() != (rt[7] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 7 11")
    }

    if E399.to_bits() != (rt[7] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 7 11")
    }

    if E400.to_bits() != (rt[8].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 8")
    }

    if E401.to_bits() != (-rt[8]).bits {
        bad += 1
        io::println("MISMATCH neg 8")
    }

    if E402.to_bits() != (rt[8] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 8 0")
    }

    if E403.to_bits() != (rt[8] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 8 0")
    }

    if E404.to_bits() != (rt[8] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 8 0")
    }

    if E405.to_bits() != (rt[8] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 8 0")
    }

    if E406.to_bits() != (rt[8] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 8 1")
    }

    if E407.to_bits() != (rt[8] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 8 1")
    }

    if E408.to_bits() != (rt[8] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 8 1")
    }

    if E409.to_bits() != (rt[8] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 8 1")
    }

    if E410.to_bits() != (rt[8] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 8 2")
    }

    if E411.to_bits() != (rt[8] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 8 2")
    }

    if E412.to_bits() != (rt[8] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 8 2")
    }

    if E413.to_bits() != (rt[8] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 8 2")
    }

    if E414.to_bits() != (rt[8] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 8 3")
    }

    if E415.to_bits() != (rt[8] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 8 3")
    }

    if E416.to_bits() != (rt[8] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 8 3")
    }

    if E417.to_bits() != (rt[8] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 8 3")
    }

    if E418.to_bits() != (rt[8] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 8 4")
    }

    if E419.to_bits() != (rt[8] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 8 4")
    }

    if E420.to_bits() != (rt[8] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 8 4")
    }

    if E421.to_bits() != (rt[8] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 8 4")
    }

    if E422.to_bits() != (rt[8] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 8 5")
    }

    if E423.to_bits() != (rt[8] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 8 5")
    }

    if E424.to_bits() != (rt[8] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 8 5")
    }

    if E425.to_bits() != (rt[8] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 8 5")
    }

    if E426.to_bits() != (rt[8] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 8 6")
    }

    if E427.to_bits() != (rt[8] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 8 6")
    }

    if E428.to_bits() != (rt[8] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 8 6")
    }

    if E429.to_bits() != (rt[8] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 8 6")
    }

    if E430.to_bits() != (rt[8] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 8 7")
    }

    if E431.to_bits() != (rt[8] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 8 7")
    }

    if E432.to_bits() != (rt[8] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 8 7")
    }

    if E433.to_bits() != (rt[8] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 8 7")
    }

    if E434.to_bits() != (rt[8] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 8 8")
    }

    if E435.to_bits() != (rt[8] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 8 8")
    }

    if E436.to_bits() != (rt[8] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 8 8")
    }

    if E437.to_bits() != (rt[8] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 8 8")
    }

    if E438.to_bits() != (rt[8] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 8 9")
    }

    if E439.to_bits() != (rt[8] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 8 9")
    }

    if E440.to_bits() != (rt[8] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 8 9")
    }

    if E441.to_bits() != (rt[8] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 8 9")
    }

    if E442.to_bits() != (rt[8] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 8 10")
    }

    if E443.to_bits() != (rt[8] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 8 10")
    }

    if E444.to_bits() != (rt[8] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 8 10")
    }

    if E445.to_bits() != (rt[8] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 8 10")
    }

    if E446.to_bits() != (rt[8] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 8 11")
    }

    if E447.to_bits() != (rt[8] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 8 11")
    }

    if E448.to_bits() != (rt[8] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 8 11")
    }

    if E449.to_bits() != (rt[8] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 8 11")
    }

    if E450.to_bits() != (rt[9].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 9")
    }

    if E451.to_bits() != (-rt[9]).bits {
        bad += 1
        io::println("MISMATCH neg 9")
    }

    if E452.to_bits() != (rt[9] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 9 0")
    }

    if E453.to_bits() != (rt[9] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 9 0")
    }

    if E454.to_bits() != (rt[9] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 9 0")
    }

    if E455.to_bits() != (rt[9] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 9 0")
    }

    if E456.to_bits() != (rt[9] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 9 1")
    }

    if E457.to_bits() != (rt[9] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 9 1")
    }

    if E458.to_bits() != (rt[9] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 9 1")
    }

    if E459.to_bits() != (rt[9] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 9 1")
    }

    if E460.to_bits() != (rt[9] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 9 2")
    }

    if E461.to_bits() != (rt[9] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 9 2")
    }

    if E462.to_bits() != (rt[9] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 9 2")
    }

    if E463.to_bits() != (rt[9] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 9 2")
    }

    if E464.to_bits() != (rt[9] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 9 3")
    }

    if E465.to_bits() != (rt[9] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 9 3")
    }

    if E466.to_bits() != (rt[9] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 9 3")
    }

    if E467.to_bits() != (rt[9] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 9 3")
    }

    if E468.to_bits() != (rt[9] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 9 4")
    }

    if E469.to_bits() != (rt[9] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 9 4")
    }

    if E470.to_bits() != (rt[9] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 9 4")
    }

    if E471.to_bits() != (rt[9] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 9 4")
    }

    if E472.to_bits() != (rt[9] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 9 5")
    }

    if E473.to_bits() != (rt[9] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 9 5")
    }

    if E474.to_bits() != (rt[9] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 9 5")
    }

    if E475.to_bits() != (rt[9] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 9 5")
    }

    if E476.to_bits() != (rt[9] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 9 6")
    }

    if E477.to_bits() != (rt[9] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 9 6")
    }

    if E478.to_bits() != (rt[9] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 9 6")
    }

    if E479.to_bits() != (rt[9] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 9 6")
    }

    if E480.to_bits() != (rt[9] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 9 7")
    }

    if E481.to_bits() != (rt[9] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 9 7")
    }

    if E482.to_bits() != (rt[9] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 9 7")
    }

    if E483.to_bits() != (rt[9] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 9 7")
    }

    if E484.to_bits() != (rt[9] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 9 8")
    }

    if E485.to_bits() != (rt[9] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 9 8")
    }

    if E486.to_bits() != (rt[9] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 9 8")
    }

    if E487.to_bits() != (rt[9] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 9 8")
    }

    if E488.to_bits() != (rt[9] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 9 9")
    }

    if E489.to_bits() != (rt[9] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 9 9")
    }

    if E490.to_bits() != (rt[9] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 9 9")
    }

    if E491.to_bits() != (rt[9] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 9 9")
    }

    if E492.to_bits() != (rt[9] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 9 10")
    }

    if E493.to_bits() != (rt[9] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 9 10")
    }

    if E494.to_bits() != (rt[9] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 9 10")
    }

    if E495.to_bits() != (rt[9] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 9 10")
    }

    if E496.to_bits() != (rt[9] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 9 11")
    }

    if E497.to_bits() != (rt[9] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 9 11")
    }

    if E498.to_bits() != (rt[9] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 9 11")
    }

    if E499.to_bits() != (rt[9] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 9 11")
    }

    if E500.to_bits() != (rt[10].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 10")
    }

    if E501.to_bits() != (-rt[10]).bits {
        bad += 1
        io::println("MISMATCH neg 10")
    }

    if E502.to_bits() != (rt[10] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 10 0")
    }

    if E503.to_bits() != (rt[10] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 10 0")
    }

    if E504.to_bits() != (rt[10] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 10 0")
    }

    if E505.to_bits() != (rt[10] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 10 0")
    }

    if E506.to_bits() != (rt[10] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 10 1")
    }

    if E507.to_bits() != (rt[10] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 10 1")
    }

    if E508.to_bits() != (rt[10] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 10 1")
    }

    if E509.to_bits() != (rt[10] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 10 1")
    }

    if E510.to_bits() != (rt[10] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 10 2")
    }

    if E511.to_bits() != (rt[10] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 10 2")
    }

    if E512.to_bits() != (rt[10] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 10 2")
    }

    if E513.to_bits() != (rt[10] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 10 2")
    }

    if E514.to_bits() != (rt[10] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 10 3")
    }

    if E515.to_bits() != (rt[10] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 10 3")
    }

    if E516.to_bits() != (rt[10] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 10 3")
    }

    if E517.to_bits() != (rt[10] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 10 3")
    }

    if E518.to_bits() != (rt[10] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 10 4")
    }

    if E519.to_bits() != (rt[10] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 10 4")
    }

    if E520.to_bits() != (rt[10] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 10 4")
    }

    if E521.to_bits() != (rt[10] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 10 4")
    }

    if E522.to_bits() != (rt[10] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 10 5")
    }

    if E523.to_bits() != (rt[10] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 10 5")
    }

    if E524.to_bits() != (rt[10] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 10 5")
    }

    if E525.to_bits() != (rt[10] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 10 5")
    }

    if E526.to_bits() != (rt[10] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 10 6")
    }

    if E527.to_bits() != (rt[10] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 10 6")
    }

    if E528.to_bits() != (rt[10] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 10 6")
    }

    if E529.to_bits() != (rt[10] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 10 6")
    }

    if E530.to_bits() != (rt[10] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 10 7")
    }

    if E531.to_bits() != (rt[10] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 10 7")
    }

    if E532.to_bits() != (rt[10] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 10 7")
    }

    if E533.to_bits() != (rt[10] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 10 7")
    }

    if E534.to_bits() != (rt[10] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 10 8")
    }

    if E535.to_bits() != (rt[10] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 10 8")
    }

    if E536.to_bits() != (rt[10] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 10 8")
    }

    if E537.to_bits() != (rt[10] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 10 8")
    }

    if E538.to_bits() != (rt[10] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 10 9")
    }

    if E539.to_bits() != (rt[10] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 10 9")
    }

    if E540.to_bits() != (rt[10] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 10 9")
    }

    if E541.to_bits() != (rt[10] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 10 9")
    }

    if E542.to_bits() != (rt[10] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 10 10")
    }

    if E543.to_bits() != (rt[10] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 10 10")
    }

    if E544.to_bits() != (rt[10] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 10 10")
    }

    if E545.to_bits() != (rt[10] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 10 10")
    }

    if E546.to_bits() != (rt[10] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 10 11")
    }

    if E547.to_bits() != (rt[10] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 10 11")
    }

    if E548.to_bits() != (rt[10] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 10 11")
    }

    if E549.to_bits() != (rt[10] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 10 11")
    }

    if E550.to_bits() != (rt[11].sqrt()).bits {
        bad += 1
        io::println("MISMATCH sqrt 11")
    }

    if E551.to_bits() != (-rt[11]).bits {
        bad += 1
        io::println("MISMATCH neg 11")
    }

    if E552.to_bits() != (rt[11] + rt[0]).bits {
        bad += 1
        io::println("MISMATCH add 11 0")
    }

    if E553.to_bits() != (rt[11] - rt[0]).bits {
        bad += 1
        io::println("MISMATCH sub 11 0")
    }

    if E554.to_bits() != (rt[11] * rt[0]).bits {
        bad += 1
        io::println("MISMATCH mul 11 0")
    }

    if E555.to_bits() != (rt[11] / rt[0]).bits {
        bad += 1
        io::println("MISMATCH div 11 0")
    }

    if E556.to_bits() != (rt[11] + rt[1]).bits {
        bad += 1
        io::println("MISMATCH add 11 1")
    }

    if E557.to_bits() != (rt[11] - rt[1]).bits {
        bad += 1
        io::println("MISMATCH sub 11 1")
    }

    if E558.to_bits() != (rt[11] * rt[1]).bits {
        bad += 1
        io::println("MISMATCH mul 11 1")
    }

    if E559.to_bits() != (rt[11] / rt[1]).bits {
        bad += 1
        io::println("MISMATCH div 11 1")
    }

    if E560.to_bits() != (rt[11] + rt[2]).bits {
        bad += 1
        io::println("MISMATCH add 11 2")
    }

    if E561.to_bits() != (rt[11] - rt[2]).bits {
        bad += 1
        io::println("MISMATCH sub 11 2")
    }

    if E562.to_bits() != (rt[11] * rt[2]).bits {
        bad += 1
        io::println("MISMATCH mul 11 2")
    }

    if E563.to_bits() != (rt[11] / rt[2]).bits {
        bad += 1
        io::println("MISMATCH div 11 2")
    }

    if E564.to_bits() != (rt[11] + rt[3]).bits {
        bad += 1
        io::println("MISMATCH add 11 3")
    }

    if E565.to_bits() != (rt[11] - rt[3]).bits {
        bad += 1
        io::println("MISMATCH sub 11 3")
    }

    if E566.to_bits() != (rt[11] * rt[3]).bits {
        bad += 1
        io::println("MISMATCH mul 11 3")
    }

    if E567.to_bits() != (rt[11] / rt[3]).bits {
        bad += 1
        io::println("MISMATCH div 11 3")
    }

    if E568.to_bits() != (rt[11] + rt[4]).bits {
        bad += 1
        io::println("MISMATCH add 11 4")
    }

    if E569.to_bits() != (rt[11] - rt[4]).bits {
        bad += 1
        io::println("MISMATCH sub 11 4")
    }

    if E570.to_bits() != (rt[11] * rt[4]).bits {
        bad += 1
        io::println("MISMATCH mul 11 4")
    }

    if E571.to_bits() != (rt[11] / rt[4]).bits {
        bad += 1
        io::println("MISMATCH div 11 4")
    }

    if E572.to_bits() != (rt[11] + rt[5]).bits {
        bad += 1
        io::println("MISMATCH add 11 5")
    }

    if E573.to_bits() != (rt[11] - rt[5]).bits {
        bad += 1
        io::println("MISMATCH sub 11 5")
    }

    if E574.to_bits() != (rt[11] * rt[5]).bits {
        bad += 1
        io::println("MISMATCH mul 11 5")
    }

    if E575.to_bits() != (rt[11] / rt[5]).bits {
        bad += 1
        io::println("MISMATCH div 11 5")
    }

    if E576.to_bits() != (rt[11] + rt[6]).bits {
        bad += 1
        io::println("MISMATCH add 11 6")
    }

    if E577.to_bits() != (rt[11] - rt[6]).bits {
        bad += 1
        io::println("MISMATCH sub 11 6")
    }

    if E578.to_bits() != (rt[11] * rt[6]).bits {
        bad += 1
        io::println("MISMATCH mul 11 6")
    }

    if E579.to_bits() != (rt[11] / rt[6]).bits {
        bad += 1
        io::println("MISMATCH div 11 6")
    }

    if E580.to_bits() != (rt[11] + rt[7]).bits {
        bad += 1
        io::println("MISMATCH add 11 7")
    }

    if E581.to_bits() != (rt[11] - rt[7]).bits {
        bad += 1
        io::println("MISMATCH sub 11 7")
    }

    if E582.to_bits() != (rt[11] * rt[7]).bits {
        bad += 1
        io::println("MISMATCH mul 11 7")
    }

    if E583.to_bits() != (rt[11] / rt[7]).bits {
        bad += 1
        io::println("MISMATCH div 11 7")
    }

    if E584.to_bits() != (rt[11] + rt[8]).bits {
        bad += 1
        io::println("MISMATCH add 11 8")
    }

    if E585.to_bits() != (rt[11] - rt[8]).bits {
        bad += 1
        io::println("MISMATCH sub 11 8")
    }

    if E586.to_bits() != (rt[11] * rt[8]).bits {
        bad += 1
        io::println("MISMATCH mul 11 8")
    }

    if E587.to_bits() != (rt[11] / rt[8]).bits {
        bad += 1
        io::println("MISMATCH div 11 8")
    }

    if E588.to_bits() != (rt[11] + rt[9]).bits {
        bad += 1
        io::println("MISMATCH add 11 9")
    }

    if E589.to_bits() != (rt[11] - rt[9]).bits {
        bad += 1
        io::println("MISMATCH sub 11 9")
    }

    if E590.to_bits() != (rt[11] * rt[9]).bits {
        bad += 1
        io::println("MISMATCH mul 11 9")
    }

    if E591.to_bits() != (rt[11] / rt[9]).bits {
        bad += 1
        io::println("MISMATCH div 11 9")
    }

    if E592.to_bits() != (rt[11] + rt[10]).bits {
        bad += 1
        io::println("MISMATCH add 11 10")
    }

    if E593.to_bits() != (rt[11] - rt[10]).bits {
        bad += 1
        io::println("MISMATCH sub 11 10")
    }

    if E594.to_bits() != (rt[11] * rt[10]).bits {
        bad += 1
        io::println("MISMATCH mul 11 10")
    }

    if E595.to_bits() != (rt[11] / rt[10]).bits {
        bad += 1
        io::println("MISMATCH div 11 10")
    }

    if E596.to_bits() != (rt[11] + rt[11]).bits {
        bad += 1
        io::println("MISMATCH add 11 11")
    }

    if E597.to_bits() != (rt[11] - rt[11]).bits {
        bad += 1
        io::println("MISMATCH sub 11 11")
    }

    if E598.to_bits() != (rt[11] * rt[11]).bits {
        bad += 1
        io::println("MISMATCH mul 11 11")
    }

    if E599.to_bits() != (rt[11] / rt[11]).bits {
        bad += 1
        io::println("MISMATCH div 11 11")
    }

    if E600.to_bits() != (rt[0].fma(rt[1], rt[3])).bits {
        bad += 1
        io::println("MISMATCH fma 0 1 3")
    }

    if E601.to_bits() != (rt[1].fma(rt[6], rt[10])).bits {
        bad += 1
        io::println("MISMATCH fma 1 6 10")
    }

    if E602.to_bits() != (rt[2].fma(rt[11], rt[5])).bits {
        bad += 1
        io::println("MISMATCH fma 2 11 5")
    }

    if E603.to_bits() != (rt[3].fma(rt[4], rt[0])).bits {
        bad += 1
        io::println("MISMATCH fma 3 4 0")
    }

    if E604.to_bits() != (rt[4].fma(rt[9], rt[7])).bits {
        bad += 1
        io::println("MISMATCH fma 4 9 7")
    }

    if E605.to_bits() != (rt[5].fma(rt[2], rt[2])).bits {
        bad += 1
        io::println("MISMATCH fma 5 2 2")
    }

    if E606.to_bits() != (rt[6].fma(rt[7], rt[9])).bits {
        bad += 1
        io::println("MISMATCH fma 6 7 9")
    }

    if E607.to_bits() != (rt[7].fma(rt[0], rt[4])).bits {
        bad += 1
        io::println("MISMATCH fma 7 0 4")
    }

    if E608.to_bits() != (rt[8].fma(rt[5], rt[11])).bits {
        bad += 1
        io::println("MISMATCH fma 8 5 11")
    }

    if E609.to_bits() != (rt[9].fma(rt[10], rt[6])).bits {
        bad += 1
        io::println("MISMATCH fma 9 10 6")
    }

    if E610.to_bits() != (rt[10].fma(rt[3], rt[1])).bits {
        bad += 1
        io::println("MISMATCH fma 10 3 1")
    }

    if E611.to_bits() != (rt[11].fma(rt[8], rt[8])).bits {
        bad += 1
        io::println("MISMATCH fma 11 8 8")
    }

    io::println(f"mismatches {bad} of 612")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: long-tests
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --implicit-check-not=MISMATCH
// CHECK: mismatches 0 of 612
