//
//  RiveRuntimeExtensions.mm
//  RiveRuntime
//

#import <Rive.h>
#import <RivePrivateHeaders.h>

#include "rive/wasm/ffi_abi.h"

#include <string>
#include <vector>

NSErrorDomain const
    RiveRuntimeExtensionsErrorDomain = @"RiveRuntimeExtensionsErrorDomain";

static NSError* runtimeExtensionsError(
    RiveRuntimeExtensionsError code, NSString* message)
{
  return [NSError errorWithDomain:RiveRuntimeExtensionsErrorDomain
                             code:code
                         userInfo:@{NSLocalizedDescriptionKey : message}];
}

static BOOL failWith(
    NSError** error, RiveRuntimeExtensionsError code, NSString* message)
{
  if (error != NULL)
  {
    *error = runtimeExtensionsError(code, message);
  }
  return NO;
}

@implementation RiveRuntimeExtensions

+ (BOOL)isAvailable
{
#ifdef WITH_RIVE_SCRIPTING_WASM
  return YES;
#else
  return NO;
#endif
}

+ (BOOL)registerExtension:(id<RiveRuntimeExtension>)extension
                    error:(NSError**)error
{
  if (extension == nil)
  {
    return failWith(
        error,
        RiveRuntimeExtensionsErrorInvalid,
        @"Cannot register a nil Rive Runtime Extension.");
  }
  return [self registerDescriptor:extension.descriptor error:error];
}

+ (BOOL)registerDescriptor:(void*)descriptor error:(NSError**)error
{
  if (!self.isAvailable)
  {
    return failWith(
        error,
        RiveRuntimeExtensionsErrorUnavailable,
        [self unavailableMessage]);
  }
  auto* desc = static_cast<const rive_ffi_extension_desc*>(descriptor);
  NSString* name = desc != nullptr && desc->name != nullptr
                       ? ([NSString stringWithUTF8String:desc->name] ?: @"")
                       : @"";
  rive_ffi_status status = rive_ffi_register_extension(desc);
  if (status == RIVE_FFI_OK)
  {
    return YES;
  }
  RiveRuntimeExtensionsError code;
  switch (status)
  {
    case RIVE_FFI_ERR_UNAVAILABLE:
      code = RiveRuntimeExtensionsErrorUnavailable;
      break;
    case RIVE_FFI_ERR_CLOSED:
      code = RiveRuntimeExtensionsErrorClosed;
      break;
    case RIVE_FFI_ERR_ABI_VERSION:
      code = RiveRuntimeExtensionsErrorABIMismatch;
      break;
    case RIVE_FFI_ERR_DUPLICATE_NAME:
    case RIVE_FFI_ERR_ALREADY_REGISTERED:
      code = RiveRuntimeExtensionsErrorDuplicate;
      break;
    default:
      code = RiveRuntimeExtensionsErrorInvalid;
      break;
  }
  NSString* reason = [NSString
                         stringWithUTF8String:rive_ffi_status_message(status)]
                         ?: @"";
  return failWith(
      error,
      code,
      [NSString
          stringWithFormat:@"Rive Runtime Extension '%@' was rejected: %@",
                           name,
                           reason]);
}

@end

@implementation RiveRuntimeExtensions (Internal)

+ (NSString*)unavailableMessage
{
  return @"Rive Runtime Extensions require the AnimaScript (WASM) scripting "
         @"VM, "
         @"which this RiveRuntime build does not include.";
}

+ (BOOL)createGrantSetForNames:(NSArray<NSString*>*)names
                    grantSetId:(uint32_t*)outGrantSetId
                         error:(NSError**)error
{
  *outGrantSetId = 0;
  if (names.count == 0)
  {
    return YES;
  }
  if (!self.isAvailable)
  {
    return failWith(
        error,
        RiveRuntimeExtensionsErrorUnavailable,
        [NSString stringWithFormat:@"Cannot grant runtime extensions (%@) to a "
                                   @"Rive file: %@",
                                   [names componentsJoinedByString:@", "],
                                   [self unavailableMessage]]);
  }
  std::vector<std::string> storage;
  std::vector<rive_ffi_grant> grants;
  storage.reserve(names.count);
  for (NSString* name in names)
  {
    if (name.length == 0)
    {
      return failWith(
          error,
          RiveRuntimeExtensionsErrorInvalid,
          @"Runtime extension grants must be non-empty names.");
    }
    storage.emplace_back(name.UTF8String);
  }
  grants.reserve(storage.size());
  for (const std::string& name : storage)
  {
    grants.push_back(rive_ffi_grant{name.c_str(), nullptr});
  }
  *outGrantSetId = rive_ffi_create_grant_set(
      grants.data(), static_cast<uint32_t>(grants.size()));
  return YES;
}

+ (void)releaseGrantSet:(uint32_t)grantSetId
{
  if (grantSetId != 0)
  {
    rive_ffi_release_grant_set(grantSetId);
  }
}

@end
