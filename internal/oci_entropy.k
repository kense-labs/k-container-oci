namespace oci_entropy;
import std;
// RFC 8878. Offsets into a bitstream are counted from its least significant bit.
struct Cell { symbol: i64 = 0, width: i64 = 0, base: i64 = 0 }
struct Table { log: i64 = -1, cells: Cell[512] = [default<Cell>(); 512] }
struct Huff { log: i64 = 0, code: i64[2048] = [0; 2048] }
fn little(s: const u8[:], p: i64, n: i64) -> i64 {
    var v = 0; for i in n { v |= (s[p + i] as i64) << (8 * i); } return v;
}
fn high(v: i64) -> i64 { var x = v; var k = -1; while x > 0 { k += 1; x >>= 1; } return k; }
fn get(s: const u8[:], bit: i64, n: i64) -> i64 {
    if n == 0 { return 0; }
    return (little(s, bit / 8, (bit % 8 + n + 7) / 8) >> (bit % 8)) & ((1 << n) - 1);
}
fn reverse(s: const u8[:]) -> i64 { if s.len == 0 || s[s.len - 1] == 0 { return -1; } return (s.len - 1) * 8 + high(s[s.len - 1]); }
fn pull(s: const u8[:], pos: i64&, n: i64) -> i64 {
    if pos < n { pos = -1; return 0; } pos -= n; return get(s, pos, n);
}
fn build(norm: const i64[:], log: i64, t: Table&) -> bool {
    let size = 1 << log; var top = size - 1; var next: i64[256] = [0; 256]; var total = 0;
    for n, i in norm {
        if n < 0 { if top < 0 { return false; } t.cells[top].symbol = i; top -= 1; next[i] = 1; total += 1; }
        else { next[i] = n; total += n; }
    }
    if total != size { return false; }
    let step = (size >> 1) + (size >> 3) + 3; var pos = 0;
    for n, i in norm {
        if n <= 0 { continue; }
        for j in n { t.cells[pos].symbol = i; pos = (pos + step) & (size - 1); while pos > top { pos = (pos + step) & (size - 1); } }
    }
    if pos != 0 { return false; }
    for i in size {
        let sym = t.cells[i].symbol; let state = next[sym]; if state == 0 { return false; } next[sym] += 1;
        let width = log - high(state); t.cells[i].width = width; t.cells[i].base = (state << width) - size;
    }
    t.log = log; return true;
}
fn parse(s: const u8[:], p: i64&, max_sym: i64, max_log: i64, t: Table&) -> bool {
    if p >= s.len { return false; } let log = (s[p] & 15) as i64 + 5; if log > max_log { return false; }
    var bit = p * 8 + 4; var threshold = 1 << log; var remaining = threshold + 1; var bits = log + 1;
    var sym = 0; var skip = false; var norm: i64[256] = [0; 256];
    while remaining > 1 {
        if skip {
            loop { if bit + 2 > s.len * 8 { return false; } let z = get(s, bit, 2); bit += 2; sym += z; if sym > max_sym { return false; } if z != 3 { break; } }
        }
        if sym > max_sym || bit + bits - 1 > s.len * 8 { return false; }
        let cut = 2 * threshold - 1 - remaining; var count = get(s, bit, bits - 1); bit += bits - 1;
        if count >= cut { if bit >= s.len * 8 { return false; } if get(s, bit, 1) != 0 { count += threshold - cut; } bit += 1; }
        count -= 1; norm[sym] = count; sym += 1; skip = count == 0; remaining -= if count < 0 { 1 } else { count };
        if remaining < 1 { return false; } while remaining < threshold { threshold >>= 1; bits -= 1; }
    }
    p = (bit + 7) / 8; return build(norm[0..sym], log, t);
}
fn setup(s: const u8[:], p: i64&, mode: i64, kind: i64, t: Table&) -> bool {
    let max_sym = if kind == 0 { 35 } else if kind == 1 { 31 } else { 52 };
    if mode == 3 { return t.log >= 0; }
    if mode == 2 { return parse(s, p, max_sym, if kind == 1 { 8 } else { 9 }, t); }
    if mode == 1 { if p >= s.len || s[p] > max_sym { return false; } t.log = 0; t.cells[0] = Cell { symbol: s[p], .. }; p += 1; return true; }
    if kind == 0 { return build([4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1], 6, t); }
    if kind == 1 { return build([1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1], 5, t); }
    return build([1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1], 6, t);
}
fn weights(s: const u8[:], w: i64[:]) -> i64 {
    var t = Table { .. }; var p = 0; if !parse(s, p, 255, 6, t) { return -1; }
    let stream = s[p..]; var pos = reverse(stream); var a = pull(stream, pos, t.log); var b = pull(stream, pos, t.log); if pos < 0 { return -1; }
    var count = 0;
    while count < 254 {
        let cell = t.cells[a]; w[count] = cell.symbol; count += 1;
        if pos < cell.width { w[count] = t.cells[b].symbol; return count + 1; }
        a = b; b = cell.base + pull(stream, pos, cell.width);
    }
    return -1;
}
fn huffman(s: const u8[:], p: i64&, h: Huff&) -> bool {
    if p == s.len { return false; } let header = s[p] as i64; p += 1;
    var w: i64[256] = [0; 256]; var count = 0;
    if header < 128 {
        if header > s.len - p { return false; } count = weights(s[p..p + header], w[..]); if count <= 0 { return false; } p += header;
    } else {
        count = header - 127; if (count + 1) / 2 > s.len - p { return false; }
        for j in count { let v = s[p + j / 2] as i64; w[j] = if j % 2 == 0 { v >> 4 } else { v & 15 }; } p += (count + 1) / 2;
    }
    var used = 0; var marks: i64[13] = [0; 13];
    for i in count { let weight = w[i]; if weight > 12 { return false; } if weight > 0 { used += 1 << (weight - 1); marks[weight] += 1; } }
    let log = high(used) + 1; if log < 1 || log > 11 { return false; }
    let rem = (1 << log) - used; let missing = high(rem) + 1; if rem != (1 << (missing - 1)) { return false; }
    w[count] = missing; count += 1; marks[missing] += 1; if marks[1] < 2 || marks[1] % 2 != 0 { return false; }
    var cursor = 0; for i in 1..log + 1 { let size = marks[i] << (i - 1); marks[i] = cursor; cursor += size; }
    for i in count {
        let weight = w[i]; if weight == 0 { continue; } let size = 1 << (weight - 1); let first = marks[weight]; marks[weight] += size;
        for j in size { h.code[first + j] = (i << 4) | (log + 1 - weight); }
    }
    h.log = log; return true;
}
fn stream(s: const u8[:], size: i64, h: const Huff&, out: u8[>..]&) -> bool {
    var pos = reverse(s); if pos < 0 { return false; }
    for i in size {
        let width = min(pos, h.log); let idx = get(s, pos - width, width) << (h.log - width); let code = h.code[idx]; pos -= code & 15;
        if pos < 0 { return false; } out.push((code >> 4) as u8);
    }
    return pos == 0;
}
fn literals(s: const u8[:], p: i64&, h: Huff&, out: u8[>..]&) -> bool {
    if s.len == 0 { return false; } let kind = s[0] & 3; let fmt = (s[0] >> 2) & 3;
    if kind < 2 {
        p = if fmt == 1 { 2 } else if fmt == 3 { 3 } else { 1 }; if p > s.len { return false; }
        let n = little(s, 0, p) >> (if p == 1 { 3 } else { 4 }); if n > 131072 { return false; }
        if kind == 0 { if n > s.len - p { return false; } out.append(s[p..p + n]); p += n; }
        else { if p >= s.len { return false; } for i in n { out.push(s[p]); } p += 1; } return true;
    }
    p = if fmt < 2 { 3 } else if fmt == 2 { 4 } else { 5 }; if p > s.len { return false; }
    let header = little(s, 0, p) >> 4; let width = p * 4 - 2; let n = header & ((1 << width) - 1); let end = p + (header >> width);
    if n > 131072 || end > s.len { return false; }
    if kind == 2 && !huffman(s[0..end], p, h) { return false; } if h.log == 0 { return false; }
    if fmt == 0 { if !stream(s[p..end], n, h, out) { return false; } }
    else {
        if end - p < 6 { return false; } let jump = p; p += 6; let each = (n + 3) / 4; if 3 * each > n { return false; }
        for i in 3 { let len = little(s, jump + 2 * i, 2); if len > end - p || !stream(s[p..p + len], each, h, out) { return false; } p += len; }
        if !stream(s[p..end], n - 3 * each, h, out) { return false; }
    }
    p = end; return true;
}
