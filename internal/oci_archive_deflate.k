namespace oci_archive_deflate;
import std;
struct Bits { pos: i64 = 0, error: bool = false, }
struct Tree { counts: i64[16] = [0; 16], items: i64[288] = [0; 288], depth: i64 = 0, }
fn deflate_diagnostic(rc: i64) -> const u8[:] {
    let errors = ["ok", "invalid stream", "output limit", "trailing data", "invalid window"];
    if rc < 0 || rc >= errors.len { return "unknown"; } return errors[rc];
}
fn bits(s: const u8[:], r: Bits&, n: i64) -> i64 {
    if n < 0 || n > 16 || r.pos + n > s.len * 8 { r.error = true; return 0; }
    var result: i64 = 0;
    for j in n { let c: i64 = s[r.pos / 8]; result |= ((c >> (r.pos % 8)) & 1) << j; r.pos += 1; }
    return result;
}
fn tree(lengths: const i64[:], strict: bool, t: Tree&) -> bool {
    if lengths.len > 288 { return false; }
    var x = Tree { .. };
    for v in lengths { if v < 0 || v > 15 { return false; } if v > 0 { x.counts[v] += 1; x.depth = max(x.depth, v); } }
    var room = 1; var cumulative = 0; var cursor: i64[16] = [0; 16];
    for j in x.depth {
        room = 2 * room - x.counts[j + 1]; if room < 0 { return false; }
        cursor[j + 1] = cumulative; cumulative += x.counts[j + 1];
    }
    if room != 0 && (strict || x.depth > 1) { return false; }
    for v, i in lengths { if v != 0 { x.items[cursor[v]] = i; cursor[v] += 1; } }
    t = x; return true;
}
fn decode(s: const u8[:], r: Bits&, t: const Tree&) -> i64 {
    var residual = 0; var base = 0;
    for j in t.depth {
        residual = residual * 2 + bits(s, r, 1); if r.error { return -1; }
        let count = t.counts[j + 1]; if residual < count { return t.items[base + residual]; }
        residual -= count; base += count;
    }
    return -1;
}
fn tables(s: const u8[:], r: Bits&, kind: i64, l: Tree&, d: Tree&) -> bool {
    var widths: i64[320] = [0; 320];
    if kind == 1 {
        for i in 288 { widths[i] = if i < 144 { 8 } else { if i < 256 { 9 } else { if i < 280 { 7 } else { 8 } } }; }
        for i in 32 { widths[288 + i] = 5; }
        return tree(widths[0..288], true, l) && tree(widths[288..], true, d);
    }
    let nl = 257 + bits(s, r, 5); let nd = 1 + bits(s, r, 5); let nc = 4 + bits(s, r, 4);
    if r.error || nl > 286 || nd > 30 { return false; }
    let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
    var codes: i64[19] = [0; 19]; for i in nc { codes[order[i]] = bits(s, r, 3); }
    var t = Tree { .. }; if r.error || !tree(codes[..], true, t) { return false; }
    var i = 0;
    while i < nl + nd {
        let c = decode(s, r, t); if c < 0 { return false; }
        var value = 0; var run = 1;
        if c < 16 { value = c; }
        else if c == 16 { if i == 0 { return false; } value = widths[i - 1]; run = 3 + bits(s, r, 2); }
        else if c == 17 { run = 3 + bits(s, r, 3); }
        else { run = 11 + bits(s, r, 7); }
        if r.error || i + run > nl + nd { return false; }
        for j in run { widths[i + j] = value; } i += run;
    }
    return widths[256] != 0 && tree(widths[0..nl], false, l) && tree(widths[nl..nl + nd], false, d);
}
fn expand(s: const u8[:], r: Bits&, kind: i64, window: i64, limit: i64, b: u8[>..]&) -> i64 {
    if kind == 3 { return 1; }
    if kind == 0 {
        r.pos = (r.pos + 7) / 8 * 8;
        let n = bits(s, r, 16); let check = bits(s, r, 16);
        if r.error || n + check != 65535 || r.pos / 8 + n > s.len { return 1; }
        if n > limit - b.len { return 2; } b.append(s[r.pos / 8..r.pos / 8 + n]); r.pos += 8 * n; return 0;
    }
    var l = Tree { .. }; var d = Tree { .. }; if !tables(s, r, kind, l, d) { return 1; }
    let lengths = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
    loop {
        let sym = decode(s, r, l); if sym < 0 || sym > 285 { return 1; } if sym == 256 { return 0; }
        if sym < 256 { if b.len >= limit { return 2; } b.push(sym as u8); continue; }
        let ix = sym - 257; let extra = if ix == 28 { 0 } else { max(0, ix / 4 - 1) };
        let len = lengths[ix] + bits(s, r, extra);
        let ds = decode(s, r, d); if ds < 0 || ds > 29 { return 1; }
        var distance = ds + 1;
        if ds >= 4 { let shift = ds / 2 - 1; distance = 1 + ((2 + ds % 2) << shift) + bits(s, r, shift); }
        if r.error || distance > b.len || distance > window { return 1; }
        if len > limit - b.len { return 2; }
        for j in len { let byte = b[b.len - distance]; b.push(byte); }
    }
}
