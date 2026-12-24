#include "version.h"

#include "picture_check.h"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <numeric>
#include <optional>

namespace fortmox {
namespace {

const cv::Rect COLLECTOR_LINE(4, 622, 116, 40);
constexpr int LEEWAY = 8;
const cv::Rect LIST_SYMBOL(4, 630, 26, 36);
constexpr double CLEAR_LEAD = .03, CLEAR_DIFFERENCE = .15, BEATEN = .15, LEGIBLE = .75;
constexpr double NO_STAMP = .03, STAMP = .10, LIST = .3, NOT_LIST = .2, NO_SYMBOL = .95;
const cv::Rect STAMP_AREA(30, 200, 428, 200);
constexpr int STAMP_SIDE = 56, EDGE = 12;

cv::Mat sized(const cv::Mat& picture) {
    cv::Mat out;
    cv::resize(picture, out, {CARD_W, CARD_H}, 0, 0, cv::INTER_AREA);
    return out;
}

/// Grey, minus its blurred self: keeps strokes, drops light and colour.
cv::Mat strokes(const cv::Mat& bgr) {
    cv::Mat gray, low;
    cv::cvtColor(bgr, gray, cv::COLOR_BGR2GRAY);
    gray.convertTo(gray, CV_32F);
    cv::GaussianBlur(gray, low, {0, 0}, 3);
    gray -= low;
    cv::GaussianBlur(gray, gray, {0, 0}, .8);
    return gray;
}

/// How alike the photo and each picture are in one part of the card, about -1..1. A missing picture gets -1.
std::vector<double> alike(const cv::Mat& photoStrokes, const std::vector<cv::Mat>& pictures, cv::Rect part) {
    cv::Rect around(part.x - LEEWAY, part.y - LEEWAY, part.width + 2 * LEEWAY, part.height + 2 * LEEWAY);
    cv::Mat search = photoStrokes(around & cv::Rect({0, 0}, photoStrokes.size()));
    std::vector<double> out;
    for (auto& p : pictures) {
        double best = -1;
        if (!p.empty()) {
            cv::Mat fit;
            cv::matchTemplate(search, strokes(sized(p))(part), fit, cv::TM_CCOEFF_NORMED);
            cv::minMaxLoc(fit, nullptr, &best);
        }
        out.push_back(best);
    }
    return out;
}

/// The photo's piece that fits this part of a picture best.
cv::Mat piece(const cv::Mat& photoStrokes, const cv::Mat& pictureStrokes, cv::Rect part) {
    cv::Rect around = cv::Rect(part.x - LEEWAY, part.y - LEEWAY, part.width + 2 * LEEWAY, part.height + 2 * LEEWAY) & cv::Rect({0, 0}, photoStrokes.size());
    cv::Mat fit;
    cv::Point at;
    cv::matchTemplate(photoStrokes(around), pictureStrokes(part), fit, cv::TM_CCOEFF_NORMED);
    cv::minMaxLoc(fit, nullptr, nullptr, nullptr, &at);
    return photoStrokes(cv::Rect(around.tl() + at, part.size()));
}

/// Like the correlation in alike(), but each spot counts as much as `weight` says.
double weighted(const cv::Mat& a, const cv::Mat& b, const cv::Mat& weight) {
    cv::Mat x = a - cv::mean(a.mul(weight))[0] / cv::mean(weight)[0], y = b - cv::mean(b.mul(weight))[0] / cv::mean(weight)[0], xw = x.mul(weight);
    return xw.dot(y) / std::sqrt(xw.dot(x) * y.mul(weight).dot(y) + 1e-9);
}

/// How much better the photo fits `a` than `b`, looking only where those two pictures differ. Two versions often share
/// all of the collector line but a few digits, which hardly count in the whole line. 0 when they don't differ.
double leadWhereDifferent(const cv::Mat& photoStrokes, const cv::Mat& a, const cv::Mat& b, cv::Rect part) {
    cv::Mat sa = strokes(sized(a)), sb = strokes(sized(b)), weight;
    cv::absdiff(sa(part), sb(part), weight);
    cv::GaussianBlur(weight, weight, {0, 0}, 2);
    double most = 0;
    cv::minMaxLoc(weight, nullptr, &most);
    if (most < 1) return 0;
    cv::threshold(weight, weight, most / 4, 0, cv::THRESH_TOZERO);
    double fitA = -1, fitB = -1;
    for (auto& p : {piece(photoStrokes, sa, part), piece(photoStrokes, sb, part)}) {
        fitA = std::max(fitA, weighted(p, sa(part), weight));
        fitB = std::max(fitB, weighted(p, sb(part), weight));
    }
    return fitA - fitB;
}

std::string keyLike(const std::string& key, const Card& card) { return isBack(key) && card.hasBack ? backOf(card.id) : card.id; }

/// The same card in The List for a regular card, and the other way round; empty when there is none.
std::string listTwin(const std::string& key, const CardSource& cards) {
    const Card* c = cards.find(printingOf(key));
    if (!c) return {};
    const Card* t = nullptr;
    if (c->set == "plst") {
        auto dash = c->number.find('-');
        if (dash == std::string::npos) return {};
        std::string set = c->number.substr(0, dash);
        for (char& l : set) l = (char)std::tolower((unsigned char)l);
        t = cards.find(set, c->number.substr(dash + 1));
    } else {
        std::string set = c->set;
        for (char& l : set) l = (char)std::toupper((unsigned char)l);
        t = cards.find("plst", set + "-" + c->number);
    }
    return t && t->oracle == c->oracle ? keyLike(key, *t) : std::string();
}

/// A card from The List differs from the regular one only by a small symbol in the corner. Puts the right one of the
/// two first; true when that is clear.
bool byListSymbol(std::vector<Candidate>& versions, const std::string& twin, const cv::Mat& photoStrokes, CardSource& cards) {
    Candidate first = versions[0], second = first;
    second.key = twin;
    versions.erase(std::remove_if(versions.begin(), versions.end(), [&](auto& v) { return v.key == twin; }), versions.end());
    versions.insert(versions.begin() + 1, second);
    if (photoStrokes.empty() || isBack(first.key)) return false;

    bool firstIsList = cards.find(printingOf(first.key))->set == "plst";
    cv::Mat list = cards.picture(firstIsList ? first.key : twin), plain = cards.picture(firstIsList ? twin : first.key);
    if (list.empty() || plain.empty()) return false;
    // some of Scryfall's pictures of List cards are the regular card's, without the symbol
    if (alike(strokes(sized(list)), {plain}, LIST_SYMBOL)[0] > NO_SYMBOL) return false;
    auto s = alike(photoStrokes, {list, plain}, LIST_SYMBOL);
    double lead = s[0] - s[1];
    if ((lead >= LIST) != firstIsList) std::swap(versions[0], versions[1]);
    return lead >= LIST || lead <= NOT_LIST;
}

/// Puts the version with the best collector line first and says whether it is clearly the best. When it isn't but the
/// line was legible, the clearly beaten versions are left out of `versions`. The runner-up may be the best one's twin in
/// The List, which the symbol tells apart.
bool byCollectorLine(std::vector<Candidate>& versions, const cv::Mat& photoStrokes, CardSource& cards, bool versionRule) {
    std::vector<cv::Mat> pictures;
    for (auto& v : versions) pictures.push_back(cards.picture(v.key));
    auto score = alike(photoStrokes, pictures, COLLECTOR_LINE);
    std::vector<size_t> order(versions.size());
    std::iota(order.begin(), order.end(), 0);
    std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) { return score[a] > score[b]; });
    const double most = score[order[0]];
    auto clearlyBefore = [&](size_t a, size_t b) {
        if (score[a] - score[b] >= CLEAR_LEAD) return true;
        return versionRule && !pictures[a].empty() && !pictures[b].empty() &&
               leadWhereDifferent(photoStrokes, pictures[a], pictures[b], COLLECTOR_LINE) >= CLEAR_DIFFERENCE;
    };
    if (versionRule)
        for (size_t i = 1; i < order.size() && most - score[order[i]] < CLEAR_LEAD; i++)
            if (!pictures[order[0]].empty() && !pictures[order[i]].empty() &&
                leadWhereDifferent(photoStrokes, pictures[order[i]], pictures[order[0]], COLLECTOR_LINE) >= CLEAR_DIFFERENCE)
                std::rotate(order.begin(), order.begin() + i, order.begin() + i + 1);
    std::string twin = versionRule ? listTwin(versions[order[0]].key, cards) : std::string();
    bool clear = true;
    for (size_t i = 1; i < order.size(); i++)
        if (versions[order[i]].key != twin && !clearlyBefore(order[0], order[i])) clear = false;
    std::vector<Candidate> sorted;
    for (size_t i : order)
        if (clear || !versionRule || most < LEGIBLE || most - score[i] < BEATEN) sorted.push_back(versions[i]);
    versions = std::move(sorted);
    return clear;
}

