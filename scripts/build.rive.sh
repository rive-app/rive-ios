#!/bin/bash

set -ex

path=$(readlink -f "${BASH_SOURCE:-$0}")
DEV_SCRIPT_DIR=$(dirname $path)

if [ -d "$DEV_SCRIPT_DIR/../submodules/rive-runtime" ]; then
    export RIVE_RUNTIME_DIR="$DEV_SCRIPT_DIR/../submodules/rive-runtime"
else
    export RIVE_RUNTIME_DIR="$DEV_SCRIPT_DIR/../../runtime"
fi

export RIVE_PLS_DIR="$RIVE_RUNTIME_DIR/renderer"

if [ -z "${RIVE_PREMAKE_ARGS+null_detector_string}" ]; then
    RIVE_PREMAKE_ARGS="--with_rive_layout"
fi

NO_AUDIO=false
NO_TEXT=false
NO_SCRIPTING=false
NO_CANVAS=false
PLATFORM=""
CONFIG=""

while [[ $# -gt 0 ]]; do
    case $1 in
        --no-audio)
            NO_AUDIO=true
            shift
            ;;
        --no-text)
            NO_TEXT=true
            shift
            ;;
        --no-scripting)
            NO_SCRIPTING=true
            shift
            ;;
        --no-canvas)
            NO_CANVAS=true
            shift
            ;;
        all|macosx|ios|ios_sim|xros|xrsimulator|appletvos|appletvsimulator|maccatalyst)
            PLATFORM="$1"
            shift
            ;;
        debug|release)
            CONFIG="$1"
            shift
            ;;
        *)
            echo "Unknown option: $1"
            usage
            ;;
    esac
done

# Add audio flag to RIVE_PREMAKE_ARGS if --no-audio is not passed
if [ "$NO_AUDIO" = false ]; then
    RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS --with_rive_audio=system --with_rive_opus"
fi

# Add text flag to RIVE_PREMAKE_ARGS if --no-text is not passed
if [ "$NO_TEXT" = false ]; then
    RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS --with_rive_text"
fi

# Add scripting flag to RIVE_PREMAKE_ARGS if --no-scripting is not passed
if [ "$NO_SCRIPTING" = false ]; then
    RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS --with_rive_scripting"
fi

# The systemscript supplies the definitions only the Apple runtime builds use.
# The core runtime always loads it; it is how the runtime opts in to ImageIO.
SYSTEM_SCRIPT_ARG="--systemscript=$DEV_SCRIPT_DIR/premake_options.lua"
RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS $SYSTEM_SCRIPT_ARG"

# Add canvas support unless --no-canvas is passed. The systemscript supplies
# the Apple Ore definitions to both Premake entry points.
if [ "$NO_CANVAS" = false ]; then
    RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS --with_rive_canvas"
fi

# The renderer is generated on its own and has to match core's class layouts,
# so it takes the feature options. Its premake run fails on core only ones.
RENDERER_PREMAKE_ARGS=""
for arg in $RIVE_PREMAKE_ARGS; do
    case $arg in
        --with_rive_layout | --with_rive_text | --with_rive_scripting | \
        --with_rive_audio=* | --scripting_vm=* | --with_rive_path_query | \
        --with_rive_canvas | --systemscript=*)
            RENDERER_PREMAKE_ARGS="$RENDERER_PREMAKE_ARGS $arg"
            ;;
    esac
done

# Build the common framework definitions.
DEFINITIONS=""
if [ "$NO_AUDIO" = false ]; then
    DEFINITIONS="$DEFINITIONS WITH_RIVE_AUDIO"
fi
if [ "$NO_TEXT" = false ]; then
    DEFINITIONS="$DEFINITIONS WITH_RIVE_TEXT"
fi
if [ "$NO_SCRIPTING" = false ]; then
    DEFINITIONS="$DEFINITIONS WITH_RIVE_SCRIPTING"
fi

