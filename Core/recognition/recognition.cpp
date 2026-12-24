#include "recognition.h"

#include "models.h"
#include "picture_check.h"
#include "text.h"
#include "version.h"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>
#include <list>
#include <set>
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
constexpr double CLEARLY = 1.5;          // times `sure`: no need to check the rest
const cv::Size TITLE_CARD(976, 1360);    // the card flattened large enough to read its title
constexpr int TITLE_HEIGHT = 224;
constexpr size_t PRINTINGS_PER_NAME = 40, KEPT_REFERENCES = 400;

using Clock = cv::TickMeter;

Guide grow(const Guide& g, double by) { return {g.x - g.w * by, g.y - g.h * by, g.w * (1 + 2 * by), g.h * (1 + 2 * by)}; }

cv::Rect pixels(const cv::Mat& photo, const Guide& g) {
    int x0 = std::clamp(cvRound(g.x * photo.cols), 0, photo.cols - 1), y0 = std::clamp(cvRound(g.y * photo.rows), 0, photo.rows - 1);
    int x1 = std::clamp(cvRound((g.x + g.w) * photo.cols), x0 + 1, photo.cols), y1 = std::clamp(cvRound((g.y + g.h) * photo.rows), y0 + 1, photo.rows);
    return {x0, y0, x1 - x0, y1 - y0};
}

