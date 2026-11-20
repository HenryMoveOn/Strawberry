#!/bin/sh
# SPDX-License-Identifier: MIT
#
# Builds Galaxy 0.7 — the packaged Galaxy 0.6.4 payload together with the
# companion dylib that makes its "Open with PullOver X" reach the PullOver X
# installed on this device. apelin_project_build runs this; every path below is
# relative to the project or built from the variables Apelin sets, so nothing
# here depends on where the bootstrap lives.
#
# apelin/build.sh still builds the Strawberry radial menu: point
# apelin-project.json's external.script back at it to build that instead.
set -eu
: "${APELIN_PACKAGE_DIR:?run this through apelin_project_build}"
: "${APELIN_PROJECT_ROOT:?}" "${APELIN_BOOTSTRAP:?}" "${APELIN_ARCHITECTURE:?}"
: "${APELIN_BUILD_ID:?}" "${TMPDIR:?}"
: "${APELIN_PREFIX?}" # set, and empty on roothide
stage="$(mktemp -d "${TMPDIR:?}stage.XXXXXX")"
trap 'rm -rf -- "${stage:?}"' EXIT

cd "${APELIN_PROJECT_ROOT:?}"

NAME=Galaxy
PACKAGE_ID=com.tsangbaby.galaxy
VERSION=0.7
BRIDGE=GalaxyPullOverBridge

case "${APELIN_BOOTSTRAP:?}" in
	rootless) ARCHS="arm64 arm64e" ;;
	roothide) ARCHS="arm64e" ;;
	*) echo "unknown bootstrap ${APELIN_BOOTSTRAP:?}" >&2; exit 1 ;;
esac

COMMON_FLAGS="-ISupport -mios-version-min=16.0 -fobjc-arc -fvisibility=hidden -Werror=unguarded-availability-new"
DEFINES="-DAPELIN_PACKAGE_ID=\"${PACKAGE_ID}\" -DAPELIN_BUILD_ID=\"${APELIN_BUILD_ID:?}\" -DAPELIN_VERSION=\"${VERSION}\""

if [ "${APELIN_CONFIGURATION:-debug}" = "release" ]; then
	OPT_FLAGS="-O2 -g0"
else
	OPT_FLAGS="-O0 -g"
fi

built=""
for arch in ${ARCHS}; do
	out="${stage:?}/obj/${arch:?}"
	mkdir -p "${out:?}"
	objects=""
	for src in GalaxySupport/Sources/*.m; do
		obj="${out:?}/$(basename "${src}" .m).o"
		# shellcheck disable=SC2086
		clang -arch "${arch}" ${COMMON_FLAGS} ${DEFINES} ${OPT_FLAGS} -c "${src}" -o "${obj}"
		objects="${objects} ${obj}"
	done
	# shellcheck disable=SC2086
	clang -arch "${arch}" -mios-version-min=16.0 -dynamiclib -install_name "@rpath/${BRIDGE}.dylib" \
		-o "${out:?}/${BRIDGE}.dylib" ${objects} -L"Support/lib/${APELIN_BOOTSTRAP}" -lsubstrate \
		-framework Foundation -framework UIKit
	ldid -S "${out:?}/${BRIDGE}.dylib"
	built="${built} ${out:?}/${BRIDGE}.dylib"
done

mkdir -p "${stage:?}/bin"
if [ "${#ARCHS}" -gt 1 ]; then
	# shellcheck disable=SC2086
	lipo -create ${built} -output "${stage:?}/bin/${BRIDGE}.dylib"
else
	# shellcheck disable=SC2086
	cp -f ${built} "${stage:?}/bin/${BRIDGE}.dylib"
fi
ldid -S "${stage:?}/bin/${BRIDGE}.dylib"

root="${stage:?}/root"
mkdir -p "${root:?}${APELIN_PREFIX}/Library"
# Galaxy's own payload, as its 0.6.4 package ships it: the tweak, its filter,
# the Settings pane with both localisations, and the PreferenceLoader entry.
cp -R "GalaxyBase/Library/." "${root:?}${APELIN_PREFIX}/Library/"

libdir="${root:?}${APELIN_PREFIX}/Library/MobileSubstrate/DynamicLibraries"
mkdir -p "${libdir:?}" "${root:?}/DEBIAN"
cp -f "${stage:?}/bin/${BRIDGE}.dylib" "${libdir:?}/${BRIDGE}.dylib"
cp -f "GalaxySupport/Resources/${BRIDGE}.plist" "${libdir:?}/${BRIDGE}.plist"
chmod 0644 "${libdir:?}/${BRIDGE}.plist"

cat > "${root:?}/DEBIAN/control" <<EOF
Package: ${PACKAGE_ID}
Name: Galaxy
Version: ${VERSION}
Architecture: ${APELIN_ARCHITECTURE:?}
Description: Independent circular app launcher for iOS 15 and later.
 Galaxy 0.6.4 as published, plus a companion dylib that lets its "Open with
 PullOver X" reach the PullOver X installed here, which publishes only
 POXExternalAPI: apps picked in the menu then open in the PullOver X panel
 instead of full screen.
Maintainer: Tsangbaby
Author: Tsangbaby
Section: Tweaks
Depends: firmware (>= 15.0), preferenceloader
EOF

dpkg-deb -b --root-owner-group "${root:?}" "${APELIN_PACKAGE_DIR:?}/${NAME}.deb" >/dev/null
echo "built ${APELIN_PACKAGE_DIR:?}/${NAME}.deb"
