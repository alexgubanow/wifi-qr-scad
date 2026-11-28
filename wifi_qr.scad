// =====================================================================
//  Wi-Fi QR plate: two-colour print with a manual filament swap
//  Pure OpenSCAD (2021.01+), no libraries. Contains a full QR encoder
//  (byte mode, versions 1-10, ECC L/M/Q/H, Reed-Solomon, mask selection).
//
//  Colour 1 (light) = base plate up to Z = base_h
//  Colour 2 (dark)  = everything above (QR modules, text, frames)
//  -> In the slicer add a pause / filament change at the first layer
//     above base_h (the console echoes the exact Z).
// =====================================================================

/* [Networks] */
// One entry per band: [label, SSID, password, security, hidden]
//   security: "WPA" (WPA/WPA2/WPA3-transition), "SAE" (WPA3-only),
//             "WEP" or "nopass"
//   In OpenSCAD strings write a backslash as \\ and a double quote as \"
networks = [
    ["2.4 GHz", "MyNetwork",    "changeme-2g", "WPA", false],
    ["5 GHz",   "MyNetwork_5G", "changeme-5g", "WPA", false],
];

// Print the band label (first field, e.g. "2.4 GHz") above the QR
show_title = true;
// Print the password in clear text under the QR (for devices without a camera)
show_password = true;
// Print the SSID under the QR
show_ssid = true;

/* [QR code] */
// Error correction: "L" 7%, "M" 15%, "Q" 25%, "H" 30%
ecc = "M";
// Edge length of the QR code itself (without quiet zone), mm
qr_size = 44;
// Quiet zone in modules (spec says 4; kept free of any colour-2 features)
quiet = 4;
// Use the same (largest) QR version for all panels so the codes look alike
same_version = true;
// Force mask 0..7, or -1 = pick the best by the standard penalty rules
force_mask = -1;
// Force version 1..10, or 0 = smallest that fits
force_version = 0;

/* [Layout] */
// Overall plate width, mm. 0 = no target: the sizes below are millimetres as written.
// When set, every size in [QR code], [Layout] and [Text] becomes a proportion and the whole
// plate is scaled to this width (thicknesses, nozzle and text_grow stay in mm).
plate_width = 0;
// Overall plate height, mm (0 = no target). With both set, the plate fits inside both.
plate_height = 0;
// "row" = panels side by side, "column" = stacked
layout = "row";
// Horizontal space between the quiet zone and the panel frame, mm
side_pad = 2;
// Gap between panels, mm
panel_gap = 4;
// Plate border outside the panel frames, mm
plate_edge = 3;
// Corner radius of panel frames, mm
corner_r = 4;
// Width of the raised frame around each panel (0 = no frame), mm
frame_w = 1.2;

/* [Text] */
// One switch for all fonts (password always uses a monospace font). "Liberation" works on any PC.
// Only fonts whose thinnest glyph is at least ~0.11 x text size are offered (no Liberation,
// Segoe UI, Arial Black: their "_" is 0.05-0.09 x size and gets lost when sliced).
font_preset = "Consolas"; // ["Consolas", "Bahnschrift + Consolas", "Bahnschrift + Cascadia Mono", "Verdana + Consolas", "Tahoma + Cascadia Mono", "Cascadia Mono", "ROG titles + Consolas", "Custom"]
// Only used with font_preset = "Custom": one font for everything, e.g. "Tahoma:style=Bold"
custom_font = "Tahoma:style=Bold";
title_size = 7;
label_size = 2.8;
value_size = 4.5;
// Password: max characters per line before wrapping
pw_chars_per_line = 14;
// Password font size upper limit (shrinks to fit the line width)
pw_size = 5;
label_text_ssid = "NETWORK";
label_text_pw   = "PASSWORD";

/* [Print] */
// Nozzle you will print with, mm (for the text printability check in the console)
nozzle = 0.4;
// OrcaSlicer wall generator. Classic drops strokes narrower than ~2 line widths
wall_generator = "arachne"; // ["arachne", "classic"]
// Thicken all text strokes by this much per side, mm (0 = font as designed)
text_grow = 0;
layer_h = 0.2;
// Base (colour 1) thickness, mm. Keep it a multiple of layer_h
base_h = 2.0;
// Raised (colour 2) height, mm. Keep it a multiple of layer_h
top_h = 0.6;
// "all" = one body, "base" / "top" = single colour part for multi-material
part = "all";
// Echo the QR matrices to the console (for checking)
debug_echo = false;

