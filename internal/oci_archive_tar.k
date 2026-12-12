namespace oci_archive_tar;

import std;

fn safe(name: const u8[:]) -> bool {
    if name.len == 0 || name[0] == '/' || contains(name, 92) || contains(name, 0) || contains(name, 58) { return false; }
    for part in split(name, '/') { if part == ".." || part == "." || part.len == 0 { return false; } }
    return !ends_with(name, "/");
}

struct Entry { name: u8[..100] = "", start: i64 = 0, size: i64 = 0, next: i64 = 0 }
fn octal(s: const u8[:]) -> i64 {
    var x = 0; var found = false; var done = false;
    for c in s { if c == 0 || c == 32 { if found { done = true; } continue; }
        if done || c < '0' || c > '7' { return -1; }
        x = x * 8 + c - 48; found = true; }
    return if found { x } else { -1 };
}
fn tar_diagnostic(offset: i64) -> u8[>..] { return str("invalid tar header at ", offset); }
fn read_entry(data: const u8[:], offset: i64, budget: i64, out: Entry&) -> bool {
    if offset < 0 || offset % 512 != 0 || offset > data.len - 512 { return false; }
    let h = data[offset..offset + 512];
    if h[257..262] != "ustar" || h[345] != 0 || (h[156] != '0' && h[156] != 0) { return false; }
    var sum = 0; for i in 512 { sum += if i >= 148 && i < 156 { 32 } else { h[i] }; }
    if octal(h[148..156]) != sum { return false; }
    let size = octal(h[124..136]); if size < 0 || size > budget { return false; }
    let next = offset + 512 + (size + 511) / 512 * 512;
    if next > data.len { return false; }
    var n = 0; while n < 100 && h[n] != 0 { n += 1; }
    if !safe(h[..n]) { return false; }
    out = Entry { h[..n], offset + 512, size, next }; return true;
}

struct Member { name: u8[..256] = "", start: i64 = 0, size: i64 = 0, directory: bool = false }
fn terminated(s: const u8[:]) -> const u8[:] {
    for i in s.len { if s[i] == 0 { return s[..i]; } }
    return s;
}
fn zero_block(data: const u8[:]) -> bool {
    for c in data { if c != 0 { return false; } }
    return true;
}
// No extraction to the filesystem. Offsets refer to the original tar buffer.
fn catalog(data: const u8[:], budget: i64, count: i64, out: Member[>..]&) -> bool {
    if data.len % 512 != 0 || budget < 0 || count < 0 { return false; }
    var next: Member[>..] = []; var pos = 0; var remaining = budget; var entries = 0;
    while pos <= data.len - 1024 {
        let h = data[pos..pos + 512];
        if zero_block(h) {
            if !zero_block(data[pos + 512..]) { return false; }
            sort(next) { a, b => compare(a.name, b.name) < 0 }
            for i in next.len { if i > 0 && next[i].name[..] == next[i - 1].name[..] { return false; } }
            out.clear(); out.append(next); return true;
        }
        if entries >= count || h[257..262] != "ustar" { return false; }
        entries += 1;
        let directory = h[156] == '5';
        if !directory && h[156] != '0' && h[156] != 0 { return false; }
        var sum = 0;
        for i in 512 { sum += if i >= 148 && i < 156 { 32 } else { h[i] }; }
        if octal(h[148..156]) != sum { return false; }
        let size = octal(h[124..136]);
        if size < 0 || size > remaining || size > data.len - pos - 512 || (directory && size != 0) { return false; }
        let prefix = terminated(h[345..500]); let base = terminated(h[..100]);
        var path = str("");
        if prefix.len > 0 { path.append(prefix); path.push('/'); }
        path.append(base);
        let skip = if starts_with(path, "./") { 2 } else { 0 };
        let end = if directory && ends_with(path, "/") { path.len - 1 } else { path.len };
        if !(directory && (path == "./" || path == ".")) {
            if end <= skip || !safe(path[skip..end]) { return false; }
            next.push(Member { path[skip..end], pos + 512, size, directory });
        }
        remaining -= size;
        pos += 512 + (size + 511) / 512 * 512;
    }
    return false;
}
fn lookup(entries: const Member[:], name: const u8[:]) -> i64 {
    var lo = 0; var hi = entries.len;
    while lo < hi {
        let mid = (lo + hi) / 2; let cmp = compare(entries[mid].name, name);
        if cmp == 0 { return if entries[mid].directory { -1 } else { mid }; }
        if cmp < 0 { lo = mid + 1; } else { hi = mid; }
    }
    return -1;
}