# Swift uses the umbrella scripting condition, while Objective-C++ also needs
# the selected scripting backend.
SWIFT_DEFINITIONS="$DEFINITIONS"
if [ "$NO_SCRIPTING" = false ]; then
    DEFINITIONS="$DEFINITIONS WITH_RIVE_SCRIPTING_LUAU"
fi

# RIVE_CANVAS is the Swift-facing capability flag. Canvas builds always compile
# Objective-C++ with both RIVE_CANVAS and RIVE_ORE, so Swift's guarded references
# correspond to deferred types that are present in the mixed-language module.
if [ "$NO_CANVAS" = false ]; then
    SWIFT_DEFINITIONS="$SWIFT_DEFINITIONS RIVE_CANVAS"
    DEFINITIONS="$DEFINITIONS RIVE_CANVAS RIVE_ORE"
fi

# Remove leading spaces before writing the xcconfig values.
DEFINITIONS="${DEFINITIONS# }"
SWIFT_DEFINITIONS="${SWIFT_DEFINITIONS# }"

if [ -n "$DEFINITIONS" ]; then
    # Update the active GCC_PREPROCESSOR_DEFINITIONS line (not commented ones)
    sed -i '' "/^GCC_PREPROCESSOR_DEFINITIONS = /s/= .*/= \$(inherited) $DEFINITIONS/" $DEV_SCRIPT_DIR/../Config/Base.xcconfig
    # Update the active SWIFT_ACTIVE_COMPILATION_CONDITIONS line (not commented ones)
    sed -i '' "/^SWIFT_ACTIVE_COMPILATION_CONDITIONS = /s/= .*/= \$(inherited) $SWIFT_DEFINITIONS/" $DEV_SCRIPT_DIR/../Config/Base.xcconfig
    # Update Catalyst.xcconfig SWIFT_ACTIVE_COMPILATION_CONDITIONS to include the definitions
    sed -i '' "/^SWIFT_ACTIVE_COMPILATION_CONDITIONS = /s/= .*/= \$(inherited) $SWIFT_DEFINITIONS RIVE_MAC_CATALYST/" $DEV_SCRIPT_DIR/../Config/Catalyst.xcconfig
else
    # Update the active GCC_PREPROCESSOR_DEFINITIONS line (not commented ones)
    sed -i '' '/^GCC_PREPROCESSOR_DEFINITIONS = /s/= .*/= $(inherited)/' $DEV_SCRIPT_DIR/../Config/Base.xcconfig
    # Update the active SWIFT_ACTIVE_COMPILATION_CONDITIONS line (not commented ones)
    sed -i '' '/^SWIFT_ACTIVE_COMPILATION_CONDITIONS = /s/= .*/= $(inherited)/' $DEV_SCRIPT_DIR/../Config/Base.xcconfig
    # Reset Catalyst.xcconfig SWIFT_ACTIVE_COMPILATION_CONDITIONS to just inherited + RIVE_MAC_CATALYST
    sed -i '' '/^SWIFT_ACTIVE_COMPILATION_CONDITIONS = /s/= .*/= $(inherited) RIVE_MAC_CATALYST/' $DEV_SCRIPT_DIR/../Config/Catalyst.xcconfig
fi


# The Xcode project links libminiaudio, so the Opus decoder goes in with it.
copy_miniaudio() {
    if [ -f "$1/librive_opus.a" ]; then
        libtool -static -o "$2" "$1/libminiaudio.a" "$1/librive_opus.a"
    else
        cp "$1/libminiaudio.a" "$2"
    fi
}

make_dependency_directories() {
    rm -fr $DEV_SCRIPT_DIR/../dependencies

    mkdir -p $DEV_SCRIPT_DIR/../dependencies
    mkdir -p $DEV_SCRIPT_DIR/../dependencies/debug
    mkdir -p $DEV_SCRIPT_DIR/../dependencies/release
    mkdir -p $DEV_SCRIPT_DIR/../dependencies/includes
    mkdir -p $DEV_SCRIPT_DIR/../dependencies/includes/renderer
    mkdir -p $DEV_SCRIPT_DIR/../dependencies/includes/rive
    mkdir -p $DEV_SCRIPT_DIR/../dependencies/includes/renderer
}