// ---------------------------------------------------------------------
//  Small helpers
// ---------------------------------------------------------------------
function seq(n) = [for (i = 0; i < n; i = i + 1) i];
function sum(v) = len(v) == 0 ? 0 : v * [for (x = v) 1];
function bxor(a, b) = (a + b) % 2;
function bits_of(v, n) = [for (i = n - 1; i >= 0; i = i - 1) floor(v / pow(2, i)) % 2];
function bits_to_int(b) = sum([for (i = seq(len(b))) b[i] * pow(2, len(b) - 1 - i)]);
function xor8(a, b) = sum([for (i = seq(8))
    ((floor(a / pow(2, i)) + floor(b / pow(2, i))) % 2) * pow(2, i)]);
function join(l, i = 0) = i >= len(l) ? "" : str(l[i], join(l, i + 1));
function substr(s, a, b) = join([for (i = [a : 1 : min(b, len(s)) - 1]) s[i]]);
function cps(s) = [for (c = s) ord(c)];

// UTF-8 encode one code point
function utf8(c) =
    c < 128   ? [c] :
    c < 2048  ? [192 + floor(c / 64), 128 + c % 64] :
    c < 65536 ? [224 + floor(c / 4096), 128 + floor(c / 64) % 64, 128 + c % 64] :
                [240 + floor(c / 262144), 128 + floor(c / 4096) % 64,
                 128 + floor(c / 64) % 64, 128 + c % 64];
function utf8s(s) = [for (c = s) each utf8(ord(c))];

// Wi-Fi field escaping: \ ; , : " get a backslash
function wifi_esc(s) = [for (c = s) each
    (c == "\\" || c == ";" || c == "," || c == ":" || c == "\"")
        ? concat([92], utf8(ord(c))) : utf8(ord(c))];

function wifi_payload(net) =
    let(sec = net[3], hid = len(net) > 4 && net[4] == true)
    concat(utf8s("WIFI:T:"), utf8s(sec),
           utf8s(";S:"), wifi_esc(net[1]), [59],
           sec == "nopass" ? [] : concat(utf8s("P:"), wifi_esc(net[2]), [59]),
           hid ? utf8s("H:true;") : [],
           [59]);

// ---------------------------------------------------------------------
//  GF(256) and Reed-Solomon (poly 0x11D)
// ---------------------------------------------------------------------
function gf_dbl(v) = v * 2 >= 256 ? xor8(v * 2 - 256, 29) : v * 2;
GF_EXP = [for (i = 0, v = 1; i < 255; i = i + 1, v = gf_dbl(v)) v];
GF_LOG = [for (v = seq(256)) v == 0 ? 0 : search([v], GF_EXP)[0]];
function gf_mul(a, b) = (a == 0 || b == 0) ? 0 : GF_EXP[(GF_LOG[a] + GF_LOG[b]) % 255];

function rs_gen(deg) = rs_gen_step(deg, 0, concat([for (i = seq(deg - 1)) 0], [1]), 1);
function rs_gen_step(deg, i, r, root) = i == deg ? r :
    rs_gen_step(deg, i + 1,
        [for (j = seq(deg)) xor8(gf_mul(r[j], root), j + 1 < deg ? r[j + 1] : 0)],
        gf_mul(root, 2));

function rs_rem(data, gen) = rs_rem_step(data, gen, 0, [for (g = gen) 0]);
function rs_rem_step(data, gen, k, r) = k == len(data) ? r :
    let(f = xor8(data[k], r[0]),
        s = concat([for (i = [1 : 1 : len(r) - 1]) r[i]], [0]))
    rs_rem_step(data, gen, k + 1, [for (i = seq(len(r))) xor8(s[i], gf_mul(gen[i], f))]);

// ---------------------------------------------------------------------
//  QR tables (versions 1-10)
// ---------------------------------------------------------------------
// [ec codewords per block, blocks g1, data cw g1, blocks g2, data cw g2]
EC_TABLE = [
 // L                  M                  Q                  H
 [[ 7,1, 19,0, 0], [10,1,16,0, 0], [13,1,13,0, 0], [17,1, 9,0, 0]],  // 1
 [[10,1, 34,0, 0], [16,1,28,0, 0], [22,1,22,0, 0], [28,1,16,0, 0]],  // 2
 [[15,1, 55,0, 0], [26,1,44,0, 0], [18,2,17,0, 0], [22,2,13,0, 0]],  // 3
 [[20,1, 80,0, 0], [18,2,32,0, 0], [26,2,24,0, 0], [16,4, 9,0, 0]],  // 4
 [[26,1,108,0, 0], [24,2,43,0, 0], [18,2,15,2,16], [22,2,11,2,12]],  // 5
 [[18,2, 68,0, 0], [16,4,27,0, 0], [24,4,19,0, 0], [28,4,15,0, 0]],  // 6
 [[20,2, 78,0, 0], [18,4,31,0, 0], [18,2,14,4,15], [26,4,13,1,14]],  // 7
 [[24,2, 97,0, 0], [22,2,38,2,39], [22,4,18,2,19], [26,4,14,2,15]],  // 8
 [[30,2,116,0, 0], [22,3,36,2,37], [20,4,16,4,17], [24,4,12,4,13]],  // 9
 [[18,2, 68,2,69], [26,4,43,1,44], [24,6,19,2,20], [28,6,15,2,16]],  // 10
];
ALIGN = [[], [6,18], [6,22], [6,26], [6,30], [6,34],
         [6,22,38], [6,24,42], [6,26,46], [6,28,50]];

