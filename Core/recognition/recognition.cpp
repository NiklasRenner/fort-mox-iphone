#include "recognition.h"

#include "models.h"
#include "picture_check.h"
#include "text.h"
#include "version.h"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <list>
#include <mutex>
#include <set>
#include <thread>
#include <tuple>
#include <unordered_map>

namespace fortmox {

bool isBack(const std::string& key) { return key.size() > 8 && key[8] == '~'; }
std::string printingOf(const std::string& key) {
    std::string id = key;
    if (isBack(key)) id[8] = '-';
    return id;
}
std::string backOf(const std::string& id) {
    std::string key = id;
    key[8] = '~';
    return key;
}

namespace {

constexpr int LONGEST_PHOTO = 1920;
constexpr float CARD_SCORE = 1.5f;       // below this the corner model sees no card
constexpr size_t PER_CROP = 8;
constexpr double LEAD = 1.5;             // over the best different card
constexpr double NAME_READ = .9, NAME_AGREES = .8;
constexpr float ALIKE = .5f;              // 78 of 100 real photos look at least this much like a picture, upside-down ones hardly ever
constexpr double CLEARLY = 1.5;          // times `sure`: no need to check the rest
const cv::Size TITLE_CARD(976, 1360);    // the card flattened large enough to read its title
constexpr int TITLE_HEIGHT = 224;
constexpr int HARDLY = 12;                // so few details agree in pictures of different cards too
constexpr size_t CLOSEST = 10, OF_ONE_CARD = 4;
constexpr size_t PRINTINGS_PER_NAME = 40, KEPT_REFERENCES = 400;
constexpr size_t AT_ONCE = 3;             // pictures compared side by side

using Clock = cv::TickMeter;

Guide grow(const Guide& g, double by) { return {g.x - g.w * by, g.y - g.h * by, g.w * (1 + 2 * by), g.h * (1 + 2 * by)}; }

cv::Rect pixels(const cv::Mat& photo, const Guide& g) {
    int x0 = std::clamp(cvRound(g.x * photo.cols), 0, photo.cols - 1), y0 = std::clamp(cvRound(g.y * photo.rows), 0, photo.rows - 1);
    int x1 = std::clamp(cvRound((g.x + g.w) * photo.cols), x0 + 1, photo.cols), y1 = std::clamp(cvRound((g.y + g.h) * photo.rows), y0 + 1, photo.rows);
    return {x0, y0, x1 - x0, y1 - y0};
}

Guide aroundCard(const cv::Mat& photo, const std::vector<cv::Point2f>& corners) {
    auto box = cv::boundingRect(corners);
    return {(double)box.x / photo.cols, (double)box.y / photo.rows, (double)box.width / photo.cols, (double)box.height / photo.rows};
}

std::vector<cv::Point2f> scaled(const std::vector<cv::Point2f>& corners, float by) {
    auto middle = (corners[0] + corners[1] + corners[2] + corners[3]) / 4;
    std::vector<cv::Point2f> out;
    for (auto& c : corners) out.push_back(middle + (c - middle) * by);
    return out;
}

std::vector<cv::Point2f> turnedRound(const std::vector<cv::Point2f>& corners) { return {corners[2], corners[3], corners[0], corners[1]}; }

/// Runs work(0) to work(count - 1), some of them at the same time.
template <class Work> void sideBySide(size_t count, Work&& work) {
    std::atomic<size_t> next{0};
    auto some = [&] {
        for (size_t i; (i = next++) < count;) work(i);
    };
    std::vector<std::thread> helpers;
    for (size_t i = 1; i < std::min(count, AT_ONCE); i++) helpers.emplace_back(some);
    some();
    for (auto& h : helpers) h.join();
}

}  // namespace

struct Recognizer::Impl {
    CardSource& cards;
    Settings set;
    Model cornerModel, fingerprintModel;
    Index index;
    TextReader text;
    NameMatcher names;
    std::vector<char> hidden;
    using Reference = std::shared_ptr<const Details>;
    std::mutex keeping;                                       // of the two below
    std::list<std::pair<std::string, Reference>> references;  // most recently used first
    std::unordered_map<std::string, decltype(references)::iterator> kept;

    Impl(const Models& m, CardSource& cards, Settings settings, int threads)
        : cards(cards), set(settings), cornerModel(m.corners, threads), fingerprintModel(m.fingerprint, threads), index(m.index),
          text(m.textFinder, m.textReader, threads), names(cards.nameKeys()) {}

    const Card* card(const std::string& key) const { return cards.find(printingOf(key)); }

    bool sameCard(const std::string& a, const std::string& b) const {
        auto *x = card(a), *y = card(b);
        return x->oracle.empty() ? x->name == y->name : x->oracle == y->oracle;
    }

