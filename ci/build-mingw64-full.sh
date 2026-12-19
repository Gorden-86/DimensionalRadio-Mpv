#!/usr/bin/env bash
#
# Static mpv and libmpv builds on top of the FFmpeg-Builds container images
# (ghcr.io/btbn/ffmpeg-builds/<target>-<variant>, see
# https://github.com/BtbN/FFmpeg-Builds). The image ships the cross toolchain,
# a matching /cross.meson and every FFmpeg dependency as static library in
# $FFBUILD_PREFIX, so only FFmpeg itself and the things FFmpeg does not need
# are built here. Run it from the mpv source tree inside the container:
#
#   docker run --rm -v "$PWD:/mpv" -w /mpv \
#       ghcr.io/btbn/ffmpeg-builds/win64-gpl:latest ./ci/build-mingw64-full.sh
#
# The mpv binaries end up in artifact/, the libmpv package in artifact-libmpv/.
# This fork builds libmpv only (cplayer=false), so only artifact-libmpv/ is produced.
set -euo pipefail

: "${FFBUILD_PREFIX:?not running in a FFmpeg-Builds image}"
: "${VARIANT:?not running in a FFmpeg-Builds image}"

. ./ci/build-common.sh

# The dependency headers are not ours to fix, keep --werror to mpv's own code.
CFLAGS="${CFLAGS/-I${FFBUILD_PREFIX}\/include/-isystem${FFBUILD_PREFIX}/include}"
CXXFLAGS="${CXXFLAGS/-I${FFBUILD_PREFIX}\/include/-isystem${FFBUILD_PREFIX}/include}"

gpl=false
[[ $VARIANT == gpl* ]] && gpl=true

gitclone="git clone --depth=1 --recursive --shallow-submodules"
group() { echo "::group::$1"; }
endgroup() { echo "::endgroup::"; }

group "Building FFmpeg"
$gitclone https://github.com/FFmpeg/FFmpeg.git ffmpeg
pushd ffmpeg
./configure --prefix="$FFBUILD_PREFIX" --pkg-config-flags="--static" \
            $FFBUILD_TARGET_FLAGS $FF_CONFIGURE \
            --extra-cflags="$FF_CFLAGS" --extra-cxxflags="$FF_CXXFLAGS" \
            --extra-libs="$FF_LIBS" --extra-ldflags="$FF_LDFLAGS" \
            --extra-ldexeflags="$FF_LDEXEFLAGS" \
            --cc="$CC" --cxx="$CXX" --ar="$AR" --ranlib="$RANLIB" --nm="$NM" \
            --enable-static --disable-shared --disable-{doc,programs} \
            --disable-{librav1e,librsvg,openal} || { cat ffbuild/config.log; exit 1; }
make -j"$(nproc)"
make install
popd
endgroup

group "Building libsixel"
$gitclone https://github.com/saitoha/libsixel.git
pushd libsixel
./configure --prefix="$FFBUILD_PREFIX" --host="$FFBUILD_TOOLCHAIN" --disable-shared \
            --disable-{img2sixel,sixel2png,python} --without-{jpeg,libcurl,png}
make -j"$(nproc)"
make install
popd
endgroup

group "Building uchardet"
$gitclone -b v0.0.8 https://gitlab.freedesktop.org/uchardet/uchardet.git
mkdir -p uchardet/build
pushd uchardet/build
cmake -GNinja -DCMAKE_TOOLCHAIN_FILE="$FFBUILD_CMAKE_TOOLCHAIN" \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$FFBUILD_PREFIX" \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DBUILD_SHARED_LIBS=OFF -DBUILD_BINARY=OFF ..
ninja install
popd
endgroup

group "Building mpv"
mpv_args=(
    --cross-file /cross.meson $common_args
    --buildtype=release
    --prefer-static
    --default-library=shared
    # With --prefer-static meson searches for libiconv only in the compiler's
    # own directories, so pass it in the link args.
    # https://github.com/mesonbuild/meson/issues/10172
    -Dc_link_args="$FF_LIBS -L$FFBUILD_PREFIX/lib -liconv"
    -Dcpp_link_args="$FF_LIBS -L$FFBUILD_PREFIX/lib -liconv"
    -Dgpl=$gpl
    -Dcplayer=false
    -Dlua=disabled
    -Djavascript=disabled
    -Dsubrandr=disabled
    -D{cdda,libarchive,libbluray,dvda,dvdnav,libavdevice,cuda-hwaccel,cuda-interop,d3d9-hwaccel,win32-smtc}=disabled
    -D{amf,d3d11,iconv,lcms2,libcurl}=enabled
    -D{shaderc,sixel,spirv-cross,uchardet,vapoursynth,vulkan}=enabled
    -Dzimg=enabled
)
meson setup build "${mpv_args[@]}"
meson compile -C build
endgroup

group "Packaging"
license=LICENSE.LGPL
if $gpl; then
    license=LICENSE.GPL
fi
mkdir -p artifact-libmpv/include/mpv
cp -p build/libmpv*.dll build/libmpv*.dll.a "$license" artifact-libmpv/
cp -p include/mpv/*.h artifact-libmpv/include/mpv/
"${FFBUILD_CROSS_PREFIX}strip" artifact-libmpv/libmpv*.dll
ls -l artifact-libmpv
endgroup
