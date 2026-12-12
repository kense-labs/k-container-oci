namespace oci_bzip;
import std;

// MSB-first BZh streams. An exhausted cursor stays invalid until the call returns.
fn take(s: const u8[:], bit: i64&, width: i64) -> i64 {
    if bit < 0 || bit + width > s.len * 8 { bit = -1; return -1; }
    var v = 0;
    for i in width { v = (v << 1) | (((s[bit >> 3] as i64) >> (7 - (bit & 7))) & 1); bit += 1; }
    return v;
}
struct Codes {
    begin:  i64[21]  = [0; 21], count: i64[21] = [0; 21], offset: i64[21] = [0; 21],
    symbol: i64[258] = [0; 258],
}
fn build(s: const u8[:], bit: i64&, n: i64, table: Codes&) -> bool {
    var len = take(s, bit, 5); var sizes: i64[258] = [0; 258];
    for i in n {
        loop {
            if len < 1 || len > 20 { return false; }
            let flag = take(s, bit, 1); if flag < 0 { return false; }
            if flag == 0 { break; }
            len += if take(s, bit, 1) == 0 { 1 } else { -1 };
        }
        sizes[i] = len; table.count[len] += 1;
    }
    var first = 0; var pos = 0;
    for j in 20 {
        let w = j + 1;
        table.begin[w] = first; table.offset[w] = pos;
        if first + table.count[w] > (1 << w) { return false; }
        for i in n { if sizes[i] == w { table.symbol[pos] = i; pos += 1; } }
        first = (first + table.count[w]) << 1;
    }
    return true;
}
fn symbol(s: const u8[:], bit: i64&, table: const Codes&) -> i64 {
    var v = 0;
    for j in 20 {
        let b = take(s, bit, 1); if b < 0 { return -1; }
        v = v * 2 + b; let w = j + 1;
        let k = v - table.begin[w];
        if k >= 0 && k < table.count[w] { return table.symbol[table.offset[w] + k]; }
    }
    return -1;
}
fn front(seq: u8[>..]&, pos: i64) -> u8 {
    let c = seq[pos]; for j in pos { seq[pos - j] = seq[pos - j - 1]; }
    seq[0] = c; return c;
}
fn column(s: const u8[:], bit: i64&, capacity: i64, last: u8[>..]&) -> bool {
    var alphabet = str(""); let mask = take(s, bit, 16);
    for i in 16 {
        if (mask & (32768 >> i)) == 0 { continue; }
        let map = take(s, bit, 16);
        for j in 16 { if (map & (32768 >> j)) != 0 { alphabet.push((16 * i + j) as u8); } }
    }
    let groups = take(s, bit, 3); let count = take(s, bit, 15);
    if alphabet.len == 0 || groups < 2 || groups > 6 || count < 1 || count > 18002 { return false; }
    var order = str(""); var selectors = str("");
    for i in groups { order.push(i as u8); }
    for i in count {
        var rank = 0;
        while take(s, bit, 1) == 1 { rank += 1; if rank >= groups { return false; } }
        if bit < 0 { return false; }
        selectors.push(front(order, rank));
    }
    var tables: Codes[6] = [default<Codes>(); 6];
    for i in groups { if !build(s, bit, alphabet.len + 2, tables[i]) { return false; } }
    var step = 1;
    for i in count * 50 {
        let code = symbol(s, bit, tables[selectors[i / 50]]);
        if code < 0 { return false; }
        if code == alphabet.len + 1 { return last.len > 0; }
        if code <= 1 {
            let run = (code + 1) * step;
            if run > capacity - last.len { return false; }
            for j in run { last.push(alphabet[0]); }
            step *= 2;
        } else {
            if last.len >= capacity { return false; }
            last.push(front(alphabet, code - 1)); step = 1;
        }
    }
    return false;
}
// Invert the stable ordering of the BWT last column, then undo first-stage runs.
fn restore(last: const u8[:], origin: i64, limit: i64, data: u8[>..]&) -> bool {
    if origin < 0 || origin >= last.len { return false; }
    var base: i64[257] = [0; 257]; var next: i64[>..] = [];
    for c in last { base[(c as i64) + 1] += 1; next.push(0); }
    for i in 256 { base[i + 1] += base[i]; }
    for i in last.len { let c = last[i]; next[base[c]] = i; base[c] += 1; }
    var row = origin; var repeats = 0; var prev: u8 = 0;
    for i in last.len {
        row = next[row]; let c = last[row];
        if repeats == 4 {
            if c > limit - data.len { return false; }
            for j in c { data.push(prev); }
            repeats = 0;
        } else {
            if data.len >= limit { return false; }
            data.push(c); repeats = if prev == c { repeats + 1 } else { 1 }; prev = c;
        }
    }
    return repeats != 4;
}
fn crc(data: const u8[:]) -> i64 {
    var state = 4294967295;
    for c in data {
        state ^= (c as i64) << 24;
        for i in 8 {
            let poly = if (state & 2147483648) != 0 { 79764919 } else { 0 };
            state = ((state << 1) & 4294967295) ^ poly;
        }
    }
    return state ^ 4294967295;
}
fn decode(s: const u8[:], limit: i64, out: u8[>..]&) -> bool {
    if s.len < 14 || s.len > 134217728 || limit < 0 || limit > 134217728 { return false; }
    var data = str(""); var bit = 0; var streams = 0; var blocks = 0;
    while bit < s.len * 8 {
        streams += 1;
        if streams > 256 || take(s, bit, 24) != 0x425a68 { return false; }
        let level = take(s, bit, 8) - 48; if level < 1 || level > 9 { return false; }
        var combined = 0;
        loop {
            let marker = take(s, bit, 48); let checksum = take(s, bit, 32);
            if checksum < 0 { return false; }
            if marker == 0x177245385090 {
                if combined != checksum || take(s, bit, (8 - (bit & 7)) & 7) != 0 { return false; }
                break;
            }
            blocks += 1;
            if blocks > 4096 || marker != 0x314159265359 || take(s, bit, 1) != 0 { return false; }
            let origin = take(s, bit, 24); let start = data.len; var last = str("");
            if !column(s, bit, level * 100000, last) || !restore(last, origin, limit, data) || crc(data[start..]) != checksum { return false; }
            combined = (((combined << 1) & 4294967295) | (combined >> 31)) ^ checksum;
        }
    }
    out.clear(); out.append(data); return true;
}