function ecc_idx(e) = e == "L" ? 0 : e == "M" ? 1 : e == "Q" ? 2 : 3;
function ecc_fmt(e) = e == "L" ? 1 : e == "M" ? 0 : e == "Q" ? 3 : 2;
function data_cw(v, e) = let(t = EC_TABLE[v - 1][ecc_idx(e)]) t[1] * t[2] + t[3] * t[4];
function cc_bits(v) = v < 10 ? 8 : 16;
function fits(v, e, nbytes) = 4 + cc_bits(v) + 8 * nbytes <= 8 * data_cw(v, e);
function min_version(e, nbytes) =
    let(ok = [for (v = [1 : 10]) if (fits(v, e, nbytes)) v])
    len(ok) == 0 ? -1 : ok[0];

// ---------------------------------------------------------------------
//  Codewords
// ---------------------------------------------------------------------
function codewords(bytes, v, e) =
    let(t   = EC_TABLE[v - 1][ecc_idx(e)],
        ec  = t[0], nb1 = t[1], d1 = t[2], nb2 = t[3],
        dcw = data_cw(v, e),
        head = concat([0, 1, 0, 0], bits_of(len(bytes), cc_bits(v)),
                      [for (b = bytes) each bits_of(b, 8)]),
        term = min(4, dcw * 8 - len(head)),
        b1   = concat(head, [for (i = seq(term)) 0]),
        b2   = concat(b1, [for (i = seq((8 - len(b1) % 8) % 8)) 0]),
        by   = [for (i = seq(len(b2) / 8)) bits_to_int([for (k = seq(8)) b2[i * 8 + k]])],
        data = concat(by, [for (i = seq(dcw - len(by))) i % 2 == 0 ? 236 : 17]),
        blocks = [for (b = seq(nb1 + nb2))
            let(start = b < nb1 ? b * d1 : nb1 * d1 + (b - nb1) * (d1 + 1),
                L = b < nb1 ? d1 : d1 + 1)
            [for (i = seq(L)) data[start + i]]],
        gen = rs_gen(ec),
        ecb = [for (blk = blocks) rs_rem(blk, gen)])
    concat([for (i = seq(d1 + 1)) for (blk = blocks) if (i < len(blk)) blk[i]],
           [for (i = seq(ec)) for (e2 = ecb) e2[i]]);

// ---------------------------------------------------------------------
//  Matrix
// ---------------------------------------------------------------------
function gf2_rem(b, g) = len(b) < len(g) ? b :
    gf2_rem([for (i = [1 : 1 : len(b) - 1])
                 (i < len(g) && b[0] == 1) ? bxor(b[i], g[i]) : b[i]], g);

// 15 format bits, MSB first
function fmt_bits(e, mask) =
    let(d = concat(bits_of(ecc_fmt(e), 2), bits_of(mask, 3)),
        r = gf2_rem(concat(d, [for (i = seq(10)) 0]), [1,0,1,0,0,1,1,0,1,1,1]),
        f = concat(d, r),
        x = [1,0,1,0,1,0,0,0,0,0,1,0,0,1,0])
    [for (i = seq(15)) bxor(f[i], x[i])];

// 18 version bits, MSB first
function ver_bits(v) =
    let(d = bits_of(v, 6),
        r = gf2_rem(concat(d, [for (i = seq(12)) 0]), [1,1,1,1,1,0,0,1,0,0,1,0,1]))
    concat(d, r);

// index (0..14) of the format bit at (x,y), -2 = always-dark module, -1 = none
function fmt_index(x, y, n) =
    (x == 8 && y <= 5)      ? y :
    (x == 8 && y == 7)      ? 6 :
    (x == 8 && y == 8)      ? 7 :
    (x == 7 && y == 8)      ? 8 :
    (y == 8 && x <= 5)      ? 14 - x :
    (y == 8 && x >= n - 8)  ? n - 1 - x :
    (x == 8 && y >= n - 7)  ? y - n + 15 :
    (x == 8 && y == n - 8)  ? -2 : -1;

function near(p, list) = let(h = [for (c = list) if (abs(p - c) <= 2) c]) len(h) ? h[0] : -1;

