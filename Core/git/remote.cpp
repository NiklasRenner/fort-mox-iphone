#include "remote.h"

#include "catalog/json.h"
#include "simdjson.h"

#include <git2.h>
#include <git2/sys/errors.h>
#include <openssl/evp.h>
#include <openssl/pem.h>

#include <algorithm>
#include <filesystem>
#include <memory>
#include <stdexcept>
#include <vector>

namespace {

using Json = simdjson::dom::element;
/// Everything of ours is in this folder, so that whatever else is in the repository stays as it is.
const char* const OURS = "fort-mox";

template <auto Free> struct Frees {
    template <class T> void operator()(T* thing) const { Free(thing); }
};
template <class T, auto Free> using Held = std::unique_ptr<T, Frees<Free>>;
using Tree = Held<git_tree, git_tree_free>;
using Commit = Held<git_commit, git_commit_free>;
using Builder = Held<git_treebuilder, git_treebuilder_free>;
using Server = Held<git_remote, git_remote_free>;

std::string said() {
    auto* error = git_error_last();
    return error && error->message ? error->message : "git failed";
}
void check(int result) {
    if (result < 0) throw std::runtime_error(said());
}
/// Calls a git function that hands out a new thing.
template <class Holder, class Make> Holder made(Make make) {
    typename Holder::pointer out = nullptr;
    check(make(&out));
    return Holder(out);
}

std::string words(const Json& request, const char* name) {
    std::string_view text;
    if (request[name].get(text) != simdjson::SUCCESS) throw std::runtime_error("no " + std::string(name) + " in the request");
    return std::string(text);
}
git_oid number(const std::string& hex) {
    git_oid id;
    check(git_oid_fromstr(&id, hex.c_str()));
    return id;
}

// ----- the server -----

/// One talk with the server: who we take it to be, and what came of it.
struct Talk {
    std::string secret;
    std::vector<std::string> trusted;
    std::string stranger, refusal;
    bool keyShown = false;
};

std::string fingerprint(const git_cert_hostkey& key) {
    unsigned char out[48];
    int size = EVP_EncodeBlock(out, key.hash_sha256, sizeof key.hash_sha256);
    while (size && out[size - 1] == '=') size--;
    return "SHA256:" + std::string((char*)out, size);
}

int isServerKnown(git_cert* cert, int, const char*, void* payload) {
    auto& talk = *(Talk*)payload;
    if (cert->cert_type != GIT_CERT_HOSTKEY_LIBSSH2) return GIT_ECERTIFICATE;
    auto& key = *(git_cert_hostkey*)cert;
    if (!(key.type & GIT_CERT_SSH_SHA256)) return GIT_ECERTIFICATE;
    auto print = fingerprint(key);
    if (std::find(talk.trusted.begin(), talk.trusted.end(), print) != talk.trusted.end()) return 0;
    talk.stranger = print;
    git_error_set_str(GIT_ERROR_SSH, "unknown server");
    return GIT_ECERTIFICATE;
}

int showKey(git_credential** out, const char*, const char* user, unsigned allowed, void* payload) {
    auto& talk = *(Talk*)payload;
    if (allowed & GIT_CREDENTIAL_USERNAME) return git_credential_username_new(out, user ? user : "git");
    if (talk.keyShown || !(allowed & GIT_CREDENTIAL_SSH_MEMORY)) {
        git_error_set_str(GIT_ERROR_SSH, "the server doesn't take this key");
        return GIT_EAUTH;
    }
    talk.keyShown = true;
    return git_credential_ssh_key_memory_new(out, user ? user : "git", nullptr, talk.secret.c_str(), nullptr);
}

/// The server took the commits but not the branch.
int branchAnswer(const char*, const char* status, void* payload) {
    if (status) ((Talk*)payload)->refusal = status;
    return 0;
}

git_remote_callbacks callbacks(Talk& talk) {
    git_remote_callbacks out = GIT_REMOTE_CALLBACKS_INIT;
    out.certificate_check = isServerKnown;
    out.credentials = showKey;
    out.push_update_reference = branchAnswer;
    out.payload = &talk;
    return out;
}

Talk talkFrom(const Json& request, const std::string& secret) {
    Talk talk{secret};
    simdjson::dom::array prints;
    if (request["trusted"].get(prints) == simdjson::SUCCESS)
        for (auto print : prints) talk.trusted.emplace_back(std::string_view(print));
    return talk;
}

std::string problem(const char* what, const std::string& why, const std::string& print = "") {
    return "{\"problem\":" + asJson(what) + ",\"said\":" + asJson(why) + (print.empty() ? "" : ",\"fingerprint\":" + asJson(print)) + "}";
}

std::string problem(int result, const Talk& talk) {
    auto* error = git_error_last();
    auto why = said();
    if (!talk.stranger.empty()) return problem("stranger", why, talk.stranger);
    if (result == GIT_EAUTH) return problem("refused", why);
    if (result == GIT_ENONFASTFORWARD) return problem("behind", why);
    if (result == GIT_TIMEOUT || (error && (error->klass == GIT_ERROR_NET || error->klass == GIT_ERROR_OS))) return problem("unreachable", why);
    return problem("other", why);
}

std::string fetch(git_repository* repo, const Json& request, const std::string& secret) {
    auto talk = talkFrom(request, secret);
    auto server = made<Server>([&](auto out) { return git_remote_create_anonymous(out, repo, words(request, "url").c_str()); });
    auto calls = callbacks(talk);
    if (int result = git_remote_connect(server.get(), GIT_DIRECTION_FETCH, &calls, nullptr, nullptr); result < 0) return problem(result, talk);

    const git_remote_head** heads = nullptr;
    size_t count = 0;
    if (int result = git_remote_ls(&heads, &count, server.get()); result < 0) return problem(result, talk);
    // the branch the server calls its own, or main where that one doesn't exist yet
    std::string branch;
    git_oid head{};
    auto look = [&](auto fits) {
        for (size_t i = 0; i < count && branch.empty(); i++)
            if (std::string name = heads[i]->name; name.starts_with("refs/heads/") && fits(name)) (branch = name.substr(11), head = heads[i]->oid);
    };
    for (size_t i = 0; i < count; i++)
        if (std::string(heads[i]->name) == "HEAD" && heads[i]->symref_target) look([to = std::string(heads[i]->symref_target)](auto& name) { return name == to; });
    look([](auto& name) { return name == "refs/heads/main"; });
    look([](auto&) { return true; });
    if (branch.empty()) return R"({"head":null,"branch":"main"})";

    if (!git_odb_exists(made<Held<git_odb, git_odb_free>>([&](auto out) { return git_repository_odb(out, repo); }).get(), &head)) {
        auto spec = "+refs/heads/" + branch + ":refs/remotes/origin/" + branch;
        char* specs[] = {spec.data()};
        git_strarray wanted{specs, 1};
        git_fetch_options options = GIT_FETCH_OPTIONS_INIT;
        options.callbacks = calls;
        options.download_tags = GIT_REMOTE_DOWNLOAD_TAGS_NONE;
        if (int result = git_remote_fetch(server.get(), &wanted, &options, nullptr); result < 0) return problem(result, talk);
    }
    return "{\"head\":" + asJson(git_oid_tostr_s(&head)) + ",\"branch\":" + asJson(branch) + "}";
}

std::string push(git_repository* repo, const Json& request, const std::string& secret) {
    auto talk = talkFrom(request, secret);
    auto commit = number(words(request, "commit"));
    auto branch = "refs/heads/" + words(request, "branch");
    git_reference* made_ = nullptr;
    check(git_reference_create(&made_, repo, branch.c_str(), &commit, 1, nullptr));
    git_reference_free(made_);
    auto server = made<Server>([&](auto out) { return git_remote_create_anonymous(out, repo, words(request, "url").c_str()); });
    // without a + in front, so nothing that is there can be lost
    auto spec = branch + ":" + branch;
    char* specs[] = {spec.data()};
    git_strarray wanted{specs, 1};
    git_push_options options = GIT_PUSH_OPTIONS_INIT;
    options.callbacks = callbacks(talk);
    if (int result = git_remote_push(server.get(), &wanted, &options); result < 0) return problem(result, talk);
    // somebody else was first, a moment ago
    if (talk.refusal.find("fetch first") != talk.refusal.npos || talk.refusal.find("non-fast-forward") != talk.refusal.npos || talk.refusal.find("lock") != talk.refusal.npos)
        return problem("behind", talk.refusal);
    return talk.refusal.empty() ? "{}" : problem("other", talk.refusal);
}

// ----- the copy on this phone -----

Tree rootOf(git_repository* repo, const git_oid& id) {
    auto commit = made<Commit>([&](auto out) { return git_commit_lookup(out, repo, &id); });
    return made<Tree>([&](auto out) { return git_commit_tree(out, commit.get()); });
}

std::string read(git_repository* repo, const Json& request) {
    auto id = number(words(request, "commit"));
    git_commit* found = nullptr;
    if (git_commit_lookup(&found, repo, &id) < 0) return R"({"files":null,"others":[]})";
    git_commit_free(found);
    auto root = rootOf(repo, id);
    std::string files = "null", others;
    for (size_t i = 0; i < git_tree_entrycount(root.get()); i++) {
        auto* entry = git_tree_entry_byindex(root.get(), i);
        if (std::string name = git_tree_entry_name(entry); name != OURS || git_tree_entry_type(entry) != GIT_OBJECT_TREE) {
            others += (others.empty() ? "" : ",") + asJson(name);
            continue;
        }
        auto ours = made<Tree>([&](auto out) { return git_tree_lookup(out, repo, git_tree_entry_id(entry)); });
        files = "{";
        for (size_t j = 0; j < git_tree_entrycount(ours.get()); j++) {
            auto* file = git_tree_entry_byindex(ours.get(), j);
            if (git_tree_entry_type(file) != GIT_OBJECT_BLOB) continue;
            auto blob = made<Held<git_blob, git_blob_free>>([&](auto out) { return git_blob_lookup(out, repo, git_tree_entry_id(file)); });
            files += (files.size() > 1 ? "," : "") + asJson(git_tree_entry_name(file)) + ":";
            quote(files, {(const char*)git_blob_rawcontent(blob.get()), (size_t)git_blob_rawsize(blob.get())});
        }
        files += "}";
    }
    return "{\"files\":" + files + ",\"others\":[" + others + "]}";
}

std::string commit(git_repository* repo, const Json& request) {
    std::string_view parentHex;
    bool first = request["parent"].get(parentHex) != simdjson::SUCCESS;
    Commit parent;
    Tree before;
    if (!first) {
        auto id = number(std::string(parentHex));
        parent = made<Commit>([&](auto out) { return git_commit_lookup(out, repo, &id); });
        before = rootOf(repo, id);
    }
    auto ours = made<Builder>([&](auto out) { return git_treebuilder_new(out, repo, nullptr); });
    simdjson::dom::object files;
    if (request["files"].get(files) != simdjson::SUCCESS) throw std::runtime_error("no files in the request");
    for (auto [name, value] : files) {
        std::string_view text(value);
        git_oid blob;
        check(git_blob_create_from_buffer(&blob, repo, text.data(), text.size()));
        check(git_treebuilder_insert(nullptr, ours.get(), std::string(name).c_str(), &blob, GIT_FILEMODE_BLOB));
    }
    git_oid folder, rootId, id;
    check(git_treebuilder_write(&folder, ours.get()));
    auto all = made<Builder>([&](auto out) { return git_treebuilder_new(out, repo, before.get()); });
    check(git_treebuilder_insert(nullptr, all.get(), OURS, &folder, GIT_FILEMODE_TREE));
    check(git_treebuilder_write(&rootId, all.get()));
    if (before && git_oid_equal(&rootId, git_tree_id(before.get()))) return "{\"commit\":" + asJson(parentHex) + "}";
    auto root = made<Tree>([&](auto out) { return git_tree_lookup(out, repo, &rootId); });
    auto who = made<Held<git_signature, git_signature_free>>([](auto out) { return git_signature_now(out, "Fort Mox", "fort-mox@localhost"); });
    const git_commit* parents[] = {parent.get()};
    check(git_commit_create(&id, repo, nullptr, who.get(), who.get(), nullptr, words(request, "message").c_str(), root.get(), first ? 0 : 1, parents));
    return "{\"commit\":" + asJson(git_oid_tostr_s(&id)) + "}";
}

std::string holds(git_repository* repo, const Json& request) {
    auto head = number(words(request, "head")), one = number(words(request, "commit"));
    bool there = git_oid_equal(&head, &one) || git_graph_descendant_of(repo, &head, &one) == 1;
    return there ? R"({"holds":true})" : R"({"holds":false})";
}

}  // namespace

