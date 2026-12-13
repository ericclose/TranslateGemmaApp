#!/bin/bash
set -e

APP_NAME="TranslateGemmaApp"
# Read default version from Info.plist
DEFAULT_VERSION=$(plutil -extract CFBundleShortVersionString raw Sources/TranslateGemmaApp/Resources/Info.plist)
VERSION=${1:-$DEFAULT_VERSION}
ARCH=$(uname -m)
DMG_NAME="${APP_NAME}-${ARCH}-v${VERSION}.dmg"

# --- High Precision Timing Utility (using perl for ms on macOS) ---
declare -a STEP_NAMES
declare -a STEP_TIMES

function get_time() {
    perl -MTime::HiRes=time -e 'printf "%.3f\n", time'
}

TOTAL_START=$(get_time)

function record_step() {
    local name=$1
    local start=$2
    local end=$(get_time)
    # Calculate duration with 2 decimal places
    local duration=$(perl -e "printf '%.2f', $end - $start")
    STEP_NAMES+=("$name")
    STEP_TIMES+=("$duration")
}

echo "🚀 Starting Build for ${APP_NAME} v${VERSION} (${ARCH})..."

# 1. Build release binary
echo "📦 Step 1: Running Swift Build (Release)..."
S1_START=$(get_time)
swift build -c release
record_step "Swift Compilation (Release)" "$S1_START"

# 2. Prepare App Bundle structure
echo "📂 Step 2: Preparing App Bundle structure..."
S2_START=$(get_time)
BUILD_DIR="build/dmg_root"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
rm -rf build/dmg_root
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"
record_step "Bundle Structure Setup" "$S2_START"

# 3. Manual Metal compilation for MLX
echo "🔥 Step 3: Compiling Metal kernels in parallel..."
S3_START=$(get_time)

# Verify if Metal toolchain is installed/functional, download if missing
if ! xcrun -sdk macosx metal --version >/dev/null 2>&1; then
    echo "⚠️  Metal toolchain is missing or not installed properly."
    echo "📥 Attempting to download and import Metal Toolchain..."
    if [ "$CI" = "true" ] || [ -n "$GITHUB_ACTIONS" ]; then
        sudo xcodebuild -downloadComponent MetalToolchain
        sudo xcodebuild -runFirstLaunch
    else
        # Try without sudo first locally; fall back to sudo if it fails
        if ! xcodebuild -downloadComponent MetalToolchain; then
            echo "🔑 Download failed. Trying with sudo..."
            sudo xcodebuild -downloadComponent MetalToolchain
        fi
        if ! xcodebuild -runFirstLaunch; then
            sudo xcodebuild -runFirstLaunch
        fi
    fi
fi

mkdir -p build/metal_objects
find .build/checkouts/mlx-swift -name "*.metal" -print0 | xargs -0 -n 1 -P $(sysctl -n hw.ncpu) sh -c '
    FILE="$1"
    OBJ_NAME=$(basename "$FILE").air
    if [ ! -f "build/metal_objects/$OBJ_NAME" ]; then
        xcrun -sdk macosx metal -c "$FILE" -I .build/checkouts/mlx-swift/Source/Cmlx/mlx/ -o "build/metal_objects/$OBJ_NAME"
    fi