// Function-module value: 0/1, 2 = format placeholder, -1 = data area
function func_val(x, y, n, v, VB) =
    let(fi = fmt_index(x, y, n))
    (v >= 7 && x >= n - 11 && x <= n - 9 && y < 6) ? VB[17 - (y * 3 + x - (n - 11))] :
    (v >= 7 && y >= n - 11 && y <= n - 9 && x < 6) ? VB[17 - (x * 3 + y - (n - 11))] :
    fi == -2 ? 1 :
    fi >= 0  ? 2 :
    let(fc = (x < 8 && y < 8) ? [3, 3] : (x >= n - 8 && y < 8) ? [n - 4, 3]
           : (x < 8 && y >= n - 8) ? [3, n - 4] : undef)
    fc != undef ? (let(d = max(abs(x - fc[0]), abs(y - fc[1]))) (d <= 3 && d != 2) ? 1 : 0) :
    let(ap = ALIGN[v - 1], last = len(ap) ? ap[len(ap) - 1] : -1,
        cx = near(x, ap), cy = near(y, ap),
        isa = cx >= 0 && cy >= 0 && !((cx == 6 && cy == 6) || (cx == 6 && cy == last)
                                      || (cx == last && cy == 6)))
    isa ? (max(abs(x - cx), abs(y - cy)) == 1 ? 0 : 1) :
    x == 6 ? (y % 2 == 0 ? 1 : 0) :
    y == 6 ? (x % 2 == 0 ? 1 : 0) : -1;

function mask_bit(m, x, y) =
    m == 0 ? (x + y) % 2 == 0 :
    m == 1 ? y % 2 == 0 :
    m == 2 ? x % 3 == 0 :
    m == 3 ? (x + y) % 3 == 0 :
    m == 4 ? (floor(x / 3) + floor(y / 2)) % 2 == 0 :
    m == 5 ? (x * y) % 2 + (x * y) % 3 == 0 :
    m == 6 ? ((x * y) % 2 + (x * y) % 3) % 2 == 0 :
             ((x + y) % 2 + (x * y) % 3) % 2 == 0;

// Unmasked grid: 0/1 function, 2 format placeholder, 3/4 data bit 0/1
function base_grid(cw, v) =
    let(n = 17 + 4 * v, VB = v >= 7 ? ver_bits(v) : [],
        FG = [for (y = seq(n)) [for (x = seq(n)) func_val(x, y, n, v, VB)]],
        R  = concat([for (r = n - 1; r >= 8; r = r - 2) r], [5, 3, 1]),
        order = [for (p = seq(len(R))) for (vert = seq(n)) for (j = [0, 1])
                    [R[p] - j, p % 2 == 0 ? n - 1 - vert : vert]],
        nf  = [for (c = order) FG[c[1]][c[0]] < 0 ? 1 : 0],
        cum = [for (i = 0, s = 0; i < len(nf); s = s + nf[i], i = i + 1) s],
        bits = [for (c = cw) each bits_of(c, 8)],
        hi = (n - 7) / 2)
    [for (y = seq(n)) [for (x = seq(n))
        FG[y][x] >= 0 ? FG[y][x] :
        let(r = x > 6 ? (x % 2 == 0 ? x : x + 1) : (x % 2 == 1 ? x : x + 1),
            p = x > 6 ? (n - 1 - r) / 2 : hi + (5 - r) / 2,
            vert = p % 2 == 0 ? n - 1 - y : y,
            k = cum[p * 2 * n + vert * 2 + (r - x)])
        3 + (k < len(bits) ? bits[k] : 0)]];

function apply_mask(G, e, m) =
    let(n = len(G), F = fmt_bits(e, m))
    [for (y = seq(n)) [for (x = seq(n)) let(c = G[y][x])
        c < 2 ? c :
        c == 2 ? F[14 - fmt_index(x, y, n)] :
        bxor(c - 3, mask_bit(m, x, y) ? 1 : 0)]];

// --- penalty (ISO 18004 rules) ---
FP_A = [1,0,1,1,1,0,1,0,0,0,0];
FP_B = [0,0,0,0,1,0,1,1,1,0,1];
function win_eq(r, i, p) = len([for (k = seq(11)) if (r[i + k] != p[k]) 1]) == 0;
function pen_row(r) = let(n = len(r))
    sum([for (i = seq(n - 4))
        (r[i] == r[i+1] && r[i] == r[i+2] && r[i] == r[i+3] && r[i] == r[i+4])
            ? 1 + ((i == 0 || r[i-1] != r[i]) ? 2 : 0) : 0])
  + 40 * sum([for (i = seq(n - 10)) (win_eq(r, i, FP_A) ? 1 : 0) + (win_eq(r, i, FP_B) ? 1 : 0)]);
