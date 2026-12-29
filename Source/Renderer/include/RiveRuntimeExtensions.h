//
//  RiveRuntimeExtensions.h
//  RiveRuntime
//

#ifndef RiveRuntimeExtensions_h
#define RiveRuntimeExtensions_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Error domain for Rive Runtime Extension registration and per-file grants.
FOUNDATION_EXPORT NSErrorDomain const RiveRuntimeExtensionsErrorDomain;

/// Error codes in `RiveRuntimeExtensionsErrorDomain`. In Swift these surface as
/// `RiveRuntimeExtensionsError` with `.code` values such as `.unavailable`.
typedef NS_ERROR_ENUM(
    RiveRuntimeExtensionsErrorDomain, RiveRuntimeExtensionsError){
    /// This RiveRuntime build does not include the AnimaScript (WASM)
    /// scripting VM, so runtime extensions can neither be registered nor
    /// granted to files.
    RiveRuntimeExtensionsErrorUnavailable = 1,
    /// The runtime rejected the registration: registration is closed
    /// because a script VM already started, or another extension with the
    /// same name is already registered.
    RiveRuntimeExtensionsErrorClosed = 2,
    /// This descriptor is already registered.
    RiveRuntimeExtensionsErrorDuplicate = 3,
    /// The descriptor is NULL or has no name.
    RiveRuntimeExtensionsErrorInvalid = 4,
    /// The descriptor was built against a different `rive_ffi` ABI version.
    RiveRuntimeExtensionsErrorABIMismatch = 5,
};

/// Standard protocol implemented by native Rive Runtime Extensions on Apple
/// platforms. Each extension exposes the immortal C `rive_ffi_extension_desc*`
/// descriptor returned by its generated FFI header.
@protocol RiveRuntimeExtension <NSObject>
@property(nonatomic, readonly) void* descriptor;
@end

/// Single-call registration entry point for Rive Runtime Extensions on Apple
/// platforms (iOS / macOS / visionOS / tvOS / Mac Catalyst).
///
/// Runtime extensions run inside the AnimaScript (WASM) scripting VM.
/// RiveRuntime builds without that VM (the current rive-ios releases ship Luau
/// only) throw `RiveRuntimeExtensionsError.unavailable` from every registration
/// call and from any file load that passes `runtimeExtensionGrants`.
///
/// Register before any script VM starts (before loading the first `.riv`
/// file), then grant extensions per file by name, for example
/// `RiveFile(data:loadCdn:runtimeExtensionGrants:)` or
/// `File.Configuration(runtimeExtensionGrants:)`.
@interface RiveRuntimeExtensions : NSObject

/// Whether this RiveRuntime build includes the AnimaScript (WASM) scripting
/// VM that runtime extensions require.
@property(class, nonatomic, readonly, getter=isAvailable) BOOL available;

/// Registers a Rive Runtime Extension before any script VM initializes.
/// Throws `RiveRuntimeExtensionsError` with the reason on failure.
+ (BOOL)registerExtension:(id<RiveRuntimeExtension>)extension
                    error:(NSError**)error NS_SWIFT_NAME(register(_:));

/// Registers a raw `rive_ffi_extension_desc*` descriptor directly.
/// Throws `RiveRuntimeExtensionsError` with the reason on failure.
+ (BOOL)registerDescriptor:(void*)descriptor
                     error:(NSError**)error
    NS_SWIFT_NAME(register(descriptor:));

@end

NS_ASSUME_NONNULL_END

#endif /* RiveRuntimeExtensions_h */
