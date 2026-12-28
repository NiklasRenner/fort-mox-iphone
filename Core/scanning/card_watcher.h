// Decides when a camera picture is worth a full scan: a card lies still, whole and near enough, and it isn't the one just scanned.
#pragma once
#include "recognition/recognition.h"

class CardWatcher {
public:
    enum class See { Nothing, TooFar, Aside, Moving, SameCard, Scan };

    /// `fingerprint` gives the 256 numbers of a flattened card.
    using Fingerprint = std::function<std::vector<float>(const cv::Mat& card)>;
    explicit CardWatcher(Fingerprint fingerprint) : fingerprint(std::move(fingerprint)) {}
    /// Call with every camera picture that was looked at. After `Scan` the card counts as scanned.
    See look(const cv::Mat& photo, const std::vector<cv::Point2f>& corners);
    /// Whether the last picture shows the scanned card again, lying still: a second look at it.
    bool sameAgain() const { return again_; }
    /// Scan the card that is there now once more, also when it hasn't left.
    void again() { armed = true; }

private:
    Fingerprint fingerprint;
    std::vector<cv::Point2f> before;
    std::vector<float> scanned;
    bool armed = true, again_ = false;
    int empty = 0, different = 0;
};