/// The regular card that a stamped promo is a copy of, or the card itself.
std::string regular(const std::string& key, const CardSource& cards) {
    const Card* c = cards.find(printingOf(key));
    if (!c || c->number.size() < 2) return key;
    char end = c->number.back();
    std::string number = c->number.substr(0, c->number.size() - 1);
    const Card* r = nullptr;
    if ((end == 'p' || end == 's') && c->set.size() > 1 && c->set[0] == 'p') r = cards.find(c->set.substr(1), number);
    else if (end == 'z') r = cards.find(c->set, number);
    return r && r->oracle == c->oracle ? keyLike(key, *r) : key;
}

std::vector<std::string> stampedCopies(const std::string& key, const CardSource& cards) {
    std::vector<std::string> out;
    const Card* c = cards.find(printingOf(key));
    if (!c) return out;
    for (const Card* s : {cards.find("p" + c->set, c->number + "p"), cards.find("p" + c->set, c->number + "s"), cards.find(c->set, c->number + "z")})
        if (s && s->oracle == c->oracle) out.push_back(keyLike(key, *s));
    return out;
}

/// The square around the place where the two pictures differ most.
cv::Rect stampSpot(const cv::Mat& regularPicture, const cv::Mat& stampedPicture) {
    cv::Mat difference, channel[3], most;
    cv::absdiff(sized(regularPicture), sized(stampedPicture), difference);
    cv::split(difference, channel);
    cv::max(channel[0], channel[1], most);
    cv::max(most, channel[2], most);
    cv::GaussianBlur(most, most, {0, 0}, 6);
    cv::Point at;
    cv::minMaxLoc(most(STAMP_AREA), nullptr, nullptr, nullptr, &at);
    return {std::clamp(at.x + STAMP_AREA.x - STAMP_SIDE / 2, EDGE, CARD_W - EDGE - STAMP_SIDE), at.y + STAMP_AREA.y - STAMP_SIDE / 2, STAMP_SIDE, STAMP_SIDE};
}

}  // namespace

