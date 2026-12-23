#pragma once
#include "recognition.h"

namespace fortmox {

/// Which version of the card is it? Printings with the same art look alike to the picture check, so this looks at the
/// collector line, at the small symbol that cards from The List have, and at the spot where a promo has its stamp. The regular card is suggested unless a stamp is seen.
void chooseVersion(Result& result, const cv::Mat& photo, CardSource& cards);

/// The desktop app's older choice, by collector line only.
void chooseByCollectorLine(Result& result, const cv::Mat& photo, CardSource& cards);

}  // namespace fortmox