SshKey SshKey::make() {
    Held<EVP_PKEY, EVP_PKEY_free> key(EVP_PKEY_Q_keygen(nullptr, nullptr, "ED25519"));
    unsigned char half[32];
    size_t size = sizeof half;
    Held<BIO, BIO_free_all> text(BIO_new(BIO_s_mem()));
    if (!key || !text || !EVP_PKEY_get_raw_public_key(key.get(), half, &size) || !PEM_write_bio_PKCS8PrivateKey(text.get(), key.get(), nullptr, nullptr, 0, nullptr, nullptr))
        throw std::runtime_error("The phone couldn't make a key.");
    char* pem = nullptr;
    long length = BIO_get_mem_data(text.get(), &pem);
    // the name of the kind and the public half, each with its length in front
    std::string kind = "ssh-ed25519", blob = std::string("\0\0\0\x0b", 4) + kind + std::string("\0\0\0\x20", 4) + std::string((char*)half, size);
    std::string coded(4 * ((blob.size() + 2) / 3) + 1, '\0');
    coded.resize(EVP_EncodeBlock((unsigned char*)coded.data(), (const unsigned char*)blob.data(), (int)blob.size()));
    return {std::string(pem, length), kind + " " + coded + " fort-mox"};
}

Remote::Remote(const std::string& folder) : folder(folder) {
    git_libgit2_init();
    git_libgit2_opts(GIT_OPT_SET_SERVER_CONNECT_TIMEOUT, 15'000);
    git_libgit2_opts(GIT_OPT_SET_SERVER_TIMEOUT, 30'000);
}

Remote::~Remote() {
    git_repository_free(repo);
    git_libgit2_shutdown();
}

std::string Remote::ask(const std::string& request, const std::string& secret) {
    simdjson::dom::parser parser;
    Json asked;
    if (parser.parse(request).get(asked) != simdjson::SUCCESS) throw std::runtime_error("the request isn't JSON");
    auto what = words(asked, "do");
    if (!repo || !std::filesystem::exists(folder + "/HEAD")) {
        git_repository_free(repo);
        repo = nullptr;
        if (git_repository_open_bare(&repo, folder.c_str()) < 0) {
            std::filesystem::remove_all(folder);
            check(git_repository_init(&repo, folder.c_str(), true));
        }
    }
    if (what == "fetch") return fetch(repo, asked, secret);
    if (what == "read") return read(repo, asked);
    if (what == "commit") return commit(repo, asked);
    if (what == "push") return push(repo, asked, secret);
    if (what == "holds") return holds(repo, asked);
    throw std::runtime_error("git can't " + what);
}
