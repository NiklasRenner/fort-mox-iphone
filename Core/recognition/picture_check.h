#pragma once
#include <opencv2/core.hpp>
#include <opencv2/features2d.hpp>
#include <opencv2/imgproc.hpp>
#include <mutex>
#include <vector>

namespace fortmox {

constexpr int CARD_W = 488, CARD_H = 680;

/// Distinctive details of a picture: where they are and what they look like.
struct Details {
    std::vector<cv::Point2f> points;
    cv::Mat looks;  // one row of 128 whole numbers (0..255, stored as floats) per point
};

/// The strongest `count` details, wherever they are.
Details findDetails(const cv::Mat& bgr, int count);
/// The details of a Scryfall picture. Fewer than the full 2500 are taken evenly from all over the card.
Details referenceDetails(const cv::Mat& picture, int count);

/// The card area of a photo, ready to compare with reference pictures.
class PhotoArea {
public:
    PhotoArea(const cv::Mat& photo, cv::Rect area, int side, int points);
    struct Match {
        int inliers = 0;
        std::vector<cv::Point2f> corners;  // in the whole photo
    };
    /// Looks everywhere in the area. Both may be asked from several threads.
    Match match(const Details& reference);
    /// Looks only near where each detail should be, given the card's corners in the photo (top left, clockwise).
    Match matchNear(const Details& reference, const std::vector<cv::Point2f>& corners);

private:
    Match fit(const std::vector<cv::Point2f>& from, const std::vector<cv::Point2f>& to) const;
    cv::Point2f offset;
    double scale;
    cv::Size size;
    Details details;
    cv::Ptr<cv::FlannBasedMatcher> matcher;
    std::once_flag ready;  // of the matcher
};

/// Could these four corners be a card? Stops an empty table from matching a plain land.
bool plausibleCard(const std::vector<cv::Point2f>& corners, cv::Size area);

cv::Mat flatten(const cv::Mat& photo, cv::Size size, const std::vector<cv::Point2f>& corners, int interpolation = cv::INTER_LINEAR,
                int border = cv::BORDER_CONSTANT);
cv::Mat shrink(const cv::Mat& m, int longest);
/// Top left, top right, bottom right, bottom left, by where they are in the photo.
std::vector<cv::Point2f> sortCorners(const std::vector<cv::Point2f>& corners);

}  // namespace fortmox