    bool isHidden(const std::string& key) const { return hides && hides(key); }
    std::function<bool(const std::string&)> hides;

    /// The details of a card's picture; null when it can't be had. From several threads, each with another key.
    Reference reference(const std::string& key) {
        {
            std::lock_guard lock(keeping);
            if (auto it = kept.find(key); it != kept.end()) {
                references.splice(references.begin(), references, it->second);
                return references.front().second;
            }
        }
        cv::Mat picture = cards.picture(key);
        if (picture.empty()) return nullptr;
        auto details = std::make_shared<const Details>(referenceDetails(picture, set.referencePoints));
        std::lock_guard lock(keeping);
        references.emplace_front(key, details);
        kept[key] = references.begin();
        if (references.size() > KEPT_REFERENCES) kept.erase(references.back().first), references.pop_back();
        return details;
    }

    bool leads(const Candidate& best, const std::vector<Candidate>& others) const {
        int next = 0;
        for (auto& o : others) next = std::max(next, o.inliers);
        return best.inliers >= LEAD * next;
    }

    void verdict(Result& r, int least) const {
        r.verdict = Verdict::None;
        r.versions.clear(), r.others.clear();
        auto& all = r.checked;
        if (all.empty() || all[0].inliers < least) return;
        const auto best = all[0];
        r.versions.push_back(best);
        std::set<std::string> seen{printingOf(best.key)};
        for (size_t i = 1; i < all.size(); i++) {
            if (!seen.insert(printingOf(all[i].key)).second) continue;
            bool same = sameCard(all[i].key, best.key);
            if (same && all[i].inliers >= set.sameArt * best.inliers) r.versions.push_back(all[i]);
            else if (!same && all[i].inliers > 0) r.others.push_back(all[i]);
        }
        r.verdict = best.inliers >= set.sure && leads(best, r.others) ? Verdict::Sure : Verdict::Maybe;
    }

    bool wasRead(const std::string& key, const std::vector<ReadName>& read, double least) const {
        auto* c = card(key);
        return std::any_of(read.begin(), read.end(), [&](auto& n) { return n.score >= least && (n.name == c->name || n.name == c->flavorName); });
    }

    /// First the cards whose name was read, then those that share details with the photo. Looking alike says too little:
    /// measured on 80 spoiled photos, the right card was among those 3 times in 500.
    std::vector<std::string> closest(const Result& r) const {
        auto read = [&](const Candidate& c) { return wasRead(c.key, r.names, NAME_AGREES); };
        std::vector<Candidate> likely;
        std::copy_if(r.checked.begin(), r.checked.end(), std::back_inserter(likely), [&](auto& c) { return c.inliers >= HARDLY || read(c); });
        std::stable_sort(likely.begin(), likely.end(), [&](auto& a, auto& b) {
            return std::make_tuple(read(a), a.inliers, a.similarity) > std::make_tuple(read(b), b.inliers, b.similarity);
        });
        std::vector<std::string> out;
        for (auto& c : likely) {
            auto id = printingOf(c.key);
            if (out.size() == CLOSEST) break;
            if (std::find(out.begin(), out.end(), id) != out.end()) continue;
            if ((size_t)std::count_if(out.begin(), out.end(), [&](auto& o) { return sameCard(o, id); }) < OF_ONE_CARD) out.push_back(id);
        }
        return out;
    }