build_runtime() {
    # Build the rive runtime.
    RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua ios $1 $AUDIO_FLAG universal clean

    cp -r out/ios_universal_$1/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_harfbuzz.a
    cp -r out/ios_universal_$1/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_yoga.a
    cp -r out/ios_universal_$1/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sheenbidi.a
    copy_miniaudio out/ios_universal_$1 $DEV_SCRIPT_DIR/../dependencies/$1/libminiaudio.a
    cp -r out/ios_universal_$1/librive.a $DEV_SCRIPT_DIR/../dependencies/$1/librive.a
    cp -r out/ios_universal_$1/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/$1/libluau_vm.a
    cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

    # Build rive_pls_renderer.
    pushd $RIVE_PLS_DIR
    premake5 $RENDERER_PREMAKE_ARGS --config=$1 --out=out/iphoneos_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=ios gmake2
    make -C out/iphoneos_$1 clean
    make -C out/iphoneos_$1 -j12 rive_pls_renderer
    popd
    cp -r $RIVE_PLS_DIR/out/iphoneos_$1/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer.a
    $DEV_SCRIPT_DIR/strip_static_lib.sh $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer.a
    cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

    # Build rive_decoders.
    pushd $RIVE_RUNTIME_DIR/decoders
    premake5 --file=premake5.lua --config=$1 --out=out/iphoneos_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --os=ios --no_rive_jpeg --no_rive_png --no_rive_webp gmake2
    make -C out/iphoneos_$1 clean
    make -C out/iphoneos_$1 -j12 rive_decoders
    popd
    cp -r $RIVE_RUNTIME_DIR/decoders/out/iphoneos_$1/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_decoders.a
}

build_runtime_sim() {
    # Build the rive runtime.
    RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua iossim $1 $AUDIO_FLAG clean

    cp -r out/iossim_universal_$1/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_harfbuzz_sim.a
    cp -r out/iossim_universal_$1/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_yoga_sim.a
    cp -r out/iossim_universal_$1/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sheenbidi_sim.a
    copy_miniaudio out/iossim_universal_$1 $DEV_SCRIPT_DIR/../dependencies/$1/libminiaudio_sim.a
    cp -r out/iossim_universal_$1/librive.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sim.a
    cp -r out/iossim_universal_$1/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/$1/libluau_vm_sim.a
    cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

    # Build rive_pls_renderer.
    pushd $RIVE_PLS_DIR
    premake5 $RENDERER_PREMAKE_ARGS --config=$1 --out=out/iphonesimulator_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=ios --variant=emulator gmake2
    make -C out/iphonesimulator_$1 clean
    make -C out/iphonesimulator_$1 -j12 rive_pls_renderer
    popd
    cp -r $RIVE_PLS_DIR/out/iphonesimulator_$1/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_sim.a
    $DEV_SCRIPT_DIR/strip_static_lib_fat.sh $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_sim.a arm64 x86_64
    cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

    # Build rive_decoders.
    pushd $RIVE_RUNTIME_DIR/decoders
    premake5 --file=premake5.lua --config=$1 --out=out/iphonesimulator_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --os=ios --variant=emulator --no_rive_jpeg --no_rive_png --no_rive_webp gmake2
    make -C out/iphonesimulator_$1 clean
    make -C out/iphonesimulator_$1 -j12 rive_decoders
    popd
    cp -r $RIVE_RUNTIME_DIR/decoders/out/iphonesimulator_$1/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_decoders_sim.a
}