function penalty(g) = let(n = len(g),
        cols = [for (x = seq(n)) [for (y = seq(n)) g[y][x]]],
        p1 = sum([for (r = g) pen_row(r)]) + sum([for (c = cols) pen_row(c)]),
        p2 = 3 * sum([for (y = seq(n - 1)) for (x = seq(n - 1))
                let(c = g[y][x]) (c == g[y][x+1] && c == g[y+1][x] && c == g[y+1][x+1]) ? 1 : 0]),
        dark = sum([for (r = g) sum(r)]),
        p4 = 10 * floor(abs(dark * 100 / (n * n) - 50) / 5))
    p1 + p2 + p4;

function best_mask(G, e) =
    let(p = [for (m = seq(8)) penalty(apply_mask(G, e, m))], lo = min(p))
    search([lo], p)[0];

// Full encode: returns [matrix, version, mask]
function qr_encode(bytes, e, v) =
    let(cw = codewords(bytes, v, e), G = base_grid(cw, v),
        m = force_mask >= 0 ? force_mask : best_mask(G, e))
    [apply_mask(G, e, m), v, m];

// ---------------------------------------------------------------------
//  Geometry
// ---------------------------------------------------------------------
function run_len(r, x) = (x < len(r) && r[x] == 1) ? 1 + run_len(r, x + 1) : 0;

// Each run of dark modules in a row is one rectangle, grown by e on all sides
// so that modules touching only at a corner overlap (keeps the mesh manifold).
module qr_2d(g, size, e = 0.02) {
    n = len(g);
    m = size / n;
    for (y = seq(n)) for (x = seq(n))
        if (g[y][x] == 1 && (x == 0 || g[y][x - 1] == 0))
            translate([x * m - e, (n - 1 - y) * m - e])
                square([run_len(g[y], x) * m + 2 * e, m + 2 * e]);
}

module rrect(w, h, r) {
    r2 = min(r, w / 2 - 0.01, h / 2 - 0.01);
    translate([r2, r2]) offset(r = r2, $fn = 48) square([w - 2 * r2, h - 2 * r2]);
}

// ---------------------------------------------------------------------
//  Fonts. Only fonts installed for all users (C:\Windows\Fonts) or bundled
//  with OpenSCAD are visible to it; anything else silently falls back.
//  Width metric: ["p", k] = proportional, k x Liberation Sans Bold width
//                ["m", a] = monospace, advance a x size per character
//  Stroke: [letters/digits, any printable ASCII] = thinnest stroke / size,
//          measured by rendering every glyph (largest pen that still traces it)
// ---------------------------------------------------------------------
F_CONSOLAS = ["Consolas:style=Bold",      ["m", 0.76], [0.150, 0.115]];
F_CASCADIA = ["Cascadia Mono:style=Bold", ["m", 0.82], [0.170, 0.135]];
F_BAHN     = ["Bahnschrift:style=Bold",   ["p", 0.95], [0.175, 0.150]];
F_VERDANA  = ["Verdana:style=Bold",       ["p", 1.20], [0.190, 0.145]];
F_TAHOMA   = ["Tahoma:style=Bold",        ["p", 1.08], [0.190, 0.135]];
F_ROG      = ["ROG Fonts",                ["p", 1.36], [0.245, 0.070]];

// [title, label, value (SSID), password]
FONT_SETS = [
    ["Consolas",                    [F_CONSOLAS, F_CONSOLAS, F_CONSOLAS, F_CONSOLAS]],
    ["Bahnschrift + Consolas",      [F_BAHN,     F_BAHN,     F_BAHN,     F_CONSOLAS]],
    ["Bahnschrift + Cascadia Mono", [F_BAHN,     F_BAHN,     F_BAHN,     F_CASCADIA]],
    ["Verdana + Consolas",          [F_VERDANA,  F_VERDANA,  F_VERDANA,  F_CONSOLAS]],
    ["Tahoma + Cascadia Mono",      [F_TAHOMA,   F_TAHOMA,   F_TAHOMA,   F_CASCADIA]],
    ["Cascadia Mono",               [F_CASCADIA, F_CASCADIA, F_CASCADIA, F_CASCADIA]],
    ["ROG titles + Consolas",       [F_ROG,      F_CONSOLAS, F_CONSOLAS, F_CONSOLAS]],
    // unknown font: wide width estimate, and assume it may be thin
    ["Custom",                      let(c = [custom_font, ["p", 1.25], [0.06, 0.05]]) [c, c, c, c]],
];
FONTS = let(h = [for (s = FONT_SETS) if (s[0] == font_preset) s[1]])
        len(h) ? h[0] : FONT_SETS[0][1];
if (len([for (s = FONT_SETS) if (s[0] == font_preset) 1]) == 0)
    echo(str("WARNING: unknown font_preset \"", font_preset, "\", using ", FONT_SETS[0][0]));