void chooseByCollectorLine(Result& result, const cv::Mat& photo, CardSource& cards) {
    auto& versions = result.versions;
    if (versions.size() < 2) return;
    bool clear = false;
    if (!versions[0].corners.empty()) clear = byCollectorLine(versions, strokes(flatten(photo, {CARD_W, CARD_H}, versions[0].corners)), cards, false);
    result.askVersion = !clear;
}

void chooseVersion(Result& result, const cv::Mat& photo, CardSource& cards) {
    if (result.versions.empty()) return;
    std::vector<Candidate> versions;
    for (auto v : result.versions) {
        v.key = regular(v.key, cards);
        if (std::none_of(versions.begin(), versions.end(), [&](auto& o) { return o.key == v.key; })) versions.push_back(v);
    }
    cv::Mat photoStrokes;
    if (auto& corners = result.versions[0].corners; !corners.empty()) photoStrokes = strokes(flatten(photo, {CARD_W, CARD_H}, corners));

    bool lineClear = versions.size() == 1;
    if (!lineClear && !photoStrokes.empty()) lineClear = byCollectorLine(versions, photoStrokes, cards, true);
    if (auto twin = listTwin(versions[0].key, cards); !twin.empty()) lineClear = byListSymbol(versions, twin, photoStrokes, cards) && lineClear;

    const Candidate best = versions[0];
    auto copies = stampedCopies(best.key, cards);
    bool unsure = false;
    int seen = -1;
    double seenLead = 0;
    if (!copies.empty()) {
        // the stamp is on the front: a photo of the back says nothing about it
        cv::Mat plain = photoStrokes.empty() || isBack(best.key) ? cv::Mat() : cards.picture(best.key);
        for (size_t i = 0; i < copies.size(); i++) {
            cv::Mat stamped = plain.empty() ? cv::Mat() : cards.picture(copies[i]);
            if (stamped.empty()) {
                unsure = true;
                continue;
            }
            auto s = alike(photoStrokes, {plain, stamped}, stampSpot(plain, stamped));
            double lead = s[0] - s[1];
            if (lead < NO_STAMP) unsure = true;
            if (lead <= -STAMP && (seen < 0 || lead < seenLead)) seen = (int)i, seenLead = lead;
        }
    }
    if (unsure) {
        std::vector<Candidate> stamped;
        for (auto& key : copies) stamped.push_back({key, best.inliers, best.similarity, best.corners});
        if (seen >= 0) {
            versions.insert(versions.begin(), stamped[seen]);
            stamped.erase(stamped.begin() + seen);
            versions.insert(versions.begin() + 2, stamped.begin(), stamped.end());
        } else {
            versions.insert(versions.begin() + 1, stamped.begin(), stamped.end());
        }
    }
    result.versions = std::move(versions);
    result.askVersion = !lineClear || unsure;
}

}  // namespace fortmox