build_runtime_macosx() {
    # Build the rive runtime.
    RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua $1 universal $AUDIO_FLAG clean

    cp -r out/universal_$1/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_harfbuzz_macos.a
    cp -r out/universal_$1/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_yoga_macos.a
    cp -r out/universal_$1/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sheenbidi_macos.a
    copy_miniaudio out/universal_$1 $DEV_SCRIPT_DIR/../dependencies/$1/libminiaudio_macos.a
    cp -r out/universal_$1/librive.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_macos.a
    cp -r out/universal_$1/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/$1/libluau_vm_macos.a
    cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

    # Build rive_pls_renderer.
    pushd $RIVE_PLS_DIR
    premake5 $RENDERER_PREMAKE_ARGS --config=$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=macosx gmake2
    make -C out/$1 clean
    make -C out/$1 -j12 rive_pls_renderer
    popd
    cp -r $RIVE_PLS_DIR/out/$1/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_macos.a
    $DEV_SCRIPT_DIR/strip_static_lib_fat.sh $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_macos.a arm64 x86_64
    cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

    # Build rive_decoders.
    pushd $RIVE_RUNTIME_DIR/decoders
    premake5 --file=premake5.lua --config=$1 --out=out/$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --os=macosx --no_rive_jpeg --no_rive_png --no_rive_webp gmake2
    make -C out/$1 clean
    make -C out/$1 -j12 rive_decoders
    popd
    cp -r $RIVE_RUNTIME_DIR/decoders/out/$1/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_decoders_macos.a
}

build_runtime_xros() {
    # Build the rive runtime.
    RIVE_OUT=out/xros_$1 RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua xros $1 $AUDIO_FLAG clean

    cp -r out/xros_$1/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_harfbuzz_xros.a
    cp -r out/xros_$1/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_yoga_xros.a
    cp -r out/xros_$1/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sheenbidi_xros.a
    copy_miniaudio out/xros_$1 $DEV_SCRIPT_DIR/../dependencies/$1/libminiaudio_xros.a
    cp -r out/xros_$1/librive.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_xros.a
    cp -r out/xros_$1/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/$1/libluau_vm_xros.a
    cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

    # Build rive_pls_renderer.
    pushd $RIVE_PLS_DIR
    premake5 $RENDERER_PREMAKE_ARGS --config=$1 --out=out/xros_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=ios --variant=xros gmake2
    make -C out/xros_$1 clean
    make -C out/xros_$1 -j12 rive_pls_renderer
    popd
    cp -r $RIVE_PLS_DIR/out/xros_$1/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_xros.a
    $DEV_SCRIPT_DIR/strip_static_lib.sh $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_xros.a
    cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

    # Build rive_decoders.
    pushd $RIVE_RUNTIME_DIR/decoders
    premake5 --file=premake5.lua --config=$1 --out=out/xros_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --os=ios --variant=xros --no_rive_jpeg --no_rive_png --no_rive_webp gmake2
    make -C out/xros_$1 clean
    make -C out/xros_$1 -j12 rive_decoders
    popd
    cp -r $RIVE_RUNTIME_DIR/decoders/out/xros_$1/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_decoders_xros.a
}

