namespace oci_watch;
import .crypto;

import std;
import os;

struct Watch { present: bool = false, content: u8[..4096] = "" }
fn watch_diagnostic(p: const u8[:]) -> const u8[:] {
    if p.len == 0 || contains(p, 0) || stat_kind(p, false) > 1 { return "invalid path"; }
    if stat_size(p, false) > 4096 { return "too large"; } return "";
}
fn next_change(w: Watch&, p: const u8[:]) -> i64 {
    if watch_diagnostic(p).len != 0 { return -1; }
    if stat_kind(p, false) == 0 { let had = w.present; w = Watch { .. }; return if had { 3 } else { 0 }; }
    var b: u8[>..] = []; if !read_file(p, b) || b.len > 4096 { return -1; }
    let event = if !w.present { 1 } else if w.content[..] != b[..] { 2 } else { 0 };
    w.present = true; w.content = b[..]; return event;
}

// A single consumer owns a sorted snapshot. Acknowledge only completed work.
struct Entry {
    path: u8[..1024] = "", size: i64 = 0, modified: i64 = 0, digest: u8[..64] = "",
    due:  i64        = 0, observed: i64 = 0, event: i64 = 0,
}
fn same(a: const Entry&, b: const Entry&) -> bool {
    return a.path[..] == b.path[..] && a.size == b.size && a.modified == b.modified && a.digest[..] == b.digest[..];
}
fn fingerprint(path: const u8[:], content: u8[>..]&, out: Entry&, limit: i64 = 16777216) -> bool {
    if path.len == 0 || path.len > 1024 || contains(path, 0) || stat_kind(path, false) != 1 { return false; }
    let size = stat_size(path, false); let stamp = stat_mtime(path, false);
    if size < 0 || size > limit || limit > 134217728 || stamp < 0 { return false; }
    let fd = os_reader::open(path); if fd == 0 { return false; } defer os_reader::close(fd);
    var data = str("");
    loop {
        let n = os_reader::read(fd, data, min(65536, size + 1 - data.len));
        if n < 0 || data.len > size { return false; }
        if n == 0 { break; }
    }
    if data.len != size || stat_kind(path, false) != 1 || stat_size(path, false) != size || stat_mtime(path, false) != stamp { return false; }
    let hash = crypto::sha256_hex(data);
    out = Entry { path: path, size: size, modified: stamp, digest: hash, .. };
    content.clear(); content.append(data); return true;
}
fn observe(previous: const Entry&, sample: const Entry&, now: i64, delay: i64, initial: bool, out: Entry&) -> i64 {
    if now < 0 || delay < 0 || delay > 86400000 || now > 9223372036854775807 - delay || sample.path.len == 0 { return -1; }
    if previous.path.len > 0 && (previous.path[..] != sample.path[..] || previous.observed > now) { return -1; }
    var next = sample;
    if same(previous, sample) {
        next.event = previous.event; next.due = previous.due;
    } else {
        next.event = if previous.path.len == 0 || previous.event == 1 { 1 } else { 2 };
        next.due = if initial { now } else { now + delay };
    }
    next.observed = now;
    out = next;
    return if now >= next.due { next.event } else { 0 };
}
fn ready(item: const Entry&) -> bool { return item.event != 0 && item.observed >= item.due; }
fn acknowledge(item: Entry&, completed: const Entry&) -> bool {
    if !ready(item) || !same(item, completed) || item.due != completed.due || item.observed != completed.observed || item.event != completed.event { return false; }
    item.event = 0; return true;
}
struct Folder { path: u8[..1024], depth: i64 }
fn absent(root: const u8[:]) -> bool {
    var slash = -1;
    for i in root.len { if root[i] == '/' { slash = i; } }
    let parent = if slash < 0 { "." } else if slash == 0 { "/" } else { root[..slash] };
    var names = str("");
    if !list_dir(parent, names) { return false; }
    for name in split(names, 10) { if name == root[slash + 1..] { return false; } }
    return true;
}
fn image_format(path: const u8[:]) -> i64 {
    if ends_with(path, ".tar") { return 1; }
    if ends_with(path, ".tar.gz") || ends_with(path, ".tgz") { return 2; }
    if ends_with(path, ".tar.zst") || ends_with(path, ".tzst") { return 3; }
    if ends_with(path, ".tar.lz4") { return 4; }
    if ends_with(path, ".tar.bz2") || ends_with(path, ".tbz") { return 5; }
    return 0;
}
fn supported(path: const u8[:]) -> bool {
    return ends_with(path, ".txt") || image_format(path) != 0;
}
fn scan_tree(root: const u8[:], suffix: const u8[:], now: i64, delay: i64, initial: bool, state: Entry[>..]&, removed: Entry[>..]&, archives: bool = false) -> i64 {
    if root.len == 0 || root.len > 1024 || contains(root, 0) || ends_with(root, "/") || contains(root, 10) || suffix.len == 0 || contains(suffix, '/') || now < 0 || delay < 0 || delay > 86400000 || now > 9223372036854775807 - delay { return -1; }
    for i in state.len {
        if state[i].observed > now || (i > 0 && compare(state[i - 1].path, state[i].path) >= 0) { return -1; }
    }
    var queue: Folder[>..] = [];
    let kind = stat_kind(root, false);
    if kind == 2 { queue.push(Folder { root, 0 }); }
    else if kind != 0 || !absent(root) { return -2; }
    var live: Entry[>..] = [];
    var budget = if archives { 536870912 } else { 67108864 }; var visited = 0;
    while queue.len > 0 {
        let dir = queue[queue.len - 1]; queue.pop();
        var names = str(""); if !list_dir(dir.path, names) { return -2; }
        for name in split(names, 10) {
            if name.len == 0 { continue; }
            visited += 1;
            let path = str(dir.path[..], "/", name);
            if visited > 16384 || path.len > 1024 { return -3; }
            let ty = stat_kind(path, false);
            if ty == 0 { return -2; }
            if ty == 2 {
                if dir.depth >= 32 { return -3; }
                queue.push(Folder { path, dir.depth + 1 });
            } else if ty == 1 && (ends_with(name, suffix) || (archives && image_format(name) != 0)) {
                var data = str(""); var e = Entry { .. };
                let cap = if archives && image_format(name) > 0 { 134217728 } else { 16777216 };
                if live.len >= 4096 || stat_size(path, false) > min(cap, budget) { return -3; }
                if !fingerprint(path, data, e, cap) { return -2; }
                budget -= e.size; if budget < 0 { return -3; }
                live.push(e);
            }
        }
    }
    sort(live) { a, b => compare(a.path, b.path) < 0 }
    var gone: Entry[>..] = []; var pos = 0; var count = 0;
    for i in live.len {
        if i > 0 && live[i - 1].path[..] == live[i].path[..] { return -2; }
        while pos < state.len && compare(state[pos].path, live[i].path) < 0 { gone.push(state[pos]); pos += 1; }
        var old = Entry { .. };
        if pos < state.len && state[pos].path[..] == live[i].path[..] { old = state[pos]; pos += 1; }
        let sample = live[i];
        let event = observe(old, sample, now, delay, initial, live[i]);
        if event < 0 { return -1; }
        if event > 0 { count += 1; }
    }
    while pos < state.len { gone.push(state[pos]); pos += 1; }
    for i in gone.len { gone[i].event = 3; gone[i].due = now; gone[i].observed = now; }
    state.clear(); state.append(live); removed.clear(); removed.append(gone);
    return count;
}