FONT_TITLE = FONTS[0];
FONT_LABEL = FONTS[1];
FONT_VALUE = FONTS[2];
FONT_PW    = FONTS[3];

// Approx. advance / size for Liberation Sans Bold (Arial metrics), slightly generous
function char_w(c) =
    let(o = ord(c))
    (c == "m" || c == "M" || c == "W") ? 1.2 :
    (c == "w") ? 1.05 :
    (c == "i" || c == "l" || c == "j" || c == "I" || c == "." || c == "," || c == ":"
     || c == ";" || c == "'" || c == "!" || c == "|") ? 0.42 :
    (c == "f" || c == "t" || c == "r" || c == " " || c == "-" || c == "(" || c == ")") ? 0.55 :
    (o >= 65 && o <= 90) ? 1.0 :
    0.82;
function text_w_est(s, size, metric) =
    metric[0] == "m" ? size * metric[1] * len(s)
                     : size * metric[1] * sum([for (c = s) char_w(c)]);

// Size after shrinking s to fit width w. f = [font name, width metric, stroke]
function fit_size(s, size, w, f) =
    let(est = text_w_est(s, size, f[1])) est > w ? size * w / est : size;

module grow() {
    // applied before the plate is scaled by S, so divide to keep text_grow in real mm
    if (text_grow > 0) offset(delta = text_grow / S) children(); else children();
}

// Text centred on x, shrunk to fit width w
module fit_text(s, size, w, f) {
    grow() text(s, size = fit_size(s, size, w, f), font = f[0],
                halign = "center", valign = "baseline", $fn = 32);
}

// Thinnest printed stroke of string s at a given layout size, real mm (after scaling by S)
function is_plain(s) = len([for (c = s) let(o = ord(c))
    if (!(o == 32 || (o >= 48 && o <= 57) || (o >= 65 && o <= 90) || (o >= 97 && o <= 122))) 1]) == 0;
function stroke_mm(s, size, f) = S * size * (is_plain(s) ? f[2][0] : f[2][1]) + 2 * text_grow;
function r2(x) = round(x * 100) / 100;

function pw_lines(pw) = let(n = max(1, ceil(len(pw) / pw_chars_per_line)))
    [for (i = seq(n)) substr(pw, i * pw_chars_per_line, (i + 1) * pw_chars_per_line)];

// ---------------------------------------------------------------------
//  Encode all networks
// ---------------------------------------------------------------------
payloads = [for (net = networks) wifi_payload(net)];
vmins    = [for (p = payloads) min_version(ecc, len(p))];
for (i = seq(len(vmins))) assert(vmins[i] > 0,
    str("Network ", i, ": payload of ", len(payloads[i]),
        " bytes is too long for version 10 / ECC ", ecc));
vmax     = max(vmins);
versions = [for (i = seq(len(networks)))
    force_version > 0 ? max(force_version, vmins[i]) : (same_version ? vmax : vmins[i])];
codes    = [for (i = seq(len(networks))) qr_encode(payloads[i], ecc, versions[i])];

// ---------------------------------------------------------------------
//  Panel layout (all values in mm, y measured down from the panel top)
// ---------------------------------------------------------------------
n_max    = max([for (c = codes) len(c[0])]);
qz       = quiet * qr_size / min([for (c = codes) len(c[0])]);  // widest quiet zone
panel_w  = qr_size + 2 * qz + 2 * side_pad + 2 * frame_w;
text_w   = panel_w - 2 * frame_w - 2 * side_pad;
pw_n_max = show_password ? max([for (net = networks)
                net[3] == "nopass" ? 0 : len(pw_lines(net[2]))]) : 0;
// widest password line at size 1, using the selected password font's metric
pw_w1    = max(concat([0.001], [for (net = networks) if (net[3] != "nopass")
               for (l = pw_lines(net[2])) text_w_est(l, 1, FONT_PW[1])]));
pw_sz    = min(pw_size, text_w / pw_w1);

top_pad   = frame_w + 2.5;
y_title   = top_pad + title_size;                    // baseline
// QR top edge. Without a title the gap above the quiet zone matches the sides (side_pad)
y_qr      = show_title ? y_title + 1.5 + qz : frame_w + side_pad + qz;
y_after   = y_qr + qr_size + qz;                     // bottom of quiet zone
y_ssid_l  = y_after + label_size;
y_ssid_v  = y_ssid_l + 1.6 + value_size;
y_ssid_end = show_ssid ? y_ssid_v + 0.3 * value_size + 3.5 : y_after;
y_pw_l    = y_ssid_end + label_size;
y_pw_v0   = y_pw_l + 1.6 + pw_sz;
pw_pitch  = pw_sz * 1.45;
y_pw_end  = pw_n_max > 0 ? y_pw_v0 + (pw_n_max - 1) * pw_pitch + 0.3 * pw_sz + 2.5
                         : y_ssid_end;