build_runtime_xrsimulator() {
    # Build the rive runtime.
    RIVE_OUT=out/xrsimulator_universal_$1 RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua xrsimulator $1 $AUDIO_FLAG clean

    cp -r out/xrsimulator_universal_$1/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_harfbuzz_xrsimulator.a
    cp -r out/xrsimulator_universal_$1/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_yoga_xrsimulator.a
    cp -r out/xrsimulator_universal_$1/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sheenbidi_xrsimulator.a
    copy_miniaudio out/xrsimulator_universal_$1 $DEV_SCRIPT_DIR/../dependencies/$1/libminiaudio_xrsimulator.a
    cp -r out/xrsimulator_universal_$1/librive.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_xrsimulator.a
    cp -r out/xrsimulator_universal_$1/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/$1/libluau_vm_xrsimulator.a
    cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

    # Build rive_pls_renderer.
    pushd $RIVE_PLS_DIR
    premake5 $RENDERER_PREMAKE_ARGS --config=$1 --out=out/xrsimulator_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=ios --variant=xrsimulator gmake2
    make -C out/xrsimulator_$1 clean
    make -C out/xrsimulator_$1 -j12 rive_pls_renderer
    popd
    cp -r $RIVE_PLS_DIR/out/xrsimulator_$1/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_xrsimulator.a
    $DEV_SCRIPT_DIR/strip_static_lib_fat.sh $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_xrsimulator.a arm64 x86_64
    cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

    # Build rive_decoders.
    pushd $RIVE_RUNTIME_DIR/decoders
    premake5 --file=premake5.lua --config=$1 --out=out/xrsimulator_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --os=ios --variant=xrsimulator --no_rive_jpeg --no_rive_png --no_rive_webp gmake2
    make -C out/xrsimulator_$1 clean
    make -C out/xrsimulator_$1 -j12 rive_decoders
    popd
    cp -r $RIVE_RUNTIME_DIR/decoders/out/xrsimulator_$1/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_decoders_xrsimulator.a
}

build_runtime_appletvos() {
    RIVE_OUT=out/appletvos_$1 RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua appletvos $1 $AUDIO_FLAG clean

    cp -r out/appletvos_$1/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_harfbuzz_appletvos.a
    cp -r out/appletvos_$1/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_yoga_appletvos.a
    cp -r out/appletvos_$1/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sheenbidi_appletvos.a
    copy_miniaudio out/appletvos_$1 $DEV_SCRIPT_DIR/../dependencies/$1/libminiaudio_appletvos.a
    cp -r out/appletvos_$1/librive.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_appletvos.a
    cp -r out/appletvos_$1/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/$1/libluau_vm_appletvos.a
    cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

    # Build rive_pls_renderer.
    pushd $RIVE_PLS_DIR
    premake5 $RENDERER_PREMAKE_ARGS --config=$1 --out=out/appletvos_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=ios --variant=appletvos gmake2
    make -C out/appletvos_$1 clean
    make -C out/appletvos_$1 -j12 rive_pls_renderer
    popd
    cp -r $RIVE_PLS_DIR/out/appletvos_$1/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_appletvos.a
    $DEV_SCRIPT_DIR/strip_static_lib.sh $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_appletvos.a
    cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

    # Build rive_decoders.
    pushd $RIVE_RUNTIME_DIR/decoders
    premake5 --file=premake5.lua --config=$1 --out=out/appletvos_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --os=ios --variant=appletvos --no_rive_jpeg --no_rive_png gmake2
    make -C out/appletvos_$1 clean
    make -C out/appletvos_$1 -j12 rive_decoders
    make -C out/appletvos_$1 -j12 libwebp
    popd
    cp -r $RIVE_RUNTIME_DIR/decoders/out/appletvos_$1/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_decoders_appletvos.a
    cp -r $RIVE_RUNTIME_DIR/decoders/out/appletvos_$1/liblibwebp.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_webp_appletvos.a
}

