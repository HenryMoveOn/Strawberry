#!/bin/sh
# SPDX-License-Identifier: MIT
#
# Builds the tweak and the one package this workspace makes. apelin_project_build
# runs this; every path below is relative to the project or built from the
# variables Apelin sets, so nothing here depends on where the bootstrap lives.
set -eu
: "${APELIN_PACKAGE_DIR:?run this through apelin_project_build}"
: "${APELIN_PROJECT_ROOT:?}" "${APELIN_BOOTSTRAP:?}" "${APELIN_ARCHITECTURE:?}"
: "${APELIN_BUILD_ID:?}" "${TMPDIR:?}"
: "${APELIN_PREFIX?}" # set, and empty on roothide
stage="$(mktemp -d "${TMPDIR:?}stage.XXXXXX")"
trap 'rm -rf -- "${stage:?}"' EXIT

cd "${APELIN_PROJECT_ROOT:?}"

NAME=Strawberry
PACKAGE_ID=com.moveon.radial
VERSION=1.5.1

case "${APELIN_BOOTSTRAP:?}" in
	rootless) ARCHS="arm64 arm64e" ;;
	roothide) ARCHS="arm64e" ;;
	*) echo "unknown bootstrap ${APELIN_BOOTSTRAP:?}" >&2; exit 1 ;;
esac

COMMON_FLAGS="-mios-version-min=16.0 -fobjc-arc -fvisibility=hidden -Werror=unguarded-availability-new -I Support -I Sources"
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
	for src in Sources/*.m; do
		obj="${out:?}/$(basename "${src}" .m).o"
		# shellcheck disable=SC2086
		clang -arch "${arch}" ${COMMON_FLAGS} ${DEFINES} ${OPT_FLAGS} -c "${src}" -o "${obj}"
		objects="${objects} ${obj}"
	done
	# shellcheck disable=SC2086
	clang -arch "${arch}" -mios-version-min=16.0 -dynamiclib -install_name "@rpath/${NAME}.dylib" \
		-o "${out:?}/${NAME}.dylib" ${objects} \
		-L"Support/lib/${APELIN_BOOTSTRAP:?}" -lsubstrate \
		-framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework AudioToolbox
	ldid -S "${out:?}/${NAME}.dylib"
	built="${built} ${out:?}/${NAME}.dylib"
done

mkdir -p "${stage:?}/bin"
if [ "${#ARCHS}" -gt 1 ]; then
	# shellcheck disable=SC2086
	lipo -create ${built} -output "${stage:?}/bin/${NAME}.dylib"
else
	# shellcheck disable=SC2086
	cp -f ${built} "${stage:?}/bin/${NAME}.dylib"
fi
ldid -S "${stage:?}/bin/${NAME}.dylib"

root="${stage:?}/root"
libdir="${root:?}${APELIN_PREFIX}/Library/MobileSubstrate/DynamicLibraries"
mkdir -p "${libdir:?}" "${root:?}/DEBIAN"
cp -f "${stage:?}/bin/${NAME}.dylib" "${libdir:?}/${NAME}.dylib"
cp -f "Support/${NAME}.plist" "${libdir:?}/${NAME}.plist"
chmod 0644 "${libdir:?}/${NAME}.plist"

# The Settings pane is a bundle of its own. It is compiled *without*
# -fvisibility=hidden: Preferences finds its controllers by name among the
# exported symbols. It reuses the app list and the preferences reader, so the
# module names do not drift from what the tweak itself uses.
PREFS_FLAGS="-mios-version-min=16.0 -fobjc-arc -Werror=unguarded-availability-new -I Support -I Sources"
prefs_built=""
for arch in ${ARCHS}; do
	out="${stage:?}/prefs/${arch:?}"
	mkdir -p "${out:?}"
	prefs_objects=""
	for src in Prefs/Sources/*.m Sources/QLRApps.m Sources/QLRSettings.m; do
		obj="${out:?}/$(basename "${src}" .m).o"
		# shellcheck disable=SC2086
		clang -arch "${arch}" ${PREFS_FLAGS} ${DEFINES} ${OPT_FLAGS} -c "${src}" -o "${obj}"
		prefs_objects="${prefs_objects} ${obj}"
	done
	# shellcheck disable=SC2086
	clang -arch "${arch}" -mios-version-min=16.0 -bundle -o "${out:?}/${NAME}" ${prefs_objects} \
		-F Support -framework Preferences \
		-framework Foundation -framework UIKit -framework CoreFoundation -framework CoreGraphics \
		-framework QuartzCore
	ldid -S "${out:?}/${NAME}"
	prefs_built="${prefs_built} ${out:?}/${NAME}"
done

mkdir -p "${stage:?}/prefsbin"
# shellcheck disable=SC2086
lipo -create ${prefs_built} -output "${stage:?}/prefsbin/${NAME}"
ldid -S "${stage:?}/prefsbin/${NAME}"

bundle="${root:?}${APELIN_PREFIX}/Library/PreferenceBundles/${NAME}.bundle"
mkdir -p "${bundle:?}"
cp -f "${stage:?}/prefsbin/${NAME}" "${bundle:?}/${NAME}"
# The version only exists in this script, so the pane's Info.plist takes it
# from here rather than repeating it in a file that would drift.
sed -e "s/@VERSION@/${VERSION}/g" "Prefs/Info.plist" > "${bundle:?}/Info.plist"
cp -f "Prefs/Resources/Root.plist" "${bundle:?}/Root.plist"
cp -f "Prefs/Resources/icon.png" "Prefs/Resources/icon@2x.png" "Prefs/Resources/icon@3x.png" "${bundle:?}/"
chmod 0644 "${bundle:?}/Info.plist" "${bundle:?}/Root.plist" "${bundle:?}/icon.png" \
	"${bundle:?}/icon@2x.png" "${bundle:?}/icon@3x.png"

entrydir="${root:?}${APELIN_PREFIX}/Library/PreferenceLoader/Preferences"
mkdir -p "${entrydir:?}"
cp -f "Prefs/${NAME}.plist" "${entrydir:?}/${NAME}.plist"
chmod 0644 "${entrydir:?}/${NAME}.plist"

cat > "${root:?}/DEBIAN/control" <<EOF
Package: ${PACKAGE_ID}
Name: Strawberry
Version: ${VERSION}
Architecture: ${APELIN_ARCHITECTURE:?}
Description: A circular quick menu that unfurls from the screen edge.
 Swipe in from the chosen edge to reveal a ring of app icons, drag to the app
 you want and let go to open it. Circle stays tangent to the edge in both
 orientations, and the Settings pane sets the edge, the activation band, the
 size and spacing, the reveal animation and which apps are shown.
Maintainer: Strawberry
Author: Strawberry
Section: Tweaks
Depends: firmware (>= 15.0), mobilesubstrate, preferenceloader
EOF

dpkg-deb -b --root-owner-group "${root:?}" "${APELIN_PACKAGE_DIR:?}/${NAME}.deb" >/dev/null
echo "built ${APELIN_PACKAGE_DIR:?}/${NAME}.deb"