' --
xcrun -sdk macosx metal build/metal_objects/*.air -o "build/default.metallib"
record_step "Metal Kernel Compilation" "$S3_START"

# 4. Copy binary and Resources
echo "🚚 Step 4: Copying binaries and resources..."
S4_START=$(get_time)
BIN_DIR=$(swift build -c release --show-bin-path)
cp "${BIN_DIR}/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/"
cp "Sources/TranslateGemmaApp/Resources/Info.plist" "${APP_BUNDLE}/Contents/"
# Inject the chosen version into the bundle's Info.plist
plutil -replace CFBundleShortVersionString -string "$VERSION" "${APP_BUNDLE}/Contents/Info.plist"
cp "Sources/TranslateGemmaApp/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/"
cp "build/default.metallib" "${APP_BUNDLE}/Contents/Resources/"
# MLX expects it inside a specific bundle name defined in its Package.swift
MLX_BUNDLE="${APP_BUNDLE}/Contents/Resources/mlx-swift_Cmlx.bundle"
mkdir -p "$MLX_BUNDLE"
cp "build/default.metallib" "$MLX_BUNDLE/"
# Keep a fallback copy alongside binary just in case
cp "build/default.metallib" "${APP_BUNDLE}/Contents/MacOS/"

# 4.1: Sandbox Hardening - Remove Xcode-specific RPATHs
echo "🧹 Step 4.1: Cleaning up RPATHs..."
for RPATH in $(otool -l "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" | awk '/cmd LC_RPATH/{getline; getline; print $2}' | grep "^/Applications/Xcode" || true); do
    install_name_tool -delete_rpath "$RPATH" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
done

# 4.2: Copy auxiliary bundles
for BUNDLE in "${BIN_DIR}"/*.bundle; do
    [ -e "$BUNDLE" ] && cp -r "$BUNDLE" "${APP_BUNDLE}/Contents/Resources/"
done

if [ ! -f "${APP_BUNDLE}/Contents/Resources/default.metallib" ]; then
    echo "❌ Error: metallib failed to copy."
    exit 1
fi
record_step "Resource Bundling & Injection" "$S4_START"

# 5. Layered Code Signing (Hardened Runtime)
echo "🔏 Step 5: Performing Layered Code Signing..."
S5_START=$(get_time)
ENTITLEMENTS="Sources/TranslateGemmaApp/Resources/TranslateGemmaApp.entitlements"
if [ -f "$ENTITLEMENTS" ]; then
    # 5.1: Sign internal resources and auxiliary bundles
    codesign --force --sign - "${APP_BUNDLE}/Contents/Resources/default.metallib"
    codesign --force --sign - "${APP_BUNDLE}/Contents/MacOS/default.metallib"
    codesign --force --sign - "${APP_BUNDLE}/Contents/Resources/mlx-swift_Cmlx.bundle/default.metallib"
    find "${APP_BUNDLE}/Contents/Resources" -name "*.bundle" -exec codesign --force --sign - --options runtime {} \; 2>/dev/null || true
    
    # 5.2: Sign the main binary explicitly with entitlements
    codesign --force --sign - --options runtime --entitlements "$ENTITLEMENTS" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
    
    # 5.3: Sign the entire app bundle deeply
    codesign --force --entitlements "$ENTITLEMENTS" --timestamp --options runtime --deep --sign - "${APP_BUNDLE}"
fi
record_step "Code Signing (Deep)" "$S5_START"

# 6. Create DMG
echo "💿 Step 6: Creating DMG Disk Image..."
S6_START=$(get_time)
ln -s /Applications "${BUILD_DIR}/Applications"
if [ -f "${DMG_NAME}" ]; then rm "${DMG_NAME}"; fi
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from --format UDZO --volumeName "${APP_NAME}" "${BUILD_DIR}" "${DMG_NAME}" > /dev/null
else
    hdiutil create -volname "${APP_NAME}" -srcfolder "${BUILD_DIR}" -ov -format UDZO "${DMG_NAME}" > /dev/null
fi
record_step "DMG Image Creation" "$S6_START"

TOTAL_END=$(get_time)
TOTAL_DURATION=$(perl -e "printf '%.2f', $TOTAL_END - $TOTAL_START")

# --- FINAL PERFORMANCE REPORT ---
echo ""
echo "==========================================="
echo "📊 BUILD PERFORMANCE REPORT (Precision)"
echo "==========================================="
printf "%-30s %-10s\n" "Step Description" "Duration"
printf "%-30s %-10s\n" "------------------------------" "----------"
for i in "${!STEP_NAMES[@]}"; do
    printf "%-30s %-10ss\n" "${STEP_NAMES[$i]}" "${STEP_TIMES[$i]}"
done
echo "-------------------------------------------"
echo "⏱️  TOTAL TIME: ${TOTAL_DURATION}s"
echo "==========================================="
echo "🎉 SUCCESS: ${DMG_NAME} created!"