    void decide(Result& r) const {
        std::stable_sort(r.checked.begin(), r.checked.end(),
                         [](auto& a, auto& b) { return a.inliers != b.inliers ? a.inliers > b.inliers : a.similarity > b.similarity; });
        verdict(r, set.maybe);
        if (r.names.empty()) return;
        if (r.verdict == Verdict::Maybe) {
            if (wasRead(r.versions[0].key, r.names, NAME_READ) && leads(r.versions[0], r.others)) r.verdict = Verdict::Sure;
        } else if (r.verdict == Verdict::None) {
            verdict(r, set.readMaybe);
            if (!r.versions.empty() && wasRead(r.versions[0].key, r.names, NAME_READ) && leads(r.versions[0], r.others)) r.verdict = Verdict::Maybe;
            else r.verdict = Verdict::None, r.versions.clear();
        }
    }
};

Recognizer::Recognizer(const Models& models, CardSource& cards, Settings settings, int threads)
    : impl(std::make_unique<Impl>(models, cards, settings, threads)) {}
Recognizer::~Recognizer() = default;

Outline Recognizer::findCard(const cv::Mat& photo) {
    // the model only knows a card that is large: one that is further away is large in the middle of the photo
    const cv::Rect whole({}, photo.size()), middle = pixels(photo, {.2, .19, .6, .6});
    Outline best;
    for (auto& part : {whole, middle}) {
        auto found = findCorners(impl->cornerModel, photo(part));
        best.score = std::max(best.score, found.score);
        if (found.score < CARD_SCORE) continue;
        for (auto& p : found.points) p += cv::Point2f(part.tl());
        return {found.score, sortCorners(found.points)};
    }
    return best;
}

size_t Recognizer::knownPictures() const { return impl->index.size(); }

std::vector<float> Recognizer::fingerprint(const cv::Mat& picture) { return fingerprints(impl->fingerprintModel, {picture})[0]; }

void Recognizer::hide(std::function<bool(const std::string&)> hides) {
    impl->hides = std::move(hides);
    impl->hidden.assign(impl->index.size(), 0);
    for (size_t i = 0; i < impl->index.size(); i++) impl->hidden[i] = impl->isHidden(impl->index.key(i));
}

Result Recognizer::recognize(const cv::Mat& fullPhoto, const Guide& usual, const Outline* known) {
    auto& my = *impl;
    auto& set = my.set;
    Result r;
    auto timed = [&](const char* step, auto&& work) {
        Clock t;
        t.start();
        work();
        t.stop();
        r.millis[step] += t.getTimeMilli();
    };
    cv::Mat photo = shrink(fullPhoto, LONGEST_PHOTO);

    // 1. where is the card?
    timed("corners", [&] {
        auto found = known ? *known : findCard(photo);
        if (known)
            for (auto& c : found.corners) c *= (float)photo.cols / fullPhoto.cols;
        r.cornerScore = found.score;
        r.outline = found.corners;
    });

    const Guide guide = r.outline.empty() ? usual : aroundCard(photo, r.outline);

    // 2. which cards look like it?
    std::vector<std::string> shortlist;
    std::map<std::string, float> similarity;
    /// Adds what looks like these pictures, and says how much the likest does.
    auto search = [&](const std::vector<cv::Mat>& crops) {
        std::vector<std::vector<float>> found;
        float likest = 0;
        timed("fingerprint", [&] { found = fingerprints(my.fingerprintModel, crops); });
        timed("search", [&] {
            for (auto& f : found)
                for (auto& hit : my.index.nearest(f, PER_CROP, my.hidden)) {
                    auto& key = my.index.key(hit.row);
                    if (!my.card(key)) continue;
                    auto [it, fresh] = similarity.emplace(key, hit.similarity);
                    if (fresh) shortlist.push_back(key);
                    else it->second = std::max(it->second, hit.similarity);
                    likest = std::max(likest, hit.similarity);
                }
        });
        r.fingerprints.insert(r.fingerprints.end(), found.begin(), found.end());
        return likest;
    };
    auto flat = [&](const std::vector<cv::Point2f>& corners, float by) { return flatten(photo, {320, 448}, scaled(corners, by)); };

    std::vector<cv::Mat> crops{photo(pixels(photo, guide))};
    if (set.pcCrops) crops.push_back(photo(pixels(photo, grow(guide, .1))));
    if (!r.outline.empty())
        for (float by : set.pcCrops ? std::vector<float>{1} : std::vector<float>{1, 1.04f, .96f}) crops.push_back(flat(r.outline, by));
    float likest = search(crops);

    bool upsideDown = false;
    auto turnRound = [&] { r.outline = turnedRound(r.outline), upsideDown = !upsideDown; };
    if (set.bothWaysUp && !r.outline.empty() && likest < ALIKE && search({flat(turnedRound(r.outline), 1)}) > likest) {
        turnRound();
        search({flat(r.outline, 1.04f), flat(r.outline, .96f)});
    }
    std::stable_sort(shortlist.begin(), shortlist.end(), [&](auto& a, auto& b) { return similarity[a] > similarity[b]; });

    my.cards.soon(shortlist);

    // 3. is it really that picture?
    Guide around = grow(guide, .25);
    for (auto& c : r.outline) {
        double x = c.x / photo.cols, y = c.y / photo.rows, right = around.x + around.w, bottom = around.y + around.h;
        around.x = std::min(around.x, x - .03), around.y = std::min(around.y, y - .03);
        around.w = std::max(right, x + .03) - around.x, around.h = std::max(bottom, y + .03) - around.y;
    }
    std::unique_ptr<PhotoArea> area;
    timed("photo details", [&] { area = std::make_unique<PhotoArea>(photo, pixels(photo, around), set.photoSide, set.photoPoints); });
    std::set<std::string> done;
    /// Compares the photo with these pictures, in their order, until `enough` says so.
    auto check = [&](const std::vector<std::string>& keys, const std::function<bool()>& enough = {}) {
        std::vector<std::string> todo;
        std::set<std::string> seen = done;
        for (auto& key : keys)
            if (seen.insert(key).second) todo.push_back(key);
        for (size_t from = 0, count; from < todo.size(); from += count) {
            count = enough ? std::min(AT_ONCE, todo.size() - from) : todo.size() - from;
            std::vector<Candidate> found(count);
            timed("compare", [&] {
                sideBySide(count, [&](size_t i) {
                    auto& key = todo[from + i];
                    PhotoArea::Match best;
                    if (auto reference = my.reference(key)) {
                        if (set.guided && !r.outline.empty()) best = area->matchNear(*reference, r.outline);
                        if (!set.guided || best.inliers < set.sure)
                            if (auto m = area->match(*reference); m.inliers > best.inliers) best = m;
                    }
                    auto s = similarity.find(key);
                    found[i] = {key, best.inliers, s == similarity.end() ? 0 : s->second, best.corners};
                });
            });
            for (auto& f : found) {
                done.insert(f.key);
                r.checked.push_back(std::move(f));
                if (enough && enough()) return;
            }
        }
    };
    int most = 0;
    check(shortlist, [&] {
        most = std::max(most, r.checked.back().inliers);
        return set.stopEarly && most >= CLEARLY * set.sure &&
               std::any_of(r.checked.begin(), r.checked.end(), [&](auto& c) { return !my.sameCard(c.key, r.checked[0].key); });
    });
    my.decide(r);

    // 4. what does it say?
    bool read = false;
    auto readNames = [&] {
        if (read) return;
        read = true;
        timed("text", [&] {
            cv::Mat card = photo(pixels(photo, grow(guide, .1)));
            if (upsideDown) cv::rotate(card, card, cv::ROTATE_180);
            r.names = my.names.match(my.text.read(card));
        });
    };
    auto readTitle = [&](const std::vector<cv::Point2f>& corners) {
        std::vector<ReadName> names;
        timed("title", [&] { names = my.names.match(my.text.read(flatten(photo, TITLE_CARD, corners).rowRange(0, TITLE_HEIGHT), TITLE_HEIGHT)); });
        return names;
    };
    if (r.verdict != Verdict::Sure) {
        check(shortlist);
        // the title alone is read much quicker than everything on the card
        if (!set.pcCrops && !r.outline.empty()) {
            auto wellRead = [](auto& names) { return std::any_of(names.begin(), names.end(), [](auto& n) { return n.score >= NAME_READ; }); };
            auto names = readTitle(r.outline);
            if (set.bothWaysUp && !wellRead(names)) {
                names = readTitle(turnedRound(r.outline));
                if (wellRead(names)) turnRound();
            }
            if (wellRead(names)) r.names = names, read = true;
        }
        readNames();
        std::vector<std::string> named;
        for (auto& n : r.names)
            for (auto* c : my.cards.named(n.name, PRINTINGS_PER_NAME)) {
                if (!my.isHidden(c->id)) named.push_back(c->id);
                if (c->hasBack && !my.isHidden(backOf(c->id))) named.push_back(backOf(c->id));
            }
        my.cards.soon(named);
        check(named);
        my.decide(r);
    }
    if (set.allSameArt && !r.versions.empty()) {
        auto best = r.versions[0].key;
        auto* c = my.card(best);
        auto& art = isBack(best) ? c->backArt : c->art;
        std::vector<std::string> alike;
        if (!art.empty())
            for (auto* p : my.cards.printings(c->oracle)) {
                if (p->art == art && !my.isHidden(p->id)) alike.push_back(p->id);
                if (p->hasBack && p->backArt == art && !my.isHidden(p->id)) alike.push_back(backOf(p->id));
            }
        my.cards.soon(alike);
        check(alike);
        my.decide(r);
    }
    if (set.nameMustAgree && r.verdict == Verdict::Sure) {
        // a card too new for the index can be mistaken for a lookalike; its printed name gives that away
        auto best = r.versions[0];
        bool agrees = my.wasRead(best.key, r.names, NAME_AGREES);
        if (!agrees && !read) agrees = my.wasRead(best.key, readTitle(best.corners), NAME_AGREES);
        if (!agrees) readNames();
        bool other = std::any_of(r.names.begin(), r.names.end(), [&](auto& n) { return n.score >= NAME_READ; });
        r.nameDisagrees = other && !agrees && !my.wasRead(best.key, r.names, NAME_AGREES);
        if (r.nameDisagrees) r.verdict = Verdict::Maybe;
    }

    if (r.verdict != Verdict::Sure) r.closest = my.closest(r);
    // the picture that matched knows best which way up the card lies
    if (set.bothWaysUp && !r.versions.empty() && !r.outline.empty()) {
        auto& top = r.versions[0].corners;
        if (!top.empty() && cv::norm(top[0] - r.outline[2]) < cv::norm(top[0] - r.outline[0])) turnRound();
    }

    // 5. which version of the card?
    timed("version", [&] {
        if (set.versionRule) chooseVersion(r, photo, my.cards);
        else chooseByCollectorLine(r, photo, my.cards);
    });
    return r;
}

}  // namespace fortmox
