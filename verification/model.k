import std;
import container_oci from "..";
import container_oci.internal.oci_watch;
import container_oci.internal.oci_rpc;
import container_oci.internal.oci_bzip;
import container_oci.internal.oci_archive_tar;
fn law(index: i64, expected: bool, actual: bool, post: bool) {
    print(index, " ", if expected { 1 } else { 0 }, " ", if actual { 1 } else { 0 }, " ", if post { 1 } else { 0 });
}
fn main() {
    let valid = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    var k = 0;
    for i in 72 {
        var hash = str(valid); if i < 71 { hash[i] = 'z'; }
        for n in -1..5 {
            let doc = str("{\"schemaVersion\":2,\"config\":{\"mediaType\":\"application/vnd.oci.image.config.v1+json\",\"size\":", n, ",\"digest\":\"", hash, "\"},\"layers\":[]}");
            var out = container_oci::Manifest { count: 7, .. };
            let ok = container_oci::read_manifest(doc, out) == 0;
            let post = if ok { out.count == 0 && container_oci::verify_blob(out.config, "abc") == (n == 3) } else { out.count == 7 };
            law(k, i == 71 && n >= 0, ok, post); k += 1;
        }
    }
    let media = ["application/vnd.oci.image.index.v1+json", "application/vnd.docker.distribution.manifest.list.v2+json", "application/vnd.oci.image.manifest.v1+json", "application/vnd.docker.distribution.manifest.v2+json"];
    let first = "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a";
    let a = str("{\"digest\":\"", first, "\",\"size\":2,\"mediaType\":\"test/a\"}");
    let b = str("{\"digest\":\"", valid, "\",\"size\":3,\"mediaType\":\"test/b\"}");
    let depths = [0, 16, 17];
    let prior = [0, 4094, 4096];
    for m in 4 { for fault in 4 { for event in 5 { for x in 3 { for y in 3 {
        let index = m < 2;
        var doc = str("{\"schemaVersion\":", if fault == 1 { 1 } else { 2 });
        if fault == 2 { doc.append(",\"schemaVersion\":2"); }
        if index { doc.append(",\"manifests\":["); doc.append(a); doc.push(','); }
        else { doc.append(",\"config\":"); doc.append(a); doc.append(",\"layers\":["); }
        if fault == 3 { doc.append("{}"); } else { doc.append(b); }
        doc.append("]}");
        var target = container_oci::describe(media[m], doc);
        if event == 3 { target.size += 1; }
        if event == 4 { target.digest = valid; }
        var pending: container_oci::Pending[>..] = [];
        pending.push(container_oci::Pending { target, depths[x] });
        var staged: container_oci::Descriptor[>..] = [];
        var visits = prior[y];
        let status = if event == 1 { 7 } else if event == 2 { 8 } else { 0 };
        let rc = container_oci::advance(pending, staged, visits, status, doc);
        let expected = if x == 2 || y == 2 { 6 } else if event == 1 { 0 } else if event == 2 { 8 } else if event > 2 { 5 } else if fault == 3 { 4 } else if fault > 0 { 1 } else if index && (x == 1 || y == 1) { 6 } else { 0 };
        var post = rc == expected && visits == prior[y] && pending.len == 1 && pending[0].desc.digest[..] == target.digest[..] && pending[0].depth == depths[x] && staged.len == 0;
        if expected == 0 {
            post = visits == prior[y] + 1;
            if event == 1 { post = post && pending.len == 0 && staged.len == 0; }
            else if index { post = post && pending.len == 2 && pending[1].desc.digest[..] == first && pending[0].desc.digest[..] == valid && pending[0].depth == 1 && staged.len == 1 && staged[0].digest[..] == target.digest[..]; }
            else { post = post && pending.len == 0 && staged.len == 3 && staged[0].digest[..] == target.digest[..] && staged[1].digest[..] == first && staged[2].digest[..] == valid; }
        }
        law(k, expected == 0, rc == 0, post); k += 1;
    } } } } }
    let names = ["pause:1", "localhost/team/image:1", "missing", "host:5000/no-tag", "repo:bad tag"];
    let mirrors = ["mirror.local", "bad/path", "", "bad host"];
    for x in 5 { for y in 4 {
        var request = str("old");
        let ok = container_oci::source_request(valid, names[x], [mirrors[y], mirrors[y]], request);
        var post = request == "old";
        if ok {
            let host = if x == 0 { "docker.io" } else { "localhost" };
            let repo = if x == 0 { "library/pause" } else { "team/image" };
            let mask = container_oci::field(request, 2);
            let one = str("labels.containerd.io/distribution.source.", host);
            let two = "labels.containerd.io/distribution.source.mirror.local";
            var expected_mask = str(""); expected_mask.push(10); expected_mask.push(one.len as u8); expected_mask.append(one); expected_mask.push(10); expected_mask.push(two.len as u8); expected_mask.append(two);
            post = mask == expected_mask && container_oci::has_source(request, valid, host, repo) && container_oci::has_source(request, valid, "mirror.local", repo);
        }
        law(k, x < 2 && y == 0, ok, post); k += 1;
    } }
    let repos = ["docker.io/library/nginx", "reg.test/mirror/x", "reg.test/mirrored/x", "reg.test/mirror/mirror/x"];
    let paths = ["library/nginx", "mirror/x", "mirrored/x", "mirror/mirror/x"];
    let registries = ["reg.test", "reg.test/mirror", "reg.test/mirror/", "else.test/cache", "bad//part", "bad/../path"];
    for i in 4 { for j in 6 {
        var names_out: container_oci::ImageName[>..] = [];
        names_out.push(container_oci::ImageName { "old" });
        let ok = container_oci::image_tag_names(str(repos[i], ":1"), valid, [registries[j], registries[j]], names_out);
        let skip = (i != 0 && j == 0) || ((i == 1 || i == 3) && (j == 1 || j == 2));
        var post = names_out.len == 1 && names_out[0].value[..] == "old";
        if ok {
            post = names_out.len == (if skip { 1 } else { 3 }) && names_out[0].value[..] == str(repos[i], "@", valid);
            if !skip {
                let base = str(if j == 2 { "reg.test/mirror" } else { registries[j] }, "/", paths[i]);
                post = post && names_out[1].value[..] == str(base, ":1") && names_out[2].value[..] == str(base, "@", valid);
            }
        }
        law(k, j < 4, ok, post); k += 1;
    } }
    for a in 4 { for b in 4 { for mode in 2 {
        var raw = str(""); container_oci::bytes_field(raw, 10, "localhost/image:v1");
        var desc = str(""); container_oci::bytes_field(desc, 10, "application/vnd.oci.image.manifest.v1+json");
        container_oci::bytes_field(desc, 18, valid); desc.push(24); desc.push(3);
        container_oci::bytes_field(raw, 26, desc);
        label(raw, "io.cattle.k3s.pinned", a); label(raw, "io.cri-containerd.pinned", b);
        var update = str("unchanged");
        let rc = container_oci::pin_request(raw, mode == 1, update);
        let duplicate = a == 3 || b == 3;
        let ignore = if mode == 1 { a == 1 && b == 1 } else { a != 1 };
        let expected = if duplicate { 8 } else if ignore { 11 } else { 0 };
        var post = rc == expected && update == "unchanged";
        if rc == 0 {
            let payload = container_oci::field(update, 1);
            let fields = container_oci::field(update, 2);
            post = container_oci::field(payload, 3) == desc && container_oci::field(payload, 1) == "localhost/image:v1" && container_oci::pin_state(payload) == (if mode == 1 { 15 } else { 0 }) && fields == "\x0a\x1blabels.io.cattle.k3s.pinned\x0a\x1flabels.io.cri-containerd.pinned";
        }
        law(k, expected == 0, rc == 0, post); k += 1;
    } } }
    let transport = [0, 6, 7];
    for i in 3 { for status in 17 { for attempt in 2 {
        let code = container_oci::image_status(transport[i], status);
        let result = container_oci::alias_decision(attempt, code);
        let conflict = i == 1 && status == 6;
        let expected = if i == 0 && status == 0 { 0 } else if i == 1 && status == 5 { 7 } else if conflict && attempt == 0 { 10 } else if conflict { 11 } else { 8 };
        law(k, conflict && attempt == 0, result == 10, result == expected); k += 1;
    } } }
    let list_names = ["a", "z", "m", "", "x\0y"];
    for x in 5 { for state in 4 { for content in 3 { for suffix in 3 {
        var page = str("");
        put_record(page, "z", 1, 0, valid);
        put_record(page, list_names[x], state, content, valid);
        if suffix == 1 { page.pop(); }
        if suffix == 2 { page.append("\x12\x00"); }
        var prior: container_oci::ImageName[>..] = [];
        prior.push(container_oci::ImageName { "previous" });
        let rc = container_oci::pinned_names(page, prior);
        let want = (x == 0 || x == 2) && state == 1 && content == 0 && suffix == 0;
        let post = if want { prior.len == 2 && prior[0].value[..] == list_names[x] && prior[1].value[..] == "z" } else { rc == 8 && prior.len == 1 && prior[0].value[..] == "previous" };
        law(k, want, rc == 0, post); k += 1;
    } } } }
    let keys = ["k3s", "k3s-other", "K3S", "", "other"];
    for i in 5 { for j in 5 { for bad in 2 {
        var data = str("");
        for id in [keys[i], keys[j]] {
            var lease = str(""); container_oci::bytes_field(lease, 10, id);
            container_oci::bytes_field(data, 10, lease);
        }
        if bad == 1 { data.pop(); }
        let invalid = bad == 1 || i == 3 || j == 3 || (i == 0 && j == 0);
        let want = if invalid { -1 } else if i == 0 || j == 0 { 1 } else { 0 };
        let actual = container_oci::legacy_lease(data);
        law(k, want == 1, actual == 1, actual == want); k += 1;
    } } }
    let statuses = [0, 7, 8, 10];
    for status in statuses { for count in 4 { for fault in 5 {
        var image = str("");
        container_oci::bytes_field(image, 10, valid);
        for t in count {
            let name: u8[>..] = if fault == 1 && t == count - 1 { "" } else if fault == 2 && t == count - 1 { "bad\0tag" } else { str("reg.test/image:", t) };
            container_oci::bytes_field(image, 18, name);
        }
        container_oci::bytes_field(image, 26, "reg.test/image@digest");
        var raw = str(""); container_oci::bytes_field(raw, 10, image);
        if fault == 3 { raw.pop(); }
        if fault == 4 { container_oci::bytes_field(raw, 10, image); }
        var tags: container_oci::ImageName[>..] = [];
        tags.push(container_oci::ImageName { "previous" });
        let hit = container_oci::cache_tags(status, raw, tags);
        let want = status == 0 && count > 0 && fault == 0;
        var post = tags.len == 1 && tags[0].value[..] == "previous";
        if want {
            post = tags.len == count;
            for i in tags.len { post = post && tags[i].value[..] == str("reg.test/image:", i); }
        }
        law(k, want, hit, post); k += 1;
    } } }
    for stage in 7 { for errors in [-1, 0, 1, 3] {
        let transitions = [0, 2, 3, 4, 5, 0, 0];
        let expected = if errors == 0 { transitions[stage] } else { 0 };
        let actual = container_oci::next_stage(stage, errors);
        law(k, expected != 0, actual != 0, expected == actual); k += 1;
    } }
    let spellings = ["nginx", "nginx:1", "localhost:5000/r:tag", "bad ref", "a/b:", "", "reg.test/A:1", "bad@sha256:12"];
    for x in 8 { for ws in ["", " \t", "　", " "] {
        let line = str(ws, spellings[x], ws);
        let value = container_oci::trim_name(line);
        var request = str("previous");
        let ok = container_oci::cri_request(value, request);
        let post = if x < 3 { container_oci::field(container_oci::field(request, 1), 1) == spellings[x] } else { request == "previous" };
        law(k, x < 3, ok, post && value == spellings[x]); k += 1;
    } }
    let time_values = ["2023-11-14T22:13:20Z", "2023-11-14T22:13:21Z", "2023-11-14T23:13:20+01:00", "2023-02-29T00:00:00Z"];
    let lists = ["null", "[]", "[\"localhost/valid:1\"]", "[1]"];
    let hashes = ["", ",\"sha256\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"", ",\"sha256\":\"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\"", ",\"sha256\":\"xyz\""];
    for t in 4 { for images in 4 { for h in 4 { for size in [2, 3, -1] {
        let raw = str("{\"/images/list.txt\":{\"modTime\":\"", time_values[t], "\",\"size\":", size, ",\"images\":", lists[images], hashes[h], "}}");
        var rows: container_oci::CachedList[>..] = [];
        rows.push(container_oci::CachedList { path: "old", size: 0, modified: 0, .. });
        var tags: container_oci::ImageName[>..] = []; tags.push(container_oci::ImageName { "keep" });
        let ok = container_oci::decode_cache(raw, rows, tags);
        let valid_cache = t != 3 && images != 3 && h != 3 && size >= 0;
        let want = valid_cache && t != 1 && size == 3 && images != 0 && h != 2;
        let entry = oci_watch::Entry { path: "/images/list.txt", size: 3, modified: 1700000000, digest: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", .. };
        let reuse = ok && rows.len == 1 && container_oci::cache_matches(rows[0], entry);
        var post = !valid_cache && !ok && rows.len == 1 && rows[0].path[..] == "old" && tags.len == 1 && tags[0].value[..] == "keep";
        if ok {
            var encoded = str("");
            post = valid_cache && rows.len == 1 && rows[0].count == images - 1 && tags.len == (if images == 2 { 1 } else { 0 }) && container_oci::encode_cache(rows, tags, encoded);
            post = post && find(encoded, if t == 1 { "2023-11-14T22:13:21Z" } else { "2023-11-14T22:13:20Z" }) >= 0;
        }
        law(k, want, reuse, post); k += 1;
    } } } }
    for final in 2 { for action in 3 { for delta in 3 { for wrong in 2 { for repeat in 4 {
        var msg = str(""); msg.push(8); msg.push(action as u8); msg.push(32); msg.push((delta + 1) as u8);
        let digest = str(valid); var returned = str(valid); if wrong == 1 { returned[7] = '0'; }
        container_oci::bytes_field(msg, 50, returned);
        var wire = str(""); assert(oci_rpc::encode(msg, 4096, wire) == 0);
        var packet = str(wire);
        if repeat > 0 { packet.append(wire); }
        if repeat == 2 { packet[packet.len - 1] = 'a'; }
        if repeat == 3 { packet.append(wire); }
        let expected = repeat < 2 && action == final + 1 && delta == 1 && (final == 0 || wrong == 0);
        let ok = container_oci::write_ack(packet, 2, 3 - final, digest);
        law(k, expected, ok, digest == valid); k += 1;
    } } } } }
    let names: const u8[:][5] = ["localhost/kense/pause:1", "pause:1", "localhost/kense/pause", "localhost/UP:1", ""];
    for version in 2 { for copies in 3 { for name in names {
        let layout = str("{\"imageLayoutVersion\":\"1.0.", version, "\"}");
        let one = str("{\"mediaType\":\"application/vnd.oci.image.manifest.v1+json\",\"digest\":\"", valid, "\",\"size\":3,\"annotations\":{\"io.containerd.image.name\":\"", name, "\"}}");
        var index = str("{\"schemaVersion\":2,\"manifests\":[");
        for n in copies { if n > 0 { index.push(44); } index.append(one); }
        index.append("]}");
        var roots: container_oci::Resolved[>..] = [];
        roots.push(container_oci::Resolved { "old", container_oci::Descriptor { .. }, 99 });
        let expected = version == 0 && copies == 1 && name == names[0];
        let ok = container_oci::archive_roots(layout, index, roots);
        law(k, expected, ok, roots.len == 1 && roots[0].line == (if expected { 1 } else { 99 }) && roots[0].name[..] == (if expected { name } else { "old" })); k += 1;
    } } }
    let paths: const u8[:][12] = ["a.txt", "a.tar", "a.tar.gz", "a.tgz", "a.tar.zst", "a.tzst", "a.tar.lz4", "a.tbz", "a.tar.bz2", "a.TBZ", "a.tar.part", "a.bz2"];
    let types: i64[12]         = [0, 1, 2, 2, 3, 3, 4, 5, 5, 0, 0, 0];
    for p in paths.len { for h in 3 { for n in 3 { for stale in 2 {
        let hash = if h == 0 { "" } else if h == 1 { "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" } else { "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" };
        let row = container_oci::CachedList { path: paths[p], size: 123, modified: stale, digest: hash, count: n - 1, .. };
        let entry = oci_watch::Entry { path: paths[p], size: 123, modified: 0, digest: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", .. };
        let expect = stale == 0 && (if p == 0 { n >= 1 && h < 2 } else { p <= 8 && n == 2 && h == 1 });
        law(k, expect, container_oci::can_restore(row, entry), oci_watch::supported(paths[p]) == (p <= 8) && oci_watch::image_format(paths[p]) == types[p]); k += 1;
    } } } }
    let plain = "aaaaabbbbaaaabbbbbb0123456789";
    let compressed: u8[58] = [66, 90, 104, 57, 49, 65, 89, 38, 83, 89, 74, 136, 138, 33, 0, 0, 10, 201, 0, 112, 0, 127, 224, 48, 0, 32, 0, 33, 164, 105, 136, 99, 66, 152, 0, 2, 70, 184, 207, 29, 247, 230, 174, 66, 81, 176, 133, 112, 93, 201, 20, 225, 66, 65, 42, 34, 40, 132];
    for prefix in 59 { for extra in 3 {
        var decoded = str("old");
        let expect = prefix == 58 && extra >= 1;
        let ok = oci_bzip::decode(compressed[..prefix], plain.len - 1 + extra, decoded);
        law(k, expect, ok, decoded == (if expect { plain } else { "old" })); k += 1;
    } }
    for i in 32 {
        var src = str(compressed); src[10 + i / 8] ^= (1 << (i % 8)) as u8;
        var decoded = str("old"); let ok = oci_bzip::decode(src, 128, decoded);
        law(k, false, ok, decoded == "old"); k += 1;
    }
    for mask in 8 { for malformed in 8 { for depth in [0, 15] {
        var entries: oci_archive_tar::Member[>..]   = [];
        var refs:    container_oci::Descriptor[>..] = [];
        var queue:   container_oci::Pending[>..]    = [];
        queue.push(container_oci::Pending { container_oci::Descriptor { .. }, 7 });
        var keep = str("");
        for i in 3 {
            var hash = str(valid); hash[7] = (48 + i) as u8;
            let media = if (malformed & (1 << i)) == 0 { "application/vnd.oci.image.manifest.v1+json" } else { "layer" };
            refs.push(container_oci::Descriptor { media, hash, 10 });
            if (mask & (1 << i)) != 0 {
                entries.push(oci_archive_tar::Member { name: str("blobs/sha256/", hash[7..]), .. });
                keep.push(hash[7]);
            }
        }
        let expected = mask > 0 && malformed == 0;
        let ok = container_oci::platform_children(entries, refs, depth, queue);
        var actual = str(""); var post = queue.len >= 1 && queue[0].depth == 7;
        for i in queue.len { if i > 0 { actual.push(queue[i].desc.digest[7]); post = post && queue[i].depth == depth + 1; } }
        law(k, expected, ok, post && (if expected { actual == keep } else { queue.len == 1 })); k += 1;
    } } }
    let empty_tar: u8[1024] = [0; 1024];
    let correct = "sha256:5f70bf18a086007016e948b04aed3b82103a36bea41755b6cddfaf10ace3c6ef";
    for i in 65 { for delta in 3 {
        var hash = str(correct); if i < 64 { hash[7 + i] = if hash[7 + i] == '0' { '1' } else { '0' }; }
        var budget = 1023 + delta; var desc = container_oci::Descriptor { size: 99, .. };
        let expected = i == 64 && delta >= 1;
        let ok = container_oci::docker_layer(empty_tar, hash, budget, desc);
        let post = if expected { budget == delta - 1 && desc.digest[..] == correct && desc.size == 1024 } else { budget == 1023 + delta && desc.size == 99 };
        law(k, expected, ok, post); k += 1;
    } }
    let names2: const u8[:][6] = ["busybox", "busybox:latest", "docker.io/library/busybox:latest", "index.docker.io/library/busybox:latest", "bad tag", ""];
    for i in names2.len { for prior in 3 {
        var images: container_oci::Resolved[>..] = [];
        let target = container_oci::Descriptor { digest: valid, .. };
        if prior > 0 {
            images.push(container_oci::Resolved { "docker.io/library/busybox:latest", if prior == 1 { target } else { container_oci::Descriptor { digest: correct, .. } }, 1 });
        }
        let ok = container_oci::docker_tag(names2[i], target, 2, images);
        let expected = i < 4 && prior != 2;
        let post = if prior > 0 { images.len == 1 && images[0].line == 1 && images[0].target.digest[..] == (if prior == 1 { valid } else { correct }) } else if expected { images.len == 1 && images[0].name[..] == "docker.io/library/busybox:latest" } else { images.len == 0 };
        law(k, expected, ok, post); k += 1;
    } }
}
fn put_record(page: u8[>..]&, name: const u8[:], state: i64, content: i64, digest: const u8[:]) {
    var item = str(""); container_oci::bytes_field(item, 10, name);
    label(item, "io.cattle.k3s.pinned", state);
    label(item, "io.cri-containerd.pinned", 1);
    if content != 1 {
        var desc = str(""); container_oci::bytes_field(desc, 10, "application/vnd.oci.image.manifest.v1+json");
        container_oci::bytes_field(desc, 18, if content == 0 { digest } else { "broken" });
        desc.append("\x18\x03"); container_oci::bytes_field(item, 26, desc);
    }
    container_oci::bytes_field(page, 10, item);
}
fn label(raw: u8[>..]&, key: const u8[:], state: i64) {
    if state == 0 { return; }
    var entry = str(""); container_oci::bytes_field(entry, 10, key);
    container_oci::bytes_field(entry, 18, if state == 2 { "custom" } else { "pinned" });
    container_oci::bytes_field(raw, 18, entry);
    if state == 3 { container_oci::bytes_field(raw, 18, entry); }
}