build_runtime_appletvsimulator() {
    RIVE_OUT=out/appletvsimulator_universal_$1 RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua appletvsimulator $1 $AUDIO_FLAG clean

    cp -r out/appletvsimulator_universal_$1/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_harfbuzz_appletvsimulator.a
    cp -r out/appletvsimulator_universal_$1/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_yoga_appletvsimulator.a
    cp -r out/appletvsimulator_universal_$1/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_sheenbidi_appletvsimulator.a
    copy_miniaudio out/appletvsimulator_universal_$1 $DEV_SCRIPT_DIR/../dependencies/$1/libminiaudio_appletvsimulator.a
    cp -r out/appletvsimulator_universal_$1/librive.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_appletvsimulator.a
    cp -r out/appletvsimulator_universal_$1/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/$1/libluau_vm_appletvsimulator.a
    cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

    # Build rive_pls_renderer.
    pushd $RIVE_PLS_DIR
    premake5 $RENDERER_PREMAKE_ARGS --config=$1 --out=out/appletvsimulator_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=ios --variant=appletvsimulator gmake2
    make -C out/appletvsimulator_$1 clean
    make -C out/appletvsimulator_$1 -j12 rive_pls_renderer
    popd
    cp -r $RIVE_PLS_DIR/out/appletvsimulator_$1/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_appletvsimulator.a
    $DEV_SCRIPT_DIR/strip_static_lib_fat.sh $DEV_SCRIPT_DIR/../dependencies/$1/librive_pls_renderer_appletvsimulator.a arm64 x86_64
    cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

    # Build rive_decoders.
    pushd $RIVE_RUNTIME_DIR/decoders
    premake5 --file=premake5.lua --config=$1 --out=out/appletvsimulator_$1 --arch=universal --scripts=$RIVE_RUNTIME_DIR/build --os=ios --variant=appletvsimulator --no_rive_jpeg --no_rive_png gmake2
    make -C out/appletvsimulator_$1 clean
    make -C out/appletvsimulator_$1 -j12 rive_decoders
    make -C out/appletvsimulator_$1 -j12 libwebp
    popd
    cp -r $RIVE_RUNTIME_DIR/decoders/out/appletvsimulator_$1/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_decoders_appletvsimulator.a
    cp -r $RIVE_RUNTIME_DIR/decoders/out/appletvsimulator_$1/liblibwebp.a $DEV_SCRIPT_DIR/../dependencies/$1/librive_webp_appletvsimulator.a
}

build_runtime_maccatalyst() {
    _build_runtime_maccatalyst() {
        local config=$1
        local arch=$2
        
        # Build the rive runtime.
        RIVE_OUT=out/maccatalyst_${arch}_${config} RIVE_PREMAKE_ARGS="$RIVE_PREMAKE_ARGS" build_rive.sh --file=$RIVE_RUNTIME_DIR/premake5.lua ${config} ${arch} $AUDIO_FLAG --variant=maccatalyst clean

        cp -r out/maccatalyst_${arch}_${config}/librive_harfbuzz.a $DEV_SCRIPT_DIR/../dependencies/${config}/librive_harfbuzz_maccatalyst_${arch}.a
        cp -r out/maccatalyst_${arch}_${config}/librive_yoga.a $DEV_SCRIPT_DIR/../dependencies/${config}/librive_yoga_maccatalyst_${arch}.a
        cp -r out/maccatalyst_${arch}_${config}/librive_sheenbidi.a $DEV_SCRIPT_DIR/../dependencies/${config}/librive_sheenbidi_maccatalyst_${arch}.a
        copy_miniaudio out/maccatalyst_${arch}_${config} $DEV_SCRIPT_DIR/../dependencies/${config}/libminiaudio_maccatalyst_${arch}.a
        cp -r out/maccatalyst_${arch}_${config}/librive.a $DEV_SCRIPT_DIR/../dependencies/${config}/librive_maccatalyst_${arch}.a
        cp -r out/maccatalyst_${arch}_${config}/libluau_vm.a $DEV_SCRIPT_DIR/../dependencies/${config}/libluau_vm_maccatalyst_${arch}.a
        cp -r $RIVE_RUNTIME_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/rive

        # Build rive_pls_renderer.
        pushd $RIVE_PLS_DIR
        premake5 $RENDERER_PREMAKE_ARGS --config=${config} --out=out/maccatalyst_${arch}_${config} --arch=${arch} --scripts=$RIVE_RUNTIME_DIR/build --file=premake5_pls_renderer.lua --with_objc_exceptions --os=macosx --variant=maccatalyst gmake2
        make -C out/maccatalyst_${arch}_${config} clean
        make -C out/maccatalyst_${arch}_${config} -j12 rive_pls_renderer
        popd
        cp -r $RIVE_PLS_DIR/out/maccatalyst_${arch}_${config}/librive_pls_renderer.a $DEV_SCRIPT_DIR/../dependencies/${config}/librive_pls_renderer_maccatalyst_${arch}.a
        cp -r $RIVE_PLS_DIR/include $DEV_SCRIPT_DIR/../dependencies/includes/renderer

        # Build rive_decoders.
        pushd $RIVE_RUNTIME_DIR/decoders
        premake5 --file=premake5.lua --config=${config} --out=out/maccatalyst_${arch}_${config} --arch=${arch} --scripts=$RIVE_RUNTIME_DIR/build --os=macosx --no_rive_jpeg --no_rive_png --no_rive_webp --variant=maccatalyst gmake2
        make -C out/maccatalyst_${arch}_${config} clean
        make -C out/maccatalyst_${arch}_${config} -j12 rive_decoders
        popd
        cp -r $RIVE_RUNTIME_DIR/decoders/out/maccatalyst_${arch}_${config}/librive_decoders.a $DEV_SCRIPT_DIR/../dependencies/${config}/librive_decoders_maccatalyst_${arch}.a
    }

    _create_universal_libraries() {
        local config=$1
        local deps_dir="$DEV_SCRIPT_DIR/../dependencies/${config}"

        # List of libraries to merge
        local libs=(
            "librive_harfbuzz_maccatalyst"
            "librive_yoga_maccatalyst"
            "librive_sheenbidi_maccatalyst"
            "libminiaudio_maccatalyst"
            "librive_maccatalyst"
            "librive_pls_renderer_maccatalyst"
            "librive_decoders_maccatalyst"
            "libluau_vm_maccatalyst"
        )

        # Create universal binaries for each library
        for lib in "${libs[@]}"; do
            lipo -create \
                "${deps_dir}/${lib}_arm64.a" \
                "${deps_dir}/${lib}_x64.a" \
                -output "${deps_dir}/${lib}.a"
            
            # Clean up architecture-specific files
            rm "${deps_dir}/${lib}_arm64.a" "${deps_dir}/${lib}_x64.a"
        done
    }
    
    _build_runtime_maccatalyst "$1" "arm64"
    _build_runtime_maccatalyst "$1" "x64"
    _create_universal_libraries "$1"
}