panel_h   = y_pw_end + frame_w + 1;

count   = len(networks);
plate_w = layout == "row"
    ? count * panel_w + (count - 1) * panel_gap + 2 * plate_edge
    : panel_w + 2 * plate_edge;
plate_h = layout == "row"
    ? panel_h + 2 * plate_edge
    : count * panel_h + (count - 1) * panel_gap + 2 * plate_edge;

// Scale from layout units to mm. Every layout size is linear in the inputs, so scaling the
// finished 2D layout is the same as scaling every size parameter by S.
assert(plate_width >= 0 && plate_height >= 0, "plate_width / plate_height must be >= 0");
S = let(sw = plate_width  > 0 ? plate_width  / plate_w : 1e9,
        sh = plate_height > 0 ? plate_height / plate_h : 1e9)
    min(sw, sh) < 1e9 ? min(sw, sh) : 1;
plate_w_mm = plate_w * S;
plate_h_mm = plate_h * S;

function panel_origin(i) = layout == "row"
    ? [plate_edge + i * (panel_w + panel_gap), plate_edge]
    : [plate_edge, plate_edge + (count - 1 - i) * (panel_h + panel_gap)];

// Everything raised in colour 2, as one 2D shape
module panel_top_2d(i) {
    net = networks[i];
    cx  = panel_w / 2;
    T   = function(yd) panel_h - yd;   // convert "down from top" to y

    // frame
    if (frame_w > 0) difference() {
        rrect(panel_w, panel_h, corner_r);
        translate([frame_w, frame_w])
            rrect(panel_w - 2 * frame_w, panel_h - 2 * frame_w, corner_r - frame_w);
    }
    // title (band)
    if (show_title)
        translate([cx, T(y_title)]) fit_text(net[0], title_size, text_w, FONT_TITLE);
    // QR
    translate([(panel_w - qr_size) / 2, T(y_qr) - qr_size]) qr_2d(codes[i][0], qr_size);
    // SSID
    if (show_ssid) {
        translate([cx, T(y_ssid_l)]) fit_text(label_text_ssid, label_size, text_w, FONT_LABEL);
        translate([cx, T(y_ssid_v)]) fit_text(net[1], value_size, text_w, FONT_VALUE);
    }
    // Password
    if (show_password && net[3] != "nopass") {
        translate([cx, T(y_pw_l)]) fit_text(label_text_pw, label_size, text_w, FONT_LABEL);
        lines = pw_lines(net[2]);
        for (k = seq(len(lines)))
            translate([cx, T(y_pw_v0 + k * pw_pitch)]) grow()
                text(lines[k], size = pw_sz, font = FONT_PW[0],
                     halign = "center", valign = "baseline", $fn = 32);
    }
}

module top_2d() {
    scale([S, S]) for (i = seq(count)) translate(panel_origin(i)) panel_top_2d(i);
}

module base_3d() {
    color("white") linear_extrude(base_h) scale([S, S])
        rrect(plate_w, plate_h, corner_r + plate_edge);
}

module top_3d() {
    color("black") translate([0, 0, base_h]) linear_extrude(top_h) top_2d();
}

// ---------------------------------------------------------------------
//  Text printability: thinnest stroke of every text element vs the nozzle
// ---------------------------------------------------------------------
// [description, thinnest stroke mm]  (passwords are not echoed)
text_items = [for (i = seq(count)) let(net = networks[i]) each concat(
    show_title ? [[str("title '", net[0], "' (", FONT_TITLE[0], ")"),
      stroke_mm(net[0], fit_size(net[0], title_size, text_w, FONT_TITLE), FONT_TITLE)]] : [],
    (show_ssid && i == 0) ? [
      [str("label '", label_text_ssid, "' (", FONT_LABEL[0], ")"),
       stroke_mm(label_text_ssid, fit_size(label_text_ssid, label_size, text_w, FONT_LABEL), FONT_LABEL)]] : [],
    show_ssid ? [
      [str("network name, ", net[0], " (", FONT_VALUE[0], ")"),
       stroke_mm(net[1], fit_size(net[1], value_size, text_w, FONT_VALUE), FONT_VALUE)]] : [],
    (show_password && i == 0) ? [
      [str("label '", label_text_pw, "' (", FONT_LABEL[0], ")"),
       stroke_mm(label_text_pw, fit_size(label_text_pw, label_size, text_w, FONT_LABEL), FONT_LABEL)]] : [],
    (show_password && net[3] != "nopass") ? [
      [str("password, ", net[0], " (", FONT_PW[0], ")"), stroke_mm(net[2], pw_sz, FONT_PW)]] : [])];
