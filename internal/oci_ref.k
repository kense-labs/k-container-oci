namespace oci_ref;
import std;
import .oci_ip;
struct Parts { registry_end: i64 = 0, repository_end: i64 = 0, tag_start: i64 = 0, tag_end: i64 = 0, digest_start: i64 = 0 }
fn reference_diagnostic(rc: i64) -> const u8[:] {
    if rc == 0 { return "ok"; } if rc == 1 { return "empty or oversized image name"; }
    if rc == 2 { return "invalid registry or port"; } if rc == 3 { return "invalid repository component"; }
    if rc == 4 { return "invalid or missing tag"; } return "expected sha256 digest";
}
fn alpha(c: u8) -> bool { return (c >= 97 && c <= 122) || (c >= 48 && c <= 57); }
fn word(c: u8) -> bool { return alpha(c) || (c >= 65 && c <= 90); }
fn lower_hex(s: const u8[:]) -> bool {
    for c in s { if !(c >= 48 && c <= 57) && !(c >= 97 && c <= 102) { return false; } } return true;
}
fn component(s: const u8[:]) -> bool {
    if s.len == 0 || !alpha(s[0]) { return false; }
    var p = 1;
    while p < s.len {
        let c = s[p]; p += 1;
        if alpha(c) { continue; }
        if c == 45 { while p < s.len && s[p] == 45 { p += 1; } }
        else if c == 95 { if p < s.len && s[p] == 95 { p += 1; } }
        else if c != 46 { return false; }
        if p == s.len || !alpha(s[p]) { return false; }
    }
    return true;
}
fn registry(s: const u8[:]) -> bool {
    if s.len == 0 { return false; } var p = 0;
    if s[0] == 91 {
        while p < s.len && s[p] != 93 { p += 1; }
        var ip: u8[16] = [0; 16];
        if p == s.len || oci_ip::parse(s[1..p], ip) != 16 { return false; } p += 1;
    } else {
        while p < s.len && s[p] != 58 { p += 1; }
        if p == 0 || p > 253 || s[p - 1] == 46 { return false; }
        for label in split(s[0..p], '.') {
            if label.len == 0 || label.len > 63 || !word(label[0]) || !word(label[label.len - 1]) { return false; }
            for c in label { if !word(c) && c != 45 { return false; } }
        }
    }
    if p == s.len { return true; }
    if s[p] != 58 || p + 1 == s.len || s.len - p > 6 { return false; }
    var port = 0; for c in s[p + 1..] { if c < 48 || c > 57 { return false; } port = port * 10 + c - 48; }
    return port > 0 && port <= 65535;
}
// Keep the original input for CRI. All offsets below refer to normalized.
fn parse_reference(input: const u8[:], require_tag: bool, normalized: u8[>..]&, out: Parts&) -> i64 {
    if input.len == 0 || input.len > 512 || (input.len == 64 && lower_hex(input)) { return 1; }
    let named, digest, pinned = split_once(input, '@');
    if pinned && (digest.len != 71 || digest[0..7] != "sha256:" || !lower_hex(digest[7..])) { return 5; }
    var slash: i64 = -1; var colon: i64 = -1;
    for i in named.len { if named[i] == 47 { slash = i; } if named[i] == 58 { colon = i; } }
    let tagged = colon > slash;
    if require_tag && !tagged { return 4; }
    var end = named.len;
    if tagged {
        let tag = named[colon + 1..]; end = colon;
        if tag.len == 0 || tag.len > 128 || (!word(tag[0]) && tag[0] != 95) { return 4; }
        for c in tag { if !word(c) && c != 95 && c != 45 && c != 46 { return 4; } }
    }
    let name = named[0..end]; if name.len == 0 || name[0] == 47 || name[name.len - 1] == 47 { return 3; }
    let first, tail, more = split_once(name, '/');
    var host = more && (first == "localhost" || contains(first, 46) || contains(first, 58));
    if more { for c in first { if c >= 65 && c <= 90 { host = true; } } }
    var buf = str(""); var begin = 0;
    if host {
        if !registry(first) { return 2; }
        if first == "index.docker.io" { buf.append("docker.io"); } else { buf.append(first); }
        begin = first.len + 1;
    } else { buf.append("docker.io"); }
    var parts = Parts { .. }; parts.registry_end = buf.len;
    let repo = name[begin..]; if repo.len == 0 || repo[0] == 47 { return 3; }
    if buf[..] == "docker.io" && !contains(repo, 47) { buf.append("/library"); }
    for part in split(repo, '/') { if !component(part) { return 3; } buf.push(47); buf.append(part); }
    if buf.len > 255 { return 1; } parts.repository_end = buf.len;
    if !pinned || require_tag {
        buf.push(58); parts.tag_start = buf.len;
        if tagged { buf.append(named[colon + 1..]); } else { buf.append("latest"); }
        parts.tag_end = buf.len;
    }
    if pinned { buf.push(64); parts.digest_start = buf.len; buf.append(digest); }
    normalized.clear(); normalized.append(buf); out = parts; return 0;
}
