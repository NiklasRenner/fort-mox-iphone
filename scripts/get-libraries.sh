#!/bin/bash
# Puts ONNX Runtime, OpenCV and simdjson in Frameworks/. OpenCV is built here: its own iOS download has no simulator version
# for Apple chips.
set -euo pipefail
cd "$(dirname "$0")/.."
ONNX=1.31.1 OPENCV=4.9.0 SIMDJSON=3.12.3
work=$(mktemp -d)
mkdir -p Frameworks

curl -fsSL --retry 5 --retry-delay 15 "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$ONNX/microsoft.ml.onnxruntime.$ONNX.nupkg" -o "$work/onnx.zip"
unzip -q "$work/onnx.zip" -d "$work/onnx"
unzip -q "$work/onnx/runtimes/ios/native/onnxruntime.xcframework.zip" -d Frameworks
rm -rf Frameworks/onnxruntime.xcframework/*maccatalyst
for i in 2 1 0; do
  id=$(/usr/libexec/PlistBuddy -c "Print :AvailableLibraries:$i:LibraryIdentifier" Frameworks/onnxruntime.xcframework/Info.plist)
  if [[ $id == *maccatalyst ]]; then /usr/libexec/PlistBuddy -c "Delete :AvailableLibraries:$i" Frameworks/onnxruntime.xcframework/Info.plist; fi
done
cp -R "$work/onnx/build/native/include" Frameworks/onnxruntime-headers

mkdir Frameworks/simdjson
for file in simdjson.h simdjson.cpp; do
  curl -fsSL --retry 5 --retry-delay 15 "https://raw.githubusercontent.com/simdjson/simdjson/v$SIMDJSON/singleheader/$file" -o "Frameworks/simdjson/$file"
done

git clone -q --depth 1 --branch "$OPENCV" https://github.com/opencv/opencv "$work/opencv"
for sdk in iphoneos iphonesimulator; do
  out="$PWD/Frameworks/opencv-$sdk"
  cmake -S "$work/opencv" -B "$work/$sdk" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_OSX_SYSROOT=$sdk -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
    -DCMAKE_INSTALL_PREFIX="$out" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_LIST=core,imgproc,features2d,flann,calib3d \
    -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_opencv_apps=OFF -DBUILD_ZLIB=OFF \
    -DWITH_IPP=OFF -DWITH_ITT=OFF -DWITH_OPENCL=OFF -DWITH_EIGEN=OFF -DWITH_LAPACK=OFF -DWITH_PROTOBUF=OFF -DWITH_CAROTENE=OFF
  ninja -C "$work/$sdk" install | tail -5
  mkdir -p "$out/all"
  find "$out" -name '*.a' -not -path '*/all/*' -print0 | xargs -0 libtool -static -o "$out/all/libopencv_all.a"
done
