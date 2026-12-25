#include "picture_check.h"

#include <opencv2/calib3d.hpp>
#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>
#include <map>
#include <numeric>

namespace fortmox {
namespace {

constexpr int ALL_POINTS = 2500, FEWEST = 8;
constexpr double TOLERANCE = 6;  // pixels a matched detail may be off
constexpr float ALIKE = .8f, ALIKE_NEAR = .85f, NEAR = 70;

struct Found {
    std::vector<cv::KeyPoint> points;
    cv::Mat looks;
};

Found detect(const cv::Mat& bgr, int count) {
    cv::Mat gray;
    cv::cvtColor(bgr, gray, cv::COLOR_BGR2GRAY);
    cv::createCLAHE(2.0, {8, 8})->apply(gray, gray);
    Found f;
    cv::SIFT::create(count)->detectAndCompute(gray, cv::noArray(), f.points, f.looks);
    return f;
}

Details take(const Found& f, const std::vector<int>& rows) {
    Details d;
    d.looks.create((int)rows.size(), 128, CV_32F);
    for (size_t i = 0; i < rows.size(); i++) {
        d.points.push_back(f.points[rows[i]].pt);
        f.looks.row(rows[i]).copyTo(d.looks.row((int)i));
    }
    return d;
}

std::vector<int> all(const Found& f) {
    std::vector<int> rows(f.points.size());
    std::iota(rows.begin(), rows.end(), 0);
    return rows;
}

}  // namespace

Details findDetails(const cv::Mat& bgr, int count) {
    auto f = detect(bgr, count);
    return take(f, all(f));
}

Details referenceDetails(const cv::Mat& picture, int count) {
    cv::Mat sized;
    cv::resize(picture, sized, {CARD_W, CARD_H}, 0, 0, cv::INTER_AREA);
    auto f = detect(sized, ALL_POINTS);
    auto rows = all(f);
    if (count >= (int)rows.size() || count >= ALL_POINTS) return take(f, rows);
    std::stable_sort(rows.begin(), rows.end(), [&](int a, int b) { return f.points[a].response > f.points[b].response; });
    // the best of each square first, then every square's second best, and so on
    std::map<int, int> inSquare;
    std::vector<int> round(rows.size());
    for (int r : rows) round[r] = inSquare[(int)(f.points[r].pt.x / 61) + 8 * (int)(f.points[r].pt.y / 62)]++;
    std::stable_sort(rows.begin(), rows.end(), [&](int a, int b) { return round[a] < round[b]; });
    rows.resize(count);
    return take(f, rows);
}

cv::Mat shrink(const cv::Mat& m, int longest) {
    int side = std::max(m.cols, m.rows);
    if (side <= longest) return m;
    double s = (double)longest / side;
    cv::Mat out;
    cv::resize(m, out, {cvRound(m.cols * s), cvRound(m.rows * s)}, 0, 0, cv::INTER_AREA);
    return out;
}

cv::Mat flatten(const cv::Mat& photo, cv::Size size, const std::vector<cv::Point2f>& corners, int interpolation, int border) {
    std::vector<cv::Point2f> to{{0, 0}, {(float)size.width, 0}, {(float)size.width, (float)size.height}, {0, (float)size.height}};
    cv::Mat out;
    cv::warpPerspective(photo, out, cv::getPerspectiveTransform(corners, to), size, interpolation, border);
    return out;
}

std::vector<cv::Point2f> sortCorners(const std::vector<cv::Point2f>& c) {
    auto sum = [](auto& a, auto& b) { return a.x + a.y < b.x + b.y; };
    auto difference = [](auto& a, auto& b) { return a.y - a.x < b.y - b.x; };
    auto [topLeft, bottomRight] = std::minmax_element(c.begin(), c.end(), sum);
    auto [topRight, bottomLeft] = std::minmax_element(c.begin(), c.end(), difference);
    return {*topLeft, *topRight, *bottomRight, *bottomLeft};
}

bool plausibleCard(const std::vector<cv::Point2f>& q, cv::Size area) {
    double turn = 0, twice = 0, side[4];
    for (int i = 0; i < 4; i++) {
        cv::Point2d a = q[i], b = q[(i + 1) % 4], c = q[(i + 2) % 4];
        double cross = (b - a).cross(c - b);
        if (turn == 0) turn = cross;
        else if (cross * turn <= 0) return false;
        twice += a.cross(b);
        side[i] = cv::norm(b - a);
    }
    if (std::abs(twice) / 2 < .02 * area.width * area.height) return false;
    auto uneven = [](double a, double b) { return std::max(a, b) / std::max(1e-6, std::min(a, b)) > 2; };
    if (uneven(side[0], side[2]) || uneven(side[1], side[3])) return false;
    double shape = (side[0] + side[2]) / std::max(1e-9, side[1] + side[3]);
    return shape > .24 && shape < 2.16;
}

PhotoArea::PhotoArea(const cv::Mat& photo, cv::Rect area, int side, int points) : offset(area.tl()) {
    cv::Mat region = shrink(photo(area), side);
    size = region.size();
    scale = (double)area.width / region.cols;
    details = findDetails(region, points);
}

PhotoArea::Match PhotoArea::fit(const std::vector<cv::Point2f>& from, const std::vector<cv::Point2f>& to) const {
    if ((int)from.size() < FEWEST) return {};
    cv::Mat mask, h = cv::findHomography(from, to, cv::RANSAC, TOLERANCE, mask);
    if (h.empty()) return {};
    std::vector<cv::Point2f> corners{{0, 0}, {CARD_W, 0}, {CARD_W, CARD_H}, {0, CARD_H}};
    cv::perspectiveTransform(corners, corners, h);
    if (!plausibleCard(corners, size)) return {};
    for (auto& c : corners) c = cv::Point2f(c.x * scale + offset.x, c.y * scale + offset.y);
    return {cv::countNonZero(mask), corners};
}

PhotoArea::Match PhotoArea::match(const Details& reference) {
    if ((int)reference.points.size() < FEWEST || (int)details.points.size() < FEWEST) return {};
    std::call_once(ready, [&] {
        matcher = cv::makePtr<cv::FlannBasedMatcher>();
        matcher->add(std::vector<cv::Mat>{details.looks});
        matcher->train();
    });
    std::vector<std::vector<cv::DMatch>> pairs;
    matcher->knnMatch(reference.looks, pairs, 2);
    std::vector<cv::Point2f> from, to;
    for (auto& p : pairs) {
        if (p.size() < 2 || p[0].distance >= ALIKE * p[1].distance) continue;
        from.push_back(reference.points[p[0].queryIdx]);
        to.push_back(details.points[p[0].trainIdx]);
    }
    return fit(from, to);
}

PhotoArea::Match PhotoArea::matchNear(const Details& reference, const std::vector<cv::Point2f>& corners) {
    if (details.points.empty() || reference.points.empty()) return {};
    std::vector<cv::Point2f> here, flat{{0, 0}, {CARD_W, 0}, {CARD_W, CARD_H}, {0, CARD_H}}, onCard;
    for (auto& c : corners) here.emplace_back((c.x - offset.x) / scale, (c.y - offset.y) / scale);
    cv::perspectiveTransform(details.points, onCard, cv::getPerspectiveTransform(here, flat));
    // the photo's details on the card, from top to bottom, so only a band has to be looked at
    std::vector<int> rows;
    for (int i = 0; i < (int)onCard.size(); i++)
        if (onCard[i].x > -60 && onCard[i].x < 548 && onCard[i].y > -60 && onCard[i].y < 740) rows.push_back(i);
    if ((int)rows.size() < FEWEST) return {};
    std::sort(rows.begin(), rows.end(), [&](int a, int b) { return onCard[a].y < onCard[b].y; });
    cv::Mat photoBytes, cardBytes;
    details.looks.convertTo(photoBytes, CV_8U);
    reference.looks.convertTo(cardBytes, CV_8U);

    std::vector<cv::Point2f> from, to;
    for (int r = 0; r < (int)reference.points.size(); r++) {
        auto at = reference.points[r];
        const uchar* look = cardBytes.ptr(r);
        int best = INT_MAX, second = INT_MAX, row = -1;
        auto it = std::lower_bound(rows.begin(), rows.end(), at.y - NEAR, [&](int i, float y) { return onCard[i].y < y; });
        for (; it != rows.end() && onCard[*it].y <= at.y + NEAR; ++it) {
            if (std::abs(onCard[*it].x - at.x) > NEAR) continue;
            const uchar* other = photoBytes.ptr(*it);
            int d = 0;
            for (int i = 0; i < 128; i++) {
                int e = (int)look[i] - other[i];
                d += e * e;
            }
            if (d < best) second = best, best = d, row = *it;
            else if (d < second) second = d;
        }
        if (row >= 0 && std::sqrt((float)best) < ALIKE_NEAR * (second == INT_MAX ? 1e6f : std::sqrt((float)second))) {
            from.push_back(at);
            to.push_back(details.points[row]);
        }
    }
    return fit(from, to);
}

}  // namespace fortmox
