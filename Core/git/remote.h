// The repository your cloud backup is in, on any server that speaks git over SSH. What goes in it and when is decided by
// web/src/phone/cloud; here is only how it gets there.
#pragma once
#include <string>

struct git_repository;

/// A key pair as every SSH server takes it. The private half never leaves the phone.
struct SshKey {
    /// PEM, for `Remote::ask`.
    std::string secret;
    /// "ssh-ed25519 AAAA...", to add to the repository.
    std::string shown;

    static SshKey make();
};

class Remote {
public:
    /// Keeps a copy of the repository in `folder`. It may be deleted at any time: the next fetch makes it again.
    explicit Remote(const std::string& folder);
    ~Remote();
    Remote(const Remote&) = delete;

    /// JSON in, JSON out:
    /// {"do": "fetch", "url", "trusted": [fingerprints]}  -> {"head": commit or null, "branch"}, or a problem
    /// {"do": "read", "commit"}                           -> {"files": {name: text} or null, "others": [names]}; null: no such commit or backup
    /// {"do": "commit", "parent": commit or null, "files": {name: text}, "message"} -> {"commit"}, the parent itself when nothing changed
    /// {"do": "push", "url", "trusted", "commit", "branch"}  -> {}, or a problem
    /// {"do": "holds", "head", "commit"}                  -> {"holds": is commit in the history of head}
    /// A problem is {"problem": "stranger" | "refused" | "behind" | "unreachable" | "other", "said", "fingerprint" of a stranger}.
    std::string ask(const std::string& request, const std::string& secret);

private:
    std::string folder;
    git_repository* repo = nullptr;
};
