#include "card_watcher.h"

#include "recognition/picture_check.h"

#include <algorithm>
#include <numeric>

namespace {
constexpr double STILL = .02;            // of the card's width, between two pictures
// Two photos of one card are alike by .46 or more in 95 of 100 cases, photos of different cards by .43 or less in 99.
constexpr double SAME_CARD = .45;
constexpr int GONE = 2, CHANGED = 2;     // pictures in a row
constexpr double SMALLEST = .22;         // card width against the photo's: smaller ones can't be read well
constexpr double EDGE = .01;             // of the photo
}  // namespace

CardWatcher::See CardWatcher::look(const cv::Mat& photo, const std::vector<cv::Point2f>& corners) {
    again_ = false;
    if (corners.size() != 4) {
        before.clear();
        if (++empty >= GONE) armed = true, scanned.clear();
        return See::Nothing;
    }
    empty = 0;
    double width = cv::norm(corners[1] - corners[0]);
    if (width < SMALLEST * photo.cols) {
        before.clear();
        return See::TooFar;
    }
    // what lies beside the next card, such as those you had already, isn't scanned
    auto middle = (corners[0] + corners[1] + corners[2] + corners[3]) / 4;
    auto inside = [&](const cv::Point2f& p, double left, double top) { return p.x > left * photo.cols && p.x < (1 - left) * photo.cols && p.y > top * photo.rows && p.y < (1 - top) * photo.rows; };
    if (!inside(middle, .2, .27) || !std::all_of(corners.begin(), corners.end(), [&](auto& c) { return inside(c, EDGE, EDGE); })) {
        before.clear();
        return See::Aside;
    }

    double moved = 1;
    if (!before.empty()) {
        moved = 0;
        for (int i = 0; i < 4; i++) moved = std::max(moved, cv::norm(corners[i] - before[i]) / width);
    }
    before = corners;

    auto look = [&] { return fingerprint(fortmox::flatten(photo, {320, 448}, corners)); };
    if (!armed && !scanned.empty()) {
        auto now = look();
        double alike = std::inner_product(now.begin(), now.end(), scanned.begin(), 0.);
        different = alike < SAME_CARD ? different + 1 : 0;
        if (different >= CHANGED) armed = true;
        again_ = different == 0 && moved <= STILL;
    }
    if (moved > STILL) return armed ? See::Moving : See::SameCard;
    if (!armed) return See::SameCard;
    armed = false;
    different = 0;
    scanned = look();
    return See::Scan;
}