strokes    = [for (t = text_items) t[1]];
min_stroke = len(strokes) ? min(strokes) : 99;   // 99 = no text
thinnest   = len(strokes) ? text_items[search([min_stroke], strokes)[0]] : ["", 99];
classic    = wall_generator == "classic";
// Arachne prints features >= 25% nozzle, widened to >= 85% nozzle: crisp when stroke >= nozzle,
// readable but bold/blurry down to ~half the nozzle. Classic needs room for a wall loop.
need_crisp = classic ? 2.1 * nozzle : nozzle;
need_min   = classic ? 2.1 * nozzle : 0.5 * nozzle;
NOZZLES    = [0.8, 0.6, 0.5, 0.4, 0.3, 0.25, 0.2, 0.15];
best_nozzle = let(ok = [for (n = NOZZLES) if ((classic ? 2.1 * n : n) <= min_stroke) n])
              len(ok) ? ok[0] : 0.1;
grow_needed = r2(max(0, (need_crisp - min_stroke) / 2 + 0.01));

module text_report() {
    if (len(text_items) == 0) echo("TEXT CHECK: no text on the plate");
    else text_report_body();
}

module text_report_body() {
    echo(str("TEXT CHECK (", nozzle, " mm nozzle, ", wall_generator, " walls): thinnest stroke ",
             r2(min_stroke), " mm in ", thinnest[0]));
    if (font_preset == "Custom")
        echo("  Custom font: stroke widths unknown, assumed thin. Check the slicer preview.");
    if (min_stroke >= need_crisp) {
        echo(str("  OK: all text strokes are >= ", r2(need_crisp), " mm"));
    } else {
        for (t = text_items) if (t[1] < need_crisp)
            echo(str("  ", t[1] < need_min ? "TOO THIN  " : "thin      ", r2(t[1]), " mm  ", t[0]));
        if (classic)
            echo(str("WARNING: Classic walls drop strokes under ~", r2(need_crisp),
                     " mm. In OrcaSlicer set Wall generator = Arachne (or enable Detect thin walls)."));
        else if (min_stroke >= need_min)
            echo(str("NOTE: strokes under ", nozzle, " mm print widened (bold, a bit blurry). Crisp: nozzle <= ",
                     best_nozzle, " mm, or text_grow = ", grow_needed, ", or a bolder preset / bigger text."));
        else
            echo(str("WARNING: some text will be lost or unreadable with a ", nozzle,
                     " mm nozzle. Use a ", best_nozzle, " mm nozzle, or text_grow = ", grow_needed,
                     ", or a bolder preset / bigger text."));
    }
}

// ---------------------------------------------------------------------
//  Output
// ---------------------------------------------------------------------
text_report();
for (i = seq(count)) {
    echo(str("QR ", i, " '", networks[i][0], "': ", len(payloads[i]), " bytes, version ",
             codes[i][1], " (", len(codes[i][0]), "x", len(codes[i][0]), "), ECC ", ecc,
             ", mask ", codes[i][2], ", module ", r2(S * qr_size / len(codes[i][0])), " mm"));
    if (debug_echo) for (row = codes[i][0]) echo(join([for (b = row) b == 1 ? "#" : "."]));
}
echo(str("Fonts (", font_preset, "): title ", FONT_TITLE[0], ", labels ", FONT_LABEL[0],
         ", SSID ", FONT_VALUE[0], ", password ", FONT_PW[0]));
echo(str("Plate ", r2(plate_w_mm), " x ", r2(plate_h_mm), " x ", base_h + top_h, " mm",
         S == 1 ? "" : str(" (layout x", r2(S), ": QR ", r2(S * qr_size), " mm, frame ",
                           r2(S * frame_w), " mm, gap ", r2(S * panel_gap), " mm)")));
if (frame_w > 0 && S * frame_w < nozzle)
    echo(str("WARNING: frame is ", r2(S * frame_w), " mm wide, under the ", nozzle,
             " mm nozzle. Raise frame_w (it is a proportion when plate_width/height is set)."));
if (S * qr_size / n_max < 0.8)
    echo(str("WARNING: QR modules are only ", r2(S * qr_size / n_max),
             " mm. Phones may struggle; make the plate bigger or lower ecc."));
echo(str("FILAMENT CHANGE: pause before the layer printing Z ", base_h, " -> ",
         base_h + layer_h, " (layer #", round(base_h / layer_h) + 1,
         " at ", layer_h, " mm layers)"));
if (S * pw_sz < 3) echo(str("WARNING: password text only ", r2(S * pw_sz),
                        " mm high - lower pw_chars_per_line, or enlarge qr_size / plate_width"));

if (part == "base") base_3d();
else if (part == "top") top_3d();
else if (part == "top2d") top_2d();     // flat outline of colour 2 (SVG/DXF export)
else { base_3d(); top_3d(); }