std::vector<cv::Point2f> scaled(const std::vector<cv::Point2f>& corners, float by) {
    auto middle = (corners[0] + corners[1] + corners[2] + corners[3]) / 4;
    std::vector<cv::Point2f> out;
    for (auto& c : corners) out.push_back(middle + (c - middle) * by);
    return out;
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
    std::list<std::pair<std::string, Details>> references;  // most recently used first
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

    const Details* reference(const std::string& key) {
        if (auto it = kept.find(key); it != kept.end()) {
            references.splice(references.begin(), references, it->second);
            return &references.front().second;
        }
        cv::Mat picture = cards.picture(key);
        if (picture.empty()) return nullptr;
        references.emplace_front(key, referenceDetails(picture, set.referencePoints));
        kept[key] = references.begin();
        if (references.size() > KEPT_REFERENCES) kept.erase(references.back().first), references.pop_back();
        return &references.front().second;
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
    auto found = findCorners(impl->cornerModel, photo);
    return {found.score, found.score >= CARD_SCORE ? sortCorners(found.points) : std::vector<cv::Point2f>{}};
}

size_t Recognizer::knownPictures() const { return impl->index.size(); }

std::vector<float> Recognizer::fingerprint(const cv::Mat& picture) { return fingerprints(impl->fingerprintModel, {picture})[0]; }

void Recognizer::hide(std::function<bool(const std::string&)> hides) {
    impl->hides = std::move(hides);
    impl->hidden.assign(impl->index.size(), 0);
    for (size_t i = 0; i < impl->index.size(); i++) impl->hidden[i] = impl->isHidden(impl->index.key(i));
}

void Recognizer::prepare(const cv::Mat& photo, const std::vector<cv::Point2f>& corners) {
    if (corners.size() != 4) return;
    std::vector<std::string> likely;
    for (auto& hit : impl->index.nearest(fingerprint(flatten(photo, {320, 448}, corners)), PER_CROP, impl->hidden))
        if (auto& key = impl->index.key(hit.row); impl->card(key)) likely.push_back(key);
    impl->cards.soon(likely);
}

Result Recognizer::recognize(const cv::Mat& fullPhoto, const Guide& guide, const Outline* known) {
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

    // 2. which cards look like it?
    std::vector<std::string> shortlist;
    std::map<std::string, float> similarity;
    timed("fingerprint", [&] {
        std::vector<cv::Mat> crops{photo(pixels(photo, guide))};
        if (set.pcCrops) crops.push_back(photo(pixels(photo, grow(guide, .1))));
        if (!r.outline.empty())
            for (float by : set.pcCrops ? std::vector<float>{1} : std::vector<float>{1, 1.04f, .96f})
                crops.push_back(flatten(photo, {320, 448}, scaled(r.outline, by)));
        r.fingerprints = fingerprints(my.fingerprintModel, crops);
    });
    timed("search", [&] {
        for (auto& f : r.fingerprints)
            for (auto& hit : my.index.nearest(f, PER_CROP, my.hidden)) {
                auto& key = my.index.key(hit.row);
                if (!my.card(key)) continue;
                auto [it, fresh] = similarity.emplace(key, hit.similarity);
                if (fresh) shortlist.push_back(key);
                else it->second = std::max(it->second, hit.similarity);
            }
        std::stable_sort(shortlist.begin(), shortlist.end(), [&](auto& a, auto& b) { return similarity[a] > similarity[b]; });
    });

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
    auto check = [&](const std::string& key) {
        if (!done.insert(key).second) return;
        const Details* reference = nullptr;
        timed("card picture", [&] { reference = my.reference(key); });
        timed("check", [&] {
            PhotoArea::Match best;
            if (reference) {
                if (set.guided && !r.outline.empty()) best = area->matchNear(*reference, r.outline);
                if (!set.guided || best.inliers < set.sure)
                    if (auto m = area->match(*reference); m.inliers > best.inliers) best = m;
            }
            auto s = similarity.find(key);
            r.checked.push_back({key, best.inliers, s == similarity.end() ? 0 : s->second, best.corners});
        });
    };
    int most = 0;
    for (auto& key : shortlist) {
        check(key);
        most = std::max(most, r.checked.back().inliers);
        if (set.stopEarly && most >= CLEARLY * set.sure &&
            std::any_of(r.checked.begin(), r.checked.end(), [&](auto& c) { return !my.sameCard(c.key, r.checked[0].key); }))
            break;
    }
    my.decide(r);

    // 4. what does it say?
    bool read = false;
    auto readNames = [&] {
        if (read) return;
        read = true;
        timed("text", [&] { r.names = my.names.match(my.text.read(photo(pixels(photo, grow(guide, .1))))); });
    };
    if (r.verdict != Verdict::Sure) {
        for (auto& key : shortlist) check(key);
        readNames();
        std::vector<std::string> named;
        for (auto& n : r.names)
            for (auto* c : my.cards.named(n.name, PRINTINGS_PER_NAME)) {
                if (!my.isHidden(c->id)) named.push_back(c->id);
                if (c->hasBack && !my.isHidden(backOf(c->id))) named.push_back(backOf(c->id));
            }
        my.cards.soon(named);
        for (auto& key : named) check(key);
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
        for (auto& key : alike) check(key);
        my.decide(r);
    }
    if (set.nameMustAgree && r.verdict == Verdict::Sure) {
        // a card too new for the index can be mistaken for a lookalike; its printed name gives that away
        auto best = r.versions[0];
        bool agrees = my.wasRead(best.key, r.names, NAME_AGREES);
        if (!agrees && !read)
            timed("title", [&] {
                cv::Mat title = flatten(photo, TITLE_CARD, best.corners).rowRange(0, TITLE_HEIGHT);
                agrees = my.wasRead(best.key, my.names.match(my.text.read(title, TITLE_HEIGHT)), NAME_AGREES);
            });
        if (!agrees) readNames();
        bool other = std::any_of(r.names.begin(), r.names.end(), [&](auto& n) { return n.score >= NAME_READ; });
        r.nameDisagrees = other && !agrees && !my.wasRead(best.key, r.names, NAME_AGREES);
        if (r.nameDisagrees) r.verdict = Verdict::Maybe;
    }

    // 5. which version of the card?
    timed("version", [&] {
        if (set.versionRule) chooseVersion(r, photo, my.cards);
        else chooseByCollectorLine(r, photo, my.cards);
    });
    return r;
}

}  // namespace fortmox