# The framework's scripting TUs include lua.h and miniaudio.h; stage the
# headers the runtime build checked out.
copy_luau_headers() {
    for d in $DEV_SCRIPT_DIR/../dependencies/luigi-rosso_luau_*/VM/include; do
        if [ -d "$d" ]; then
            mkdir -p $DEV_SCRIPT_DIR/../dependencies/includes/luau
            cp -r "$d"/. $DEV_SCRIPT_DIR/../dependencies/includes/luau/
        fi
    done
    for f in $DEV_SCRIPT_DIR/../dependencies/*miniaudio*/miniaudio.h; do
        if [ -f "$f" ]; then
            mkdir -p $DEV_SCRIPT_DIR/../dependencies/includes/miniaudio
            cp "$f" $DEV_SCRIPT_DIR/../dependencies/includes/miniaudio/
        fi
    done
}

usage() {
    echo "USAGE: $0 [--no-audio] [--no-text] [--no-scripting] [--no-canvas] <all|ios|ios_sim|xros|xrsimulator|appletvos|appletvsimulator|macosx|maccatalyst> <debug|release>"
    exit 1
}

if [ -z "$PLATFORM" ]; then
    usage
fi

build_all() {
    if [ "$1" != "debug" ] && [ "$1" != "release" ]; then
        usage
    fi

    build_runtime $1
    build_runtime_sim $1
    build_runtime_macosx $1
    build_runtime_xros $1
    build_runtime_xrsimulator $1
    build_runtime_appletvos $1
    build_runtime_appletvsimulator $1
    build_runtime_maccatalyst $1
}

