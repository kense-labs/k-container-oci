import std;
import container_oci from "..";
import container_oci.internal.oci_watch;
import os;
import container_oci.internal.oci_bzip;
import container_oci.internal.oci_archive_tar;
fn main() {
    let text = """
    {"schemaVersion":2,"mediaType":"application/vnd.oci.image.manifest.v1+json",
    "config":{"mediaType":"application/vnd.oci.image.config.v1+json","size":2,"digest":"sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"},
    "layers":[
    {"mediaType":"application/vnd.oci.image.layer.v1.tar","size":3,"digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"},
    {"mediaType":"application/vnd.oci.image.layer.v1.tar+gzip","size":5,"digest":"sha256:2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"}]}
    """;
    var image = container_oci::Manifest { .. };
    assert(container_oci::read_manifest(text, image) == 0 && image.count == 2);
    assert(container_oci::verify_blob(image.config, "{}"));
    assert(container_oci::verify_blob(image.layers[0], "abc") && container_oci::verify_blob(image.layers[1], "hello"));
    assert(!container_oci::verify_blob(image.layers[0], "hello") && !container_oci::verify_blob(image.layers[1], "HELLO"));
    let rc = container_oci::read_manifest("{\"schemaVersion\":1}", image);
    assert(container_oci::oci_diagnostic(rc) == "invalid manifest" && image.count == 2);
    var other = container_oci::Manifest { .. }; assert(container_oci::read_manifest(text, other) == 0);
    let folder = str("blobs-", random_seed()); assert(make_dir(folder)); defer delete_dir(folder);
    for i in 3 {
        let desc = if i == 0 { image.config } else { image.layers[i - 1] };
        let file = str(folder, "/", desc.digest[7..]); assert(write_file(file, if i == 0 { "{}" } else if i == 1 { "abc" } else { "hello" }));
    }
    assert(container_oci::check_store(other, folder) == 0);
    let file = str(folder, "/", other.layers[0].digest[7..]); assert(write_file(file, "bad"));
    assert(container_oci::check_store(other, folder) == 2);
    for i in 3 { let desc = if i == 0 { image.config } else { image.layers[i - 1] }; let path = str(folder, "/", desc.digest[7..]); assert(delete_file(path)); }
    assert(container_oci::check_store(image, folder) == 1);
    let target = container_oci::describe("application/vnd.oci.image.manifest.v1+json", text);
    var refs: container_oci::Descriptor[>..] = [];
    assert(container_oci::children(target, text, refs) == 0 && refs.len == 3);
    assert(refs[0].digest[..] == image.config.digest[..] && refs[2].digest[..] == image.layers[1].digest[..]);
    assert(container_oci::children(target, "wrong", refs) == 5 && refs.len == 3);
    assert(container_oci::get_digests("", target, refs) == 8 && refs.len == 3);
    var req = str("");
    assert(container_oci::source_request(target.digest, "localhost/test/image:t", ["example.org:5000"], req));
    assert(container_oci::has_source(req, target.digest, "localhost", "test/image"));
    assert(!container_oci::has_source(req, target.digest, "localhost", "wrong"));
    assert(!container_oci::source_request(target.digest, "localhost/test/image", ["example.org"], req));
    assert(container_oci::has_source(req, target.digest, "example.org:5000", "test/image"));
    var aliases: container_oci::ImageName[>..] = [];
    assert(container_oci::image_tag_names("nginx:1.29.4", target.digest, ["registry.example.com/", "registry.example.com"], aliases));
    assert(aliases.len == 3 && aliases[1].value[..] == "registry.example.com/library/nginx:1.29.4");
    assert(!container_oci::image_tag_names(str("nginx@", target.digest[..]), target.digest, ["registry.example.com"], aliases) && aliases.len == 3);
    assert(container_oci::image_tag_names("registry.example.com/mirror/library/nginx:1", target.digest, ["registry.example.com/mirror"], aliases) && aliases.len == 1);
    var raw = str("old");
    assert(container_oci::get_image("", "localhost/image:1", raw) == 8 && raw == "old");
    assert(container_oci::alias_decision(1, 10) == 11);
    var page = str("");
    var descriptor = str(""); container_oci::bytes_field(descriptor, 10, target.media); container_oci::bytes_field(descriptor, 18, target.digest);
    descriptor.append("\x18\x08");
    var pin = str(""); container_oci::bytes_field(pin, 10, "io.cattle.k3s.pinned"); container_oci::bytes_field(pin, 18, "pinned");
    for i in 512 {
        var record = str(""); container_oci::bytes_field(record, 10, str("localhost/fixture:", i));
        container_oci::bytes_field(record, 18, pin); container_oci::bytes_field(record, 26, descriptor);
        container_oci::bytes_field(page, 10, record);
    }
    var batch: container_oci::ImageName[>..] = [];
    assert(page.len > 65530 && container_oci::pinned_names(page, batch) == 0 && batch.len == 512);
    assert(container_oci::pinned_names(page[..page.len - 1], batch) == 8 && batch.len == 512);
    assert(container_oci::pinned_names("", batch) == 0 && batch.len == 0);
    let path = str("preload-", random_seed(), ".TxT"); defer delete_file(path);
    assert(write_file(path, " \ninvalid reference\r\nlocalhost/check:1\n\nlocalhost/check:2"));
    var state = container_oci::PreloadReport { .. };
    var saved: container_oci::Resolved[>..] = [];
    saved.push(container_oci::Resolved { "old", target, 1 });
    assert(container_oci::preload_list("", path, ["mirror.test/cache"], saved, state) == 8);
    assert(state.stage == 1 && state.ignored == 1 && state.first_line == 3 && state.failed == 2 && saved.len == 1 && saved[0].name[..] == "old");
    var long_line = str(""); for i in 65536 { long_line.push(65); }
    assert(container_oci::preload_text("", long_line, ["mirror.test"], saved, state) == 6);
    assert(state.failed == 1 && state.first_line == 1 && saved.len == 1);
    assert(write_file(path, "\r\nnot valid\n"));
    assert(container_oci::preload_list("", path, ["mirror.test"], saved, state) == 0 && saved.len == 0 && state.stage == 5 && state.ignored == 1);
    assert(container_oci::prefix_request(target.digest, "localhost/app:1", ["mirror.test/cache/"], req));
    assert(container_oci::has_source(req, target.digest, "mirror.test/cache", "app"));
    let root = str("directory-", random_seed()); assert(make_dir(root));
    let cache = str(root, "/.cache.json"); let list = str(root, "/list.txt");
    assert(write_file(cache, "") && write_file(list, "\n"));
    var watch: oci_watch::Entry[>..] = []; var report = container_oci::ScanReport { .. };
    assert(container_oci::poll_lists("", root, ["mirror.test"], 0, true, watch, report) == 0 && report.loaded == 1 && report.persisted);
    var snapshot = str(""); assert(read_file(cache, snapshot) && find(snapshot, "list.txt") >= 0);
    assert(container_oci::poll_lists("", root, ["mirror.test"], 0, true, watch, report) == 0 && report.restored == 1);
    assert(write_file_atomic(cache, "{") && delete_file(list));
    assert(container_oci::poll_lists("", root, ["mirror.test"], 1, false, watch, report) == 8 && watch.len == 1);
    var corrupt = str(""); assert(read_file(cache, corrupt) && corrupt == "{");
    assert(write_file_atomic(cache, snapshot));
    assert(container_oci::poll_lists("", root, ["mirror.test"], 2, false, watch, report) == 0 && report.removed == 1 && watch.len == 0);
    assert(delete_file(cache) && delete_dir(root));
    var imported: container_oci::Resolved[>..] = [];
    var progress = container_oci::PreloadReport { stage: 99, .. };
    let formats: const u8[:][7] = ["a.tar", "a.TGZ", "a.tar.gz", "a.tzst", "a.tar.zst", "a.tar.lz4", "a.tbz"];
    for name in formats {
        var untouched = str("old");
        assert(!container_oci::unpack_tar(name, "bad", 4096, untouched) && untouched == "old");
        assert(container_oci::preload_archive("", name, "bad", 4096, [], imported, progress) == 5);
        assert(imported.len == 0 && progress.stage == 99);
    }
    let plain = "aaaaabbbbaaaabbbbbb0123456789";
    let compressed: u8[58] = [66, 90, 104, 57, 49, 65, 89, 38, 83, 89, 74, 136, 138, 33, 0, 0, 10, 201, 0, 112, 0, 127, 224, 48, 0, 32, 0, 33, 164, 105, 136, 99, 66, 152, 0, 2, 70, 184, 207, 29, 247, 230, 174, 66, 81, 176, 133, 112, 93, 201, 20, 225, 66, 65, 42, 34, 40, 132];
    var both = str(compressed); both.append(compressed);
    var expanded = str("keep");
    assert(!oci_bzip::decode(both, 2 * plain.len - 1, expanded) && expanded == "keep");
    assert(oci_bzip::decode(both, 2 * plain.len, expanded) && expanded == str(plain, plain));
    both.push(0); assert(!oci_bzip::decode(both, 128, expanded) && expanded == str(plain, plain));
    assert(make_dir(root) && write_file(cache, "") && write_file(list, ""));
    let bz = str(root, "/seed.tbz"); assert(write_file(bz, compressed));
    assert(container_oci::poll_lists("", root, [], 0, true, watch, report) == 8 && report.failed == 1 && report.loaded == 1);
    assert(container_oci::poll_lists("", root, [], 1, false, watch, report) == 8 && report.failed == 1 && report.loaded == 0);
    assert(delete_file(list) && delete_file(bz));
    assert(container_oci::poll_lists("", root, [], 2, false, watch, report) == 0 && report.removed == 2);
    assert(delete_file(cache) && delete_dir(root));
    let legacy = "[{\"Config\":\"config.json\",\"RepoTags\":[\"busybox\",\"busybox:latest\"],\"Layers\":[\"layer.tar\"]}]";
    let cfg_text = "{\"rootfs\":{\"type\":\"layers\",\"diff_ids\":[\"sha256:5f70bf18a086007016e948b04aed3b82103a36bea41755b6cddfaf10ace3c6ef\"]}}";
    let empty_tar: u8[1024] = [0; 1024]; var packed = str(cfg_text, empty_tar, legacy);
    let members = [oci_archive_tar::Member { "config.json", 0, cfg_text.len, false }, oci_archive_tar::Member { "layer.tar", cfg_text.len, 1024, false }, oci_archive_tar::Member { "manifest.json", cfg_text.len + 1024, legacy.len, false }];
    var docs: container_oci::Stored[>..] = []; var extra = str("");
    assert(container_oci::docker_plan(packed, members, imported, docs, extra));
    assert(imported.len == 1 && imported[0].name[..] == "docker.io/library/busybox:latest" && docs.len == 3 && docs[0].start == packed.len);
    assert(container_oci::verify_blob(imported[0].target, extra));
    packed[cfg_text.len] = 1;
    var keep = str("original"); docs.clear();
    assert(!container_oci::docker_plan(packed, members, imported, docs, keep));
    assert(keep == "original" && docs.len == 0 && imported.len == 1);
    print("E2E OK");
}