# Fail fast if a corrupt build cache produced a librive_yoga.a missing its own symbol
# definitions (e.g. YGFloatMax from Utils.cpp); otherwise the downstream xcframework
# link dies with a confusing "Undefined symbols ... rive_YGFloatMax" error.
verify_yoga_libs() {
    local dep_dir="$DEV_SCRIPT_DIR/../dependencies/$1"
    local lib archs arch failed=0 checked=0
    for lib in "$dep_dir"/librive_yoga*.a; do
        [ -e "$lib" ] || continue
        checked=$((checked + 1))
        archs="$(lipo -archs "$lib" 2>/dev/null)"
        if [ -z "$archs" ]; then
            echo "::error::$(basename "$lib"): could not read architectures (corrupt archive?)." >&2
            failed=1
            continue
        fi
        # Check every slice: plain nm only reads the host-default arch.
        for arch in $archs; do
            if ! nm -arch "$arch" "$lib" 2>/dev/null | grep -qE ' T .*YGFloatMaxff$'; then
                echo "::error::$(basename "$lib") [$arch] is missing YGFloatMax — likely a corrupt build cache (ccache); purge and re-run." >&2
                failed=1
            fi
        done
    done
    [ "$checked" -ne 0 ] || { echo "::error::verify_yoga_libs found no librive_yoga*.a in $dep_dir" >&2; exit 1; }
    [ "$failed" -eq 0 ] || { echo "::error::rive_yoga dependency lib failed symbol verification" >&2; exit 1; }
    echo "rive_yoga dependency libs verified"
}

case $PLATFORM in
all)
    case $CONFIG in
    "debug")
        echo "Building all Apple runtimes in debug..."
        make_dependency_directories
        build_all debug
        ;;
    "release")
        echo "Building all Apple runtimes in release..."
        make_dependency_directories
        build_all release
        ;;
    "")
        echo "Building all Apple runtimes in debug and release..."
        make_dependency_directories
        build_all debug
        build_all release
        ;;
    *)
        usage
        ;;
    esac
    ;;
macosx)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime_macosx $CONFIG
        ;;
    *)
        usage
        ;;
    esac
    ;;
ios)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime $CONFIG
        ;;
    *)
        usage
        ;;
    esac
    ;;
ios_sim)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime_sim $CONFIG
        # TODO:
        # to build for the example you need debug, but to profile you need release.
        # each time you build, both version are removed. to imnprove this only remove
        # the version being built, or add a "both" option.
        # build_runtime_sim debug
        # build_runtime_sim release
        ;;
    *)
        usage
        ;;
    esac
    ;;
xros)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime_xros $CONFIG
        ;;
    *)
        usage
        ;;
    esac
    ;;
xrsimulator)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime_xrsimulator $CONFIG
        # TODO:
        # to build for the example you need debug, but to profile you need release.
        # each time you build, both version are removed. to imnprove this only remove
        # the version being built, or add a "both" option.
        # build_runtime_sim debug
        # build_runtime_sim release
        ;;
    *)
        usage
        ;;
    esac
    ;;
appletvos)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime_appletvos $CONFIG
        ;;
    *)
        usage
        ;;
    esac
    ;;
appletvsimulator)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime_appletvsimulator $CONFIG
        # TODO:
        # to build for the example you need debug, but to profile you need release.
        # each time you build, both version are removed. to imnprove this only remove
        # the version being built, or add a "both" option.
        # build_runtime_sim debug
        # build_runtime_sim release
        ;;
    *)
        usage
        ;;
    esac
    ;;
maccatalyst)
    if [ -z "$CONFIG" ]; then
        usage
    fi
    case $CONFIG in
    release | debug)
        make_dependency_directories
        build_runtime_maccatalyst $CONFIG
        ;;
    *)
        usage
        ;;
    esac
    ;;
*)
    usage
    ;;
esac

copy_luau_headers

# `all` with no config builds both; otherwise CONFIG is the one that was built.
for cfg in ${CONFIG:-debug release}; do
    verify_yoga_libs "$cfg"
done
