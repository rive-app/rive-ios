//
//  RiveCommandQueue.mm
//  RiveRuntime
//
//  Created by David Skuza on 8/4/25.
//  Copyright © 2025 Rive. All rights reserved.
//

#import <Rive.h>
#import <RivePrivateHeaders.h>
#import <rive/command_queue.hpp>
#import <rive/command_server.hpp>
#import <dispatch/dispatch.h>
#import "RiveArtboardListener.h"
#import "RiveStateMachineListener.h"
#import "RiveRenderImageListener.h"
#import "RiveFontListener.h"
#import "RiveBlobListener.h"
#import "RiveAudioListener.h"
#import "RiveAssetDataCopier.h"
#import <RiveRuntime/RiveRuntime-Swift.h>
#import "RivePrivateHeaders.h"
#import "RiveConcurrency_Private.hh"
#import "RiveSemanticsDiff.h"
#include "../Utilities/RiveConfiguration_Private.hh"
#import <_RiveFontFallback_Private.hh>
#include <optional>
#include "rive/animation/semantic_listener_group.hpp"
#include "rive/semantic/semantic_snapshot.hpp"
#include "rive/semantic/semantic_role.hpp"
#include "rive/semantic/semantic_trait.hpp"
#include "rive/semantic/semantic_state.hpp"
#include <new>
#include <stdexcept>
#include "rive/input/focus_manager.hpp"

NS_ASSUME_NONNULL_BEGIN

@implementation RiveCommandQueueAssetDataCopier

- (std::vector<uint8_t>)copyData:(NSData*)data
{
  const size_t length = data.length;
  std::vector<uint8_t> bytes;
  if (length == 0)
  {
    return bytes;
  }
  if (length > bytes.max_size())
  {
    throw std::length_error("Asset data exceeds vector max_size");
  }
  // Use the range constructor because reserve shares a symbol with the
  // exception-disabled version in librive_decoders (decode_ktx2.o),
  // preventing allocation failures from reaching our catch.
  // Cast away const to select libc++'s faster copy implementation in our
  // C++17 build.
  // The vector constructor only reads this data.
  auto* source = const_cast<uint8_t*>(static_cast<const uint8_t*>(data.bytes));
  return std::vector<uint8_t>(source, source + length);
}

@end

@implementation RiveCommandQueueFocusState

- (instancetype)initWithHasFocus:(BOOL)hasFocus
            expectsKeyboardInput:(BOOL)expectsKeyboardInput
{
  self = [super init];
  if (self)
  {
    _hasFocus = hasFocus;
    _expectsKeyboardInput = expectsKeyboardInput;
  }
  return self;
}

@end

/**
 * Schedules one main-queue drain if the server has posted messages.
 *
 * Safe to call from the command server thread. Only scheduling happens here;
 * listener callbacks are always delivered on the main queue. The source
 * merges signals that arrive before its handler runs, and drops them once it
 * has been cancelled.
 *
 * @param queue The queue whose pending messages are checked
 * @param wakeSource The queue's main-queue wake source
 */
static void _RiveCommandQueueWakeIfNeeded(
    rive::CommandQueue* queue, dispatch_source_t wakeSource)
{
  if (queue->hasMessages())
  {
    dispatch_source_merge_data(wakeSource, 1);
  }
}

/// With uint8_t elements and the default allocator, the vector's expected
/// exceptions are length_error and bad_alloc (including its subclasses).
/// Invalid memory access is not recoverable through these catches.
static NSString* _Nullable copyAssetData(
    id<RiveAssetDataCopier> copier, NSData* data, std::vector<uint8_t>& bytes)
{
  try
  {
    bytes = [copier copyData:data];
    return nil;
  }
  catch (const std::bad_alloc&)
  {
    return @"Not enough memory to copy the data";
  }
  catch (const std::length_error&)
  {
    return @"Data exceeds the maximum supported size";
  }
}

@implementation RiveCommandQueueFocusTraversalResult

- (instancetype)initWithMoved:(BOOL)moved
                   focusState:(RiveCommandQueueFocusState*)focusState
{
  self = [super init];
  if (self)
  {
    _moved = moved;
    _focusState = focusState;
  }
  return self;
}

@end

rive::DataType RiveViewModelInstanceDataTypeToCppType(
    RiveViewModelInstanceDataType type)
{
  switch (type)
  {
    case RiveViewModelInstanceDataTypeNone:
      return rive::DataType::none;
    case RiveViewModelInstanceDataTypeString:
      return rive::DataType::string;
    case RiveViewModelInstanceDataTypeNumber:
      return rive::DataType::number;
    case RiveViewModelInstanceDataTypeBoolean:
      return rive::DataType::boolean;
    case RiveViewModelInstanceDataTypeColor:
      return rive::DataType::color;
    case RiveViewModelInstanceDataTypeList:
      return rive::DataType::list;
    case RiveViewModelInstanceDataTypeEnum:
      return rive::DataType::enumType;
    case RiveViewModelInstanceDataTypeTrigger:
      return rive::DataType::trigger;
    case RiveViewModelInstanceDataTypeViewModel:
      return rive::DataType::viewModel;
    case RiveViewModelInstanceDataTypeInteger:
      return rive::DataType::integer;
    case RiveViewModelInstanceDataTypeSymbolListIndex:
      return rive::DataType::symbolListIndex;
    case RiveViewModelInstanceDataTypeAssetImage:
      return rive::DataType::assetImage;
    case RiveViewModelInstanceDataTypeAssetFont:
      return rive::DataType::assetFont;
    case RiveViewModelInstanceDataTypeAssetBlob:
      return rive::DataType::assetBlob;
    case RiveViewModelInstanceDataTypeArtboard:
      return rive::DataType::artboard;
    case RiveViewModelInstanceDataTypeInput:
      return rive::DataType::input;
    case RiveViewModelInstanceDataTypeAny:
      return rive::DataType::any;
  }
}

RiveViewModelInstanceDataType RiveViewModelInstanceDataTypeFromCpp(
    rive::DataType type)
{
  switch (type)
  {
    case rive::DataType::none:
      return RiveViewModelInstanceDataTypeNone;
    case rive::DataType::string:
      return RiveViewModelInstanceDataTypeString;
    case rive::DataType::number:
      return RiveViewModelInstanceDataTypeNumber;
    case rive::DataType::boolean:
      return RiveViewModelInstanceDataTypeBoolean;
    case rive::DataType::color:
      return RiveViewModelInstanceDataTypeColor;
    case rive::DataType::list:
      return RiveViewModelInstanceDataTypeList;
    case rive::DataType::enumType:
      return RiveViewModelInstanceDataTypeEnum;
    case rive::DataType::trigger:
      return RiveViewModelInstanceDataTypeTrigger;
    case rive::DataType::viewModel:
      return RiveViewModelInstanceDataTypeViewModel;
    case rive::DataType::integer:
      return RiveViewModelInstanceDataTypeInteger;
    case rive::DataType::symbolListIndex:
      return RiveViewModelInstanceDataTypeSymbolListIndex;
    case rive::DataType::assetImage:
      return RiveViewModelInstanceDataTypeAssetImage;
    case rive::DataType::assetFont:
      return RiveViewModelInstanceDataTypeAssetFont;
    case rive::DataType::assetBlob:
      return RiveViewModelInstanceDataTypeAssetBlob;
    case rive::DataType::artboard:
      return RiveViewModelInstanceDataTypeArtboard;
    case rive::DataType::input:
      return RiveViewModelInstanceDataTypeInput;
    case rive::DataType::any:
      return RiveViewModelInstanceDataTypeAny;
  }
}

static RiveFileAssetType RiveFileAssetTypeFromCpp(uint16_t cppType)
{
  if (cppType == rive::ImageAssetBase::typeKey)
    return RiveFileAssetTypeImage;
  if (cppType == rive::FontAssetBase::typeKey)
    return RiveFileAssetTypeFont;
  if (cppType == rive::AudioAssetBase::typeKey)
    return RiveFileAssetTypeAudio;
  if (cppType == rive::BlobAssetBase::typeKey)
    return RiveFileAssetTypeBlob;
  return RiveFileAssetTypeUnknown;
}

static rive::CommandQueue::PointerEvent RivePointerEventToCpp(
    int pointerId,
    CGPoint position,
    CGSize screenBounds,
    RiveConfigurationFit fit,
    RiveConfigurationAlignment alignment,
    float scaleFactor)
{
  rive::CommandQueue::PointerEvent cppEvent;
  cppEvent.fit = RiveConfigurationFitCppValue(fit);
  cppEvent.alignment = RiveConfigurationAlignmentCppValue(alignment);
  cppEvent.screenBounds = rive::Vec2D(screenBounds.width, screenBounds.height);
  cppEvent.position = rive::Vec2D(position.x, position.y);
  cppEvent.scaleFactor = scaleFactor;
  cppEvent.pointerId = pointerId;
  return cppEvent;
}

static rive::SemanticActionType RiveSemanticActionTypeToCpp(
    RiveSemanticActionType type)
{
  switch (type)
  {
    case RiveSemanticActionTypeTap:
      return rive::SemanticActionType::tap;
    case RiveSemanticActionTypeIncrease:
      return rive::SemanticActionType::increase;
    case RiveSemanticActionTypeDecrease:
      return rive::SemanticActionType::decrease;
    default:
      return rive::SemanticActionType::tap;
  }
}

/// Converts a bridge key to its named C++ counterpart.
static std::optional<rive::Key> RiveCommandQueueKeyToCpp(
    RiveCommandQueueKey key)
{
  switch (key)
  {
    case RiveCommandQueueKeySpace:
      return rive::Key::space;
    case RiveCommandQueueKeyApostrophe:
      return rive::Key::apostrophe;
    case RiveCommandQueueKeyComma:
      return rive::Key::comma;
    case RiveCommandQueueKeyMinus:
      return rive::Key::minus;
    case RiveCommandQueueKeyPeriod:
      return rive::Key::period;
    case RiveCommandQueueKeySlash:
      return rive::Key::slash;
    case RiveCommandQueueKeyKey0:
      return rive::Key::key0;
    case RiveCommandQueueKeyKey1:
      return rive::Key::key1;
    case RiveCommandQueueKeyKey2:
      return rive::Key::key2;
    case RiveCommandQueueKeyKey3:
      return rive::Key::key3;
    case RiveCommandQueueKeyKey4:
      return rive::Key::key4;
    case RiveCommandQueueKeyKey5:
      return rive::Key::key5;
    case RiveCommandQueueKeyKey6:
      return rive::Key::key6;
    case RiveCommandQueueKeyKey7:
      return rive::Key::key7;
    case RiveCommandQueueKeyKey8:
      return rive::Key::key8;
    case RiveCommandQueueKeyKey9:
      return rive::Key::key9;
    case RiveCommandQueueKeySemicolon:
      return rive::Key::semicolon;
    case RiveCommandQueueKeyEqual:
      return rive::Key::equal;
    case RiveCommandQueueKeyA:
      return rive::Key::a;
    case RiveCommandQueueKeyB:
      return rive::Key::b;
    case RiveCommandQueueKeyC:
      return rive::Key::c;
    case RiveCommandQueueKeyD:
      return rive::Key::d;
    case RiveCommandQueueKeyE:
      return rive::Key::e;
    case RiveCommandQueueKeyF:
      return rive::Key::f;
    case RiveCommandQueueKeyG:
      return rive::Key::g;
    case RiveCommandQueueKeyH:
      return rive::Key::h;
    case RiveCommandQueueKeyI:
      return rive::Key::i;
    case RiveCommandQueueKeyJ:
      return rive::Key::j;
    case RiveCommandQueueKeyK:
      return rive::Key::k;
    case RiveCommandQueueKeyL:
      return rive::Key::l;
    case RiveCommandQueueKeyM:
      return rive::Key::m;
    case RiveCommandQueueKeyN:
      return rive::Key::n;
    case RiveCommandQueueKeyO:
      return rive::Key::o;
    case RiveCommandQueueKeyP:
      return rive::Key::p;
    case RiveCommandQueueKeyQ:
      return rive::Key::q;
    case RiveCommandQueueKeyR:
      return rive::Key::r;
    case RiveCommandQueueKeyS:
      return rive::Key::s;
    case RiveCommandQueueKeyT:
      return rive::Key::t;
    case RiveCommandQueueKeyU:
      return rive::Key::u;
    case RiveCommandQueueKeyV:
      return rive::Key::v;
    case RiveCommandQueueKeyW:
      return rive::Key::w;
    case RiveCommandQueueKeyX:
      return rive::Key::x;
    case RiveCommandQueueKeyY:
      return rive::Key::y;
    case RiveCommandQueueKeyZ:
      return rive::Key::z;
    case RiveCommandQueueKeyLeftBracket:
      return rive::Key::leftBracket;
    case RiveCommandQueueKeyBackslash:
      return rive::Key::backslash;
    case RiveCommandQueueKeyRightBracket:
      return rive::Key::rightBracket;
    case RiveCommandQueueKeyGraveAccent:
      return rive::Key::graveAccent;
    case RiveCommandQueueKeyWorld1:
      return rive::Key::world1;
    case RiveCommandQueueKeyWorld2:
      return rive::Key::world2;
    case RiveCommandQueueKeyEscape:
      return rive::Key::escape;
    case RiveCommandQueueKeyEnter:
      return rive::Key::enter;
    case RiveCommandQueueKeyTab:
      return rive::Key::tab;
    case RiveCommandQueueKeyBackspace:
      return rive::Key::backspace;
    case RiveCommandQueueKeyInsert:
      return rive::Key::insert;
    case RiveCommandQueueKeyDeleteKey:
      return rive::Key::deleteKey;
    case RiveCommandQueueKeyRight:
      return rive::Key::right;
    case RiveCommandQueueKeyLeft:
      return rive::Key::left;
    case RiveCommandQueueKeyDown:
      return rive::Key::down;
    case RiveCommandQueueKeyUp:
      return rive::Key::up;
    case RiveCommandQueueKeyPageUp:
      return rive::Key::pageUp;
    case RiveCommandQueueKeyPageDown:
      return rive::Key::pageDown;
    case RiveCommandQueueKeyHome:
      return rive::Key::home;
    case RiveCommandQueueKeyEnd:
      return rive::Key::end;
    case RiveCommandQueueKeyCapsLock:
      return rive::Key::capsLock;
    case RiveCommandQueueKeyScrollLock:
      return rive::Key::scrollLock;
    case RiveCommandQueueKeyNumLock:
      return rive::Key::numLock;
    case RiveCommandQueueKeyPrintScreen:
      return rive::Key::printScreen;
    case RiveCommandQueueKeyPause:
      return rive::Key::pause;
    case RiveCommandQueueKeyF1:
      return rive::Key::f1;
    case RiveCommandQueueKeyF2:
      return rive::Key::f2;
    case RiveCommandQueueKeyF3:
      return rive::Key::f3;
    case RiveCommandQueueKeyF4:
      return rive::Key::f4;
    case RiveCommandQueueKeyF5:
      return rive::Key::f5;
    case RiveCommandQueueKeyF6:
      return rive::Key::f6;
    case RiveCommandQueueKeyF7:
      return rive::Key::f7;
    case RiveCommandQueueKeyF8:
      return rive::Key::f8;
    case RiveCommandQueueKeyF9:
      return rive::Key::f9;
    case RiveCommandQueueKeyF10:
      return rive::Key::f10;
    case RiveCommandQueueKeyF11:
      return rive::Key::f11;
    case RiveCommandQueueKeyF12:
      return rive::Key::f12;
    case RiveCommandQueueKeyF13:
      return rive::Key::f13;
    case RiveCommandQueueKeyF14:
      return rive::Key::f14;
    case RiveCommandQueueKeyF15:
      return rive::Key::f15;
    case RiveCommandQueueKeyF16:
      return rive::Key::f16;
    case RiveCommandQueueKeyF17:
      return rive::Key::f17;
    case RiveCommandQueueKeyF18:
      return rive::Key::f18;
    case RiveCommandQueueKeyF19:
      return rive::Key::f19;
    case RiveCommandQueueKeyF20:
      return rive::Key::f20;
    case RiveCommandQueueKeyF21:
      return rive::Key::f21;
    case RiveCommandQueueKeyF22:
      return rive::Key::f22;
    case RiveCommandQueueKeyF23:
      return rive::Key::f23;
    case RiveCommandQueueKeyF24:
      return rive::Key::f24;
    case RiveCommandQueueKeyF25:
      return rive::Key::f25;
    case RiveCommandQueueKeyKp0:
      return rive::Key::kp0;
    case RiveCommandQueueKeyKp1:
      return rive::Key::kp1;
    case RiveCommandQueueKeyKp2:
      return rive::Key::kp2;
    case RiveCommandQueueKeyKp3:
      return rive::Key::kp3;
    case RiveCommandQueueKeyKp4:
      return rive::Key::kp4;
    case RiveCommandQueueKeyKp5:
      return rive::Key::kp5;
    case RiveCommandQueueKeyKp6:
      return rive::Key::kp6;
    case RiveCommandQueueKeyKp7:
      return rive::Key::kp7;
    case RiveCommandQueueKeyKp8:
      return rive::Key::kp8;
    case RiveCommandQueueKeyKp9:
      return rive::Key::kp9;
    case RiveCommandQueueKeyKpDecimal:
      return rive::Key::kpDecimal;
    case RiveCommandQueueKeyKpDivide:
      return rive::Key::kpDivide;
    case RiveCommandQueueKeyKpMultiply:
      return rive::Key::kpMultiply;
    case RiveCommandQueueKeyKpSubtract:
      return rive::Key::kpSubtract;
    case RiveCommandQueueKeyKpAdd:
      return rive::Key::kpAdd;
    case RiveCommandQueueKeyKpEnter:
      return rive::Key::kpEnter;
    case RiveCommandQueueKeyKpEqual:
      return rive::Key::kpEqual;
    case RiveCommandQueueKeyLeftShift:
      return rive::Key::leftShift;
    case RiveCommandQueueKeyLeftControl:
      return rive::Key::leftControl;
    case RiveCommandQueueKeyLeftAlt:
      return rive::Key::leftAlt;
    case RiveCommandQueueKeyLeftSuper:
      return rive::Key::leftSuper;
    case RiveCommandQueueKeyRightShift:
      return rive::Key::rightShift;
    case RiveCommandQueueKeyRightControl:
      return rive::Key::rightControl;
    case RiveCommandQueueKeyRightAlt:
      return rive::Key::rightAlt;
    case RiveCommandQueueKeyRightSuper:
      return rive::Key::rightSuper;
    case RiveCommandQueueKeyMenu:
      return rive::Key::menu;
  }
    // There is no C++ unknown key; never substitute a different input
    // event.
#if DEBUG
  NSCAssert(NO, @"Unrecognized command queue key: %u", (unsigned)key);
#endif
  return std::nullopt;
}

/// Converts each modifier independently of its underlying bit position.
static rive::KeyModifiers RiveCommandQueueKeyModifiersToCpp(
    RiveCommandQueueKeyModifiers modifiers)
{
  auto result = rive::KeyModifiers::none;
  if (modifiers & RiveCommandQueueKeyModifiersShift)
    result = result | rive::KeyModifiers::shift;
  if (modifiers & RiveCommandQueueKeyModifiersControl)
    result = result | rive::KeyModifiers::ctrl;
  if (modifiers & RiveCommandQueueKeyModifiersAlt)
    result = result | rive::KeyModifiers::alt;
  if (modifiers & RiveCommandQueueKeyModifiersMeta)
    result = result | rive::KeyModifiers::meta;
  return result;
}

/// Converts a bridge direction to its named C++ counterpart.
static std::optional<rive::Direction> RiveCommandQueueFocusDirectionToCpp(
    RiveCommandQueueFocusDirection direction)
{
  switch (direction)
  {
    case RiveCommandQueueFocusDirectionLeft:
      return rive::Direction::left;
    case RiveCommandQueueFocusDirectionRight:
      return rive::Direction::right;
    case RiveCommandQueueFocusDirectionUp:
      return rive::Direction::up;
    case RiveCommandQueueFocusDirectionDown:
      return rive::Direction::down;
  }
#if DEBUG
  NSCAssert(
      NO,
      @"Unrecognized command queue focus direction: %u",
      (unsigned)direction);
#endif
  return std::nullopt;
}

#if RIVE_APPLE_TESTING
// Internal test hooks exercise the production conversions without exposing C++
// types in the Objective-C command queue header.
std::optional<rive::Key> RiveCommandQueueKeyToCppForTesting(
    RiveCommandQueueKey key)
{
  return RiveCommandQueueKeyToCpp(key);
}

rive::KeyModifiers RiveCommandQueueKeyModifiersToCppForTesting(
    RiveCommandQueueKeyModifiers modifiers)
{
  return RiveCommandQueueKeyModifiersToCpp(modifiers);
}

std::optional<rive::Direction> RiveCommandQueueFocusDirectionToCppForTesting(
    RiveCommandQueueFocusDirection direction)
{
  return RiveCommandQueueFocusDirectionToCpp(direction);
}
#endif

static RiveSemanticRole RiveSemanticRoleFromCpp(uint32_t role)
{
  switch ((rive::SemanticRole)role)
  {
    case rive::SemanticRole::none:
      return RiveSemanticRoleNone;
    case rive::SemanticRole::button:
      return RiveSemanticRoleButton;
    case rive::SemanticRole::link:
      return RiveSemanticRoleLink;
    case rive::SemanticRole::checkbox:
      return RiveSemanticRoleCheckbox;
    case rive::SemanticRole::switchControl:
      return RiveSemanticRoleSwitchControl;
    case rive::SemanticRole::slider:
      return RiveSemanticRoleSlider;
    case rive::SemanticRole::textField:
      return RiveSemanticRoleTextField;
    case rive::SemanticRole::text:
      return RiveSemanticRoleText;
    case rive::SemanticRole::image:
      return RiveSemanticRoleImage;
    case rive::SemanticRole::group:
      return RiveSemanticRoleGroup;
    case rive::SemanticRole::list:
      return RiveSemanticRoleList;
    case rive::SemanticRole::listItem:
      return RiveSemanticRoleListItem;
    case rive::SemanticRole::tab:
      return RiveSemanticRoleTab;
    case rive::SemanticRole::tabList:
      return RiveSemanticRoleTabList;
    case rive::SemanticRole::dialog:
      return RiveSemanticRoleDialog;
    case rive::SemanticRole::alertDialog:
      return RiveSemanticRoleAlertDialog;
    case rive::SemanticRole::radioGroup:
      return RiveSemanticRoleRadioGroup;
    case rive::SemanticRole::radioButton:
      return RiveSemanticRoleRadioButton;
  }
  return RiveSemanticRoleNone;
}

static RiveSemanticTrait RiveSemanticTraitFromCpp(uint32_t flags)
{
  RiveSemanticTrait out = RiveSemanticTraitNone;
  if (hasSemanticTrait(flags, rive::SemanticTrait::Expandable))
    out |= RiveSemanticTraitExpandable;
  if (hasSemanticTrait(flags, rive::SemanticTrait::Selectable))
    out |= RiveSemanticTraitSelectable;
  if (hasSemanticTrait(flags, rive::SemanticTrait::Checkable))
    out |= RiveSemanticTraitCheckable;
  if (hasSemanticTrait(flags, rive::SemanticTrait::Toggleable))
    out |= RiveSemanticTraitToggleable;
  if (hasSemanticTrait(flags, rive::SemanticTrait::Requirable))
    out |= RiveSemanticTraitRequirable;
  if (hasSemanticTrait(flags, rive::SemanticTrait::Enablable))
    out |= RiveSemanticTraitEnablable;
  if (hasSemanticTrait(flags, rive::SemanticTrait::Focusable))
    out |= RiveSemanticTraitFocusable;
  return out;
}

static RiveSemanticState RiveSemanticStateFromCpp(uint32_t flags)
{
  RiveSemanticState out = RiveSemanticStateNone;
  if (hasSemanticState(flags, rive::SemanticState::Expanded))
    out |= RiveSemanticStateExpanded;
  if (hasSemanticState(flags, rive::SemanticState::Selected))
    out |= RiveSemanticStateSelected;
  // Check state is a single two-bit field rather than two flags, so the two
  // Obj-C bits are mutually exclusive by construction. Testing them
  // individually could previously report checked and mixed together.
  switch (rive::checkStateOf(flags))
  {
    case rive::SemanticCheckState::Checked:
      out |= RiveSemanticStateChecked;
      break;
    case rive::SemanticCheckState::Mixed:
      out |= RiveSemanticStateMixed;
      break;
    case rive::SemanticCheckState::Unchecked:
      break;
  }
  if (hasSemanticState(flags, rive::SemanticState::Toggled))
    out |= RiveSemanticStateToggled;
  if (hasSemanticState(flags, rive::SemanticState::Required))
    out |= RiveSemanticStateRequired;
  if (hasSemanticState(flags, rive::SemanticState::Disabled))
    out |= RiveSemanticStateDisabled;
  if (hasSemanticState(flags, rive::SemanticState::Focused))
    out |= RiveSemanticStateFocused;
  if (hasSemanticState(flags, rive::SemanticState::Hidden))
    out |= RiveSemanticStateHidden;
  if (hasSemanticState(flags, rive::SemanticState::LiveRegion))
    out |= RiveSemanticStateLiveRegion;
  if (hasSemanticState(flags, rive::SemanticState::ReadOnly))
    out |= RiveSemanticStateReadOnly;
  if (hasSemanticState(flags, rive::SemanticState::Modal))
    out |= RiveSemanticStateModal;
  if (hasSemanticState(flags, rive::SemanticState::Obscured))
    out |= RiveSemanticStateObscured;
  if (hasSemanticState(flags, rive::SemanticState::Multiline))
    out |= RiveSemanticStateMultiline;
  return out;
}

static RiveSemanticsDiffNode* RiveSemanticsDiffNodeFromCpp(
    const rive::SemanticsDiffNode& node)
{
  return [[RiveSemanticsDiffNode alloc]
        initWithID:node.id
              role:RiveSemanticRoleFromCpp(node.role)
             label:[NSString stringWithUTF8String:node.label.c_str()]
             value:[NSString stringWithUTF8String:node.value.c_str()]
              hint:[NSString stringWithUTF8String:node.hint.c_str()]
        stateFlags:RiveSemanticStateFromCpp(node.stateFlags)
        traitFlags:RiveSemanticTraitFromCpp(node.traitFlags)
      headingLevel:node.headingLevel
              minX:node.minX
              minY:node.minY
              maxX:node.maxX
              maxY:node.maxY
          parentID:node.parentId
      siblingIndex:node.siblingIndex];
}

static NSArray<RiveSemanticsDiffNode*>* RiveSemanticsDiffNodeArrayFromCpp(
    const std::vector<rive::SemanticsDiffNode>& nodes)
{
  NSMutableArray* array = [NSMutableArray arrayWithCapacity:nodes.size()];
  for (const auto& node : nodes)
  {
    [array addObject:RiveSemanticsDiffNodeFromCpp(node)];
  }
  return array;
}

static RiveSemanticsDiff* RiveSemanticsDiffFromCpp(
    const rive::SemanticsDiff& diff)
{
  NSMutableArray<NSNumber*>* removed = [NSMutableArray
      arrayWithCapacity:diff.removed.size()];
  for (uint32_t nodeID : diff.removed)
  {
    [removed addObject:@(nodeID)];
  }

  NSMutableArray<RiveSemanticsChildrenUpdate*>*
      childrenUpdated = [NSMutableArray
          arrayWithCapacity:diff.childrenUpdated.size()];
  for (const auto& update : diff.childrenUpdated)
  {
    NSMutableArray<NSNumber*>* childIDs = [NSMutableArray
        arrayWithCapacity:update.childIds.size()];
    for (uint32_t childID : update.childIds)
    {
      [childIDs addObject:@(childID)];
    }
    [childrenUpdated addObject:[[RiveSemanticsChildrenUpdate alloc]
                                   initWithParentID:update.parentId
                                           childIDs:childIDs]];
  }

  NSMutableArray<RiveSemanticsBoundsUpdate*>* updatedGeometry = [NSMutableArray
      arrayWithCapacity:diff.updatedGeometry.size()];
  for (const auto& bounds : diff.updatedGeometry)
  {
    [updatedGeometry
        addObject:[[RiveSemanticsBoundsUpdate alloc] initWithID:bounds.id
                                                           minX:bounds.minX
                                                           minY:bounds.minY
                                                           maxX:bounds.maxX
                                                           maxY:bounds.maxY]];
  }

  return [[RiveSemanticsDiff alloc]
      initWithFrameNumber:diff.frameNumber
              treeVersion:diff.treeVersion
                   rootID:diff.rootId
                  removed:removed
                    added:RiveSemanticsDiffNodeArrayFromCpp(diff.added)
                    moved:RiveSemanticsDiffNodeArrayFromCpp(diff.moved)
          childrenUpdated:childrenUpdated
          updatedSemantic:RiveSemanticsDiffNodeArrayFromCpp(
                              diff.updatedSemantic)
          updatedGeometry:updatedGeometry];
}

// MARK: - Internal Artboard Listener Implementation

namespace
{
/**
 * @class _ArtboardListener
 *
 * Internal C++ implementation of the Rive artboard listener that bridges
 * between the C++ command queue system and a single Objective-C observer.
 *
 * This class implements the rive::CommandQueue::ArtboardListener interface
 * and forwards events to a single Objective-C observer.
 */
class _ArtboardListener : public rive::CommandQueue::ArtboardListener
{
public:
  /**
   * Constructs a new artboard listener with the specified observer.
   *
   * @param observer The Objective-C observer that will receive artboard
   * events. The observer is held as a weak reference to avoid retain cycles.
   */
  _ArtboardListener(id<RiveArtboardListener> observer) { _observer = observer; }

  /**
   * Called when an artboard encounters an error during operations.
   *
   * This method is invoked by the C++ command queue when an artboard
   * operation fails. It converts the C++ error data to Objective-C objects
   * and forwards the event to the registered observer.
   *
   * @param handle The artboard handle that encountered the error.
   * @param requestId The unique identifier for the request that failed.
   * @param error A string describing the error that occurred.
   */
  virtual void onArtboardError(
      const rive::ArtboardHandle handle,
      uint64_t requestId,
      std::string error) override;

  virtual void onArtboardDeleted(
      const rive::ArtboardHandle handle, uint64_t requestId) override;

  /**
   * Called when state machine names are listed for an artboard.
   *
   * This method is invoked by the C++ command queue when a state machine
   * names request completes. It converts the C++ data to Objective-C objects
   * and forwards the event to the registered observer.
   *
   * @param handle The artboard handle that was queried.
   * @param requestId The unique identifier for the request that completed.
   * @param stateMachineNames Vector of state machine names from the C++
   * runtime.
   */
  virtual void onStateMachinesListed(
      const rive::ArtboardHandle handle,
      uint64_t requestId,
      std::vector<std::string> stateMachineNames) override;

  /**
   * Called when a state machine has been successfully instantiated from an
   * artboard.
   *
   * @param handle The artboard handle the state machine was instantiated
   *               from.
   * @param requestId The identifier of the instantiation request.
   * @param stateMachineHandle The handle of the newly instantiated state
   *                           machine.
   */
  virtual void onStateMachineInstantiated(
      const rive::ArtboardHandle handle,
      uint64_t requestId,
      rive::StateMachineHandle stateMachineHandle) override;

  /**
   * Called when default view model information is received for an artboard.
   *
   * This method is invoked by the C++ command queue when a default view model
   * info request completes. It converts the C++ data to Objective-C objects
   * and forwards the event to the registered observer.
   *
   * @param handle The artboard handle that was queried.
   * @param requestId The unique identifier for the request that completed.
   * @param info The default view model and instance names from the C++
   * runtime, or std::nullopt if the artboard has no default view model.
   */
  virtual void onDefaultViewModelInfoReceived(
      const rive::ArtboardHandle handle,
      uint64_t requestId,
      std::optional<rive::CommandQueue::DefaultViewModelInfo> info) override;

  virtual void onArtboardVolumeReceived(
      const rive::ArtboardHandle handle,
      uint64_t requestId,
      float volume) override;

  virtual void onArtboardSizeReceived(
      const rive::ArtboardHandle handle,
      uint64_t requestId,
      float width,
      float height) override;

private:
  __weak id<RiveArtboardListener> _observer;
};
} // namespace

void _ArtboardListener::onArtboardError(
    const rive::ArtboardHandle handle, uint64_t requestId, std::string error)
{
  if (_observer)
  {
    [_observer onArtboardError:reinterpret_cast<uint64_t>(handle)
                     requestID:requestId
                       message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _ArtboardListener::onArtboardDeleted(
    const rive::ArtboardHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onArtboardDeleted:reinterpret_cast<uint64_t>(handle)
                       requestID:requestId];
  }
}

void _ArtboardListener::onStateMachinesListed(
    const rive::ArtboardHandle handle,
    uint64_t requestId,
    std::vector<std::string> stateMachineNames)
{
  if (_observer)
  {
    NSMutableArray<NSString*>* names = [NSMutableArray
        arrayWithCapacity:stateMachineNames.size()];
    for (const auto& name : stateMachineNames)
    {
      [names addObject:[NSString stringWithUTF8String:name.c_str()]];
    }
    [_observer onStateMachineNamesListed:reinterpret_cast<uint64_t>(handle)
                                   names:names
                               requestID:requestId];
  }
}

void _ArtboardListener::onStateMachineInstantiated(
    const rive::ArtboardHandle handle,
    uint64_t requestId,
    rive::StateMachineHandle stateMachineHandle)
{
  if (_observer)
  {
    [_observer onStateMachineInstantiated:reinterpret_cast<uint64_t>(handle)
                                requestID:requestId
                       stateMachineHandle:reinterpret_cast<uint64_t>(
                                              stateMachineHandle)];
  }
}

void _ArtboardListener::onDefaultViewModelInfoReceived(
    const rive::ArtboardHandle handle,
    uint64_t requestId,
    std::optional<rive::CommandQueue::DefaultViewModelInfo> info)
{
  if (!info)
  {
    // iOS reports a missing default view model as an error until its public
    // API returns an optional.
    onArtboardError(
        handle,
        requestId,
        "Could not find default view model for artboard when getting "
        "default view model info");
    return;
  }
  if (_observer)
  {
    NSString* viewModelNameObjC = [NSString
        stringWithUTF8String:info->viewModelName.c_str()];
    NSString* instanceNameObjC = [NSString
        stringWithUTF8String:info->instanceName.c_str()];
    [_observer onDefaultViewModelInfoReceived:reinterpret_cast<uint64_t>(handle)
                                    requestID:requestId
                                viewModelName:viewModelNameObjC
                                 instanceName:instanceNameObjC];
  }
}

void _ArtboardListener::onArtboardVolumeReceived(
    const rive::ArtboardHandle handle, uint64_t requestId, float volume)
{
  if (_observer)
  {
    [_observer onArtboardVolumeReceived:reinterpret_cast<uint64_t>(handle)
                              requestID:requestId
                                 volume:volume];
  }
}

void _ArtboardListener::onArtboardSizeReceived(
    const rive::ArtboardHandle handle,
    uint64_t requestId,
    float width,
    float height)
{
  if (_observer)
  {
    [_observer onArtboardSizeReceived:reinterpret_cast<uint64_t>(handle)
                            requestID:requestId
                                width:width
                               height:height];
  }
}

namespace
{
class _StateMachineListener : public rive::CommandQueue::StateMachineListener
{
public:
  _StateMachineListener(id<RiveStateMachineListener> observer)
  {
    _observer = observer;
  }

  virtual void onStateMachineError(
      const rive::StateMachineHandle handle,
      uint64_t requestId,
      std::string error) override;

  virtual void onStateMachineDeleted(
      const rive::StateMachineHandle handle, uint64_t requestId) override;

  virtual void onStateMachineSettled(
      const rive::StateMachineHandle handle, uint64_t requestId) override;

  virtual void onViewModelInstanceReceived(
      const rive::StateMachineHandle stateMachineHandle,
      uint64_t requestId,
      rive::ViewModelInstanceHandle viewModelInstanceHandle) override;

  virtual void onSemanticsDiffReceived(
      const rive::StateMachineHandle handle,
      uint64_t requestId,
      rive::SemanticsDiff diff) override;

  virtual void onHasFocusNodesReceived(
      const rive::StateMachineHandle handle,
      uint64_t requestId,
      bool hasFocusNodes) override;

  virtual void onFocusStateReceived(
      const rive::StateMachineHandle handle,
      uint64_t requestId,
      rive::CommandQueue::FocusState focusState) override;

  virtual void onPointerLockWanted(
      const rive::StateMachineHandle handle,
      bool wanted,
      int pointerId) override;

private:
  __weak id<RiveStateMachineListener> _observer;
};
} // namespace

void _StateMachineListener::onStateMachineError(
    const rive::StateMachineHandle handle,
    uint64_t requestId,
    std::string error)
{
  if (_observer)
  {
    [_observer
        onStateMachineError:reinterpret_cast<uint64_t>(handle)
                  requestID:requestId
                    message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _StateMachineListener::onStateMachineDeleted(
    const rive::StateMachineHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onStateMachineDeleted:reinterpret_cast<uint64_t>(handle)
                           requestID:requestId];
  }
}

void _StateMachineListener::onStateMachineSettled(
    const rive::StateMachineHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onStateMachineSettled:reinterpret_cast<uint64_t>(handle)
                           requestID:requestId];
  }
}

void _StateMachineListener::onViewModelInstanceReceived(
    const rive::StateMachineHandle stateMachineHandle,
    uint64_t requestId,
    rive::ViewModelInstanceHandle viewModelInstanceHandle)
{
  if (_observer)
  {
    [_observer onViewModelInstanceReceived:reinterpret_cast<uint64_t>(
                                               stateMachineHandle)
                                 requestID:requestId
                   viewModelInstanceHandle:reinterpret_cast<uint64_t>(
                                               viewModelInstanceHandle)];
  }
}

void _StateMachineListener::onSemanticsDiffReceived(
    const rive::StateMachineHandle handle,
    uint64_t requestId,
    rive::SemanticsDiff diff)
{
  if (_observer)
  {
    RiveSemanticsDiff* objcDiff = RiveSemanticsDiffFromCpp(diff);
    [_observer onSemanticsDiffReceived:reinterpret_cast<uint64_t>(handle)
                             requestID:requestId
                                  diff:objcDiff];
  }
}

void _StateMachineListener::onHasFocusNodesReceived(
    const rive::StateMachineHandle handle,
    uint64_t requestId,
    bool hasFocusNodes)
{
  if (_observer)
  {
    [_observer onHasFocusNodesReceived:reinterpret_cast<uint64_t>(handle)
                             requestID:requestId
                         hasFocusNodes:hasFocusNodes];
  }
}

void _StateMachineListener::onFocusStateReceived(
    const rive::StateMachineHandle handle,
    uint64_t requestId,
    rive::CommandQueue::FocusState focusState)
{
  if (_observer)
  {
    RiveCommandQueueFocusState* objcFocusState = [[RiveCommandQueueFocusState
        alloc] initWithHasFocus:focusState.hasFocus
           expectsKeyboardInput:focusState.expectsKeyboardInput];
    [_observer onFocusStateReceived:reinterpret_cast<uint64_t>(handle)
                          requestID:requestId
                         focusState:objcFocusState];
  }
}

void _StateMachineListener::onPointerLockWanted(
    const rive::StateMachineHandle handle, bool wanted, int pointerId)
{
  [_observer onPointerLockWanted:reinterpret_cast<uint64_t>(handle)
                          wanted:wanted];
}

// MARK: - Internal File Listener Implementation

namespace
{
/**
 * @class _FileListener
 *
 * Internal C++ implementation of the Rive file listener that bridges
 * between the C++ command queue system and a single Objective-C observer.
 *
 * This class implements the rive::CommandQueue::FileListener interface
 * and forwards events to a single Objective-C observer.
 */
class _FileListener : public rive::CommandQueue::FileListener
{
public:
  /**
   * Constructs a new file listener with the specified observer.
   *
   * @param observer The Objective-C observer that will receive file events.
   *                 The observer is held as a weak reference to avoid retain
   *                 cycles.
   */
  _FileListener(id<RiveFileListener> observer) { _observer = observer; }

  /**
   * Called when a file loading operation encounters an error.
   *
   * @param handle The file handle that was being loaded
   * @param requestId The identifier of the failed request
   * @param error A string describing the error that occurred
   */
  virtual void onFileError(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::string error) override;

  /**
   * Called when a file is successfully loaded by the command server.
   *
   * @param handle The unique identifier of the loaded file
   * @param requestId The identifier of the loading request
   */
  virtual void onFileLoaded(
      const rive::FileHandle handle, uint64_t requestId) override;

  /**
   * Called when a file is deleted from the command server.
   *
   * @param handle The unique identifier of the deleted file
   * @param requestId The identifier of the deletion request
   */
  virtual void onFileDeleted(
      const rive::FileHandle handle, uint64_t requestId) override;

  /**
   * Called when an artboard has been successfully instantiated from a file.
   *
   * @param handle The file handle the artboard was instantiated from
   * @param requestId The identifier of the instantiation request
   * @param artboardHandle The handle of the newly instantiated artboard
   */
  virtual void onArtboardInstantiated(
      const rive::FileHandle handle,
      uint64_t requestId,
      rive::ArtboardHandle artboardHandle) override;

  /**
   * Called when a view model instance has been successfully instantiated
   * from a file.
   *
   * @param handle The file handle the instance was instantiated from
   * @param requestId The identifier of the instantiation request
   * @param viewModelInstanceHandle The handle of the newly instantiated view
   *                                model instance
   */
  virtual void onViewModelInstanceInstantiated(
      const rive::FileHandle handle,
      uint64_t requestId,
      rive::ViewModelInstanceHandle viewModelInstanceHandle) override;

  /**
   * Called when artboard names are listed for a file.
   *
   * @param handle The unique identifier of the file
   * @param requestId The identifier of the listing request
   * @param artboardNames Vector of artboard names in the file
   */
  virtual void onArtboardsListed(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::vector<std::string> artboardNames) override;

  /**
   * Called when view model names are listed for a file.
   *
   * @param handle The unique identifier of the file
   * @param requestId The identifier of the listing request
   * @param viewModelNames Vector of view model names in the file
   */
  virtual void onViewModelsListed(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::vector<std::string> viewModelNames) override;

  /**
   * Called when global view model names are listed for a file.
   *
   * @param handle The unique identifier of the file
   * @param requestId The identifier of the listing request
   * @param globalViewModelNames Vector of global view model names in the file
   */
  virtual void onGlobalViewModelNamesListed(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::vector<std::string> globalViewModelNames) override;

  /**
   * Called when view model instance names are listed for a file.
   *
   * @param handle The unique identifier of the file
   * @param requestId The identifier of the listing request
   * @param viewModelName The name of the view model
   * @param instanceNames Vector of view model instance names
   */
  virtual void onViewModelInstanceNamesListed(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::string viewModelName,
      std::vector<std::string> instanceNames) override;

  /**
   * Called when view model properties are listed for a file.
   *
   * @param handle The unique identifier of the file
   * @param requestId The identifier of the listing request
   * @param viewModelName The name of the view model
   * @param properties Vector of view model property data
   */
  virtual void onViewModelPropertiesListed(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::string viewModelName,
      std::vector<rive::CommandQueue::FileListener::ViewModelPropertyData>
          properties) override;

  /**
   * Called when view model enums are listed for a file.
   *
   * @param handle The unique identifier of the file
   * @param requestId The identifier of the listing request
   * @param enums Vector of view model enum data
   */
  virtual void onViewModelEnumsListed(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::vector<rive::ViewModelEnum> enums) override;

  virtual void onFileAssetsListed(
      const rive::FileHandle handle,
      uint64_t requestId,
      std::vector<rive::CommandQueue::FileListener::FileAssetData> assets)
      override;

private:
  __weak id<RiveFileListener> _observer;
};
} // namespace

void _FileListener::onFileError(
    const rive::FileHandle handle, uint64_t requestId, std::string error)
{
  if (_observer)
  {
    [_observer onFileError:reinterpret_cast<uint64_t>(handle)
                 requestID:requestId
                   message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _FileListener::onFileLoaded(
    const rive::FileHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onFileLoaded:reinterpret_cast<uint64_t>(handle)
                  requestID:reinterpret_cast<uint64_t>(requestId)];
  }
}

void _FileListener::onFileDeleted(
    const rive::FileHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onFileDeleted:reinterpret_cast<uint64_t>(handle)
                   requestID:reinterpret_cast<uint64_t>(requestId)];
  }
}

void _FileListener::onArtboardInstantiated(
    const rive::FileHandle handle,
    uint64_t requestId,
    rive::ArtboardHandle artboardHandle)
{
  if (_observer)
  {
    [_observer
        onArtboardInstantiated:reinterpret_cast<uint64_t>(handle)
                     requestID:requestId
                artboardHandle:reinterpret_cast<uint64_t>(artboardHandle)];
  }
}

void _FileListener::onViewModelInstanceInstantiated(
    const rive::FileHandle handle,
    uint64_t requestId,
    rive::ViewModelInstanceHandle viewModelInstanceHandle)
{
  if (_observer)
  {
    [_observer
        onViewModelInstanceInstantiated:reinterpret_cast<uint64_t>(handle)
                              requestID:requestId
                viewModelInstanceHandle:reinterpret_cast<uint64_t>(
                                            viewModelInstanceHandle)];
  }
}

void _FileListener::onArtboardsListed(
    const rive::FileHandle handle,
    uint64_t requestId,
    std::vector<std::string> artboardNames)
{
  if (_observer)
  {
    NSMutableArray<NSString*>* names = [NSMutableArray
        arrayWithCapacity:artboardNames.size()];
    for (const auto& name : artboardNames)
    {
      [names addObject:[NSString stringWithUTF8String:name.c_str()]];
    }

    [_observer onArtboardsListed:reinterpret_cast<uint64_t>(handle)
                       requestID:requestId
                           names:names];
  }
}

void _FileListener::onViewModelsListed(
    const rive::FileHandle handle,
    uint64_t requestId,
    std::vector<std::string> viewModelNames)
{
  if (_observer)
  {
    NSMutableArray<NSString*>* names = [NSMutableArray
        arrayWithCapacity:viewModelNames.size()];
    for (const auto& name : viewModelNames)
    {
      [names addObject:[NSString stringWithUTF8String:name.c_str()]];
    }

    [_observer onViewModelsListed:reinterpret_cast<uint64_t>(handle)
                        requestID:requestId
                            names:names];
  }
}

void _FileListener::onGlobalViewModelNamesListed(
    const rive::FileHandle handle,
    uint64_t requestId,
    std::vector<std::string> globalViewModelNames)
{
  if (_observer)
  {
    NSMutableArray<NSString*>* names = [NSMutableArray
        arrayWithCapacity:globalViewModelNames.size()];
    for (const auto& name : globalViewModelNames)
    {
      [names addObject:[NSString stringWithUTF8String:name.c_str()]];
    }

    [_observer onGlobalViewModelsListed:reinterpret_cast<uint64_t>(handle)
                              requestID:requestId
                                  names:names];
  }
}

void _FileListener::onViewModelInstanceNamesListed(
    const rive::FileHandle handle,
    uint64_t requestId,
    std::string viewModelName,
    std::vector<std::string> instanceNames)
{
  if (_observer)
  {
    NSMutableArray<NSString*>* names = [NSMutableArray
        arrayWithCapacity:instanceNames.size()];
    for (const auto& name : instanceNames)
    {
      [names addObject:[NSString stringWithUTF8String:name.c_str()]];
    }

    NSString* nsViewModelName = [NSString
        stringWithUTF8String:viewModelName.c_str()];
    [_observer onViewModelInstanceNamesListed:reinterpret_cast<uint64_t>(handle)
                                    requestID:requestId
                                viewModelName:nsViewModelName
                                        names:names];
  }
}

void _FileListener::onViewModelPropertiesListed(
    const rive::FileHandle handle,
    uint64_t requestId,
    std::string viewModelName,
    std::vector<rive::CommandQueue::FileListener::ViewModelPropertyData>
        properties)
{
  if (_observer)
  {
    NSMutableArray<NSDictionary<NSString*, id>*>*
        propertyArray = [NSMutableArray arrayWithCapacity:properties.size()];

    for (const auto& prop : properties)
    {
      NSMutableDictionary<NSString*, id>*
          propertyDict = [NSMutableDictionary dictionary];

      // Convert type
      RiveViewModelInstanceDataType type = RiveViewModelInstanceDataTypeFromCpp(
          prop.type);
      propertyDict[@"type"] = @(type);

      // Convert name
      propertyDict[@"name"] = [NSString stringWithUTF8String:prop.name.c_str()];

      // Convert metaData (may be empty)
      propertyDict[@"metaData"] = [NSString
          stringWithUTF8String:prop.metaData.c_str()];

      [propertyArray addObject:propertyDict];
    }

    NSString* nsViewModelName = [NSString
        stringWithUTF8String:viewModelName.c_str()];
    [_observer onViewModelPropertiesListed:reinterpret_cast<uint64_t>(handle)
                                 requestID:requestId
                             viewModelName:nsViewModelName
                                properties:propertyArray];
  }
}

void _FileListener::onViewModelEnumsListed(
    const rive::FileHandle handle,
    uint64_t requestId,
    std::vector<rive::ViewModelEnum> enums)
{
  if (_observer)
  {
    NSMutableArray<NSDictionary<NSString*, id>*>* enumArray = [NSMutableArray
        arrayWithCapacity:enums.size()];

    for (const auto& enumData : enums)
    {
      NSMutableDictionary<NSString*, id>*
          enumDict = [NSMutableDictionary dictionary];

      // Convert name
      enumDict[@"name"] = [NSString stringWithUTF8String:enumData.name.c_str()];

      // Convert enumerants
      NSMutableArray<NSString*>* values = [NSMutableArray
          arrayWithCapacity:enumData.enumerants.size()];
      for (const auto& enumerant : enumData.enumerants)
      {
        [values addObject:[NSString stringWithUTF8String:enumerant.c_str()]];
      }
      enumDict[@"values"] = values;

      [enumArray addObject:enumDict];
    }

    [_observer onViewModelEnumsListed:reinterpret_cast<uint64_t>(handle)
                            requestID:requestId
                                enums:enumArray];
  }
}

void _FileListener::onFileAssetsListed(
    const rive::FileHandle handle,
    uint64_t requestId,
    std::vector<rive::CommandQueue::FileListener::FileAssetData> assets)
{
  if (_observer)
  {
    NSMutableArray<NSDictionary<NSString*, id>*>* assetArray = [NSMutableArray
        arrayWithCapacity:assets.size()];

    for (const auto& asset : assets)
    {
      NSMutableDictionary<NSString*, id>*
          assetDict = [NSMutableDictionary dictionary];

      assetDict[@"name"] = [NSString stringWithUTF8String:asset.name.c_str()];
      assetDict[@"uniqueName"] = [NSString
          stringWithUTF8String:asset.uniqueName.c_str()];
      assetDict[@"assetID"] = @(asset.assetID);
      assetDict[@"cdnUUID"] = [NSString
          stringWithUTF8String:asset.cdnUUID.c_str()];
      assetDict[@"cdnBaseURL"] = [NSString
          stringWithUTF8String:asset.cdnBaseURL.c_str()];
      assetDict[@"fileExtension"] = [NSString
          stringWithUTF8String:asset.fileExtension.c_str()];
      assetDict[@"type"] = @(RiveFileAssetTypeFromCpp(asset.type));
      assetDict[@"rawType"] = @(asset.type);

      [assetArray addObject:assetDict];
    }

    [_observer onFileAssetsListed:reinterpret_cast<uint64_t>(handle)
                        requestID:requestId
                           assets:assetArray];
  }
}

namespace
{
/**
 * @class _ViewModelInstanceListener
 *
 * Internal C++ implementation of the Rive view model instance listener that
 * bridges between the C++ command queue system and a single Objective-C
 * observer.
 *
 * This class implements the rive::CommandQueue::ViewModelInstanceListener
 * interface and forwards events to a single Objective-C observer.
 */
class _ViewModelInstanceListener
    : public rive::CommandQueue::ViewModelInstanceListener
{
public:
  /**
   * Constructs a new view model instance listener with the specified
   * observer.
   *
   * @param observer The Objective-C observer that will receive view model
   *                 instance events. The observer is held as a weak reference
   *                 to avoid retain cycles.
   */
  _ViewModelInstanceListener(id<RiveViewModelInstanceListener> observer)
  {
    _observer = observer;
  }

  /**
   * Called when a view model instance operation encounters an error.
   *
   * @param handle The view model instance handle that encountered the error
   * @param requestId The identifier of the failed request
   * @param error A string describing the error that occurred
   */
  virtual void onViewModelInstanceError(
      const rive::ViewModelInstanceHandle handle,
      uint64_t requestId,
      std::string error) override;

  /**
   * Called when a view model instance is deleted from the command server.
   *
   * @param handle The unique identifier of the deleted view model instance
   * @param requestId The identifier of the deletion request
   */
  virtual void onViewModelDeleted(
      const rive::ViewModelInstanceHandle handle, uint64_t requestId) override;

  /**
   * Called when view model instance data is received.
   *
   * @param handle The unique identifier of the view model instance
   * @param requestId The identifier of the data request
   * @param data The view model instance data that was received
   */
  virtual void onViewModelDataReceived(
      const rive::ViewModelInstanceHandle handle,
      uint64_t requestId,
      rive::CommandQueue::ViewModelInstanceData data) override;

  /**
   * Called when a view model instance list size is received.
   *
   * @param handle The unique identifier of the view model instance
   * @param requestId The identifier of the list size request
   * @param path The path to the list property
   * @param size The size of the list
   */
  virtual void onViewModelListSizeReceived(
      const rive::ViewModelInstanceHandle handle,
      uint64_t requestId,
      std::string path,
      size_t size) override;

  /**
   * Called when a view model instance's view model (definition) name is
   * received.
   *
   * @param handle The unique identifier of the view model instance
   * @param requestId The identifier of the name request
   * @param viewModelName The name of the view model that defines the instance
   */
  virtual void onViewModelInstanceViewModelNameReceived(
      const rive::ViewModelInstanceHandle handle,
      uint64_t requestId,
      std::string viewModelName) override;

  /**
   * Called when a view model instance's editor-assigned name is received.
   *
   * @param handle The unique identifier of the view model instance
   * @param requestId The identifier of the name request
   * @param instanceName The editor-assigned name of the instance
   */
  virtual void onViewModelInstanceNameReceived(
      const rive::ViewModelInstanceHandle handle,
      uint64_t requestId,
      std::string instanceName) override;

private:
  __weak id<RiveViewModelInstanceListener> _observer;
};
} // namespace

void _ViewModelInstanceListener::onViewModelInstanceError(
    const rive::ViewModelInstanceHandle handle,
    uint64_t requestId,
    std::string error)
{
  if (_observer)
  {
    [_observer
        onViewModelInstanceError:reinterpret_cast<uint64_t>(handle)
                       requestID:requestId
                         message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _ViewModelInstanceListener::onViewModelDeleted(
    const rive::ViewModelInstanceHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onViewModelDeleted:reinterpret_cast<uint64_t>(handle)
                        requestID:requestId];
  }
}

void _ViewModelInstanceListener::onViewModelDataReceived(
    const rive::ViewModelInstanceHandle handle,
    uint64_t requestId,
    rive::CommandQueue::ViewModelInstanceData data)
{
  if (_observer)
  {
    NSMutableDictionary<NSString*, id>*
        dataDict = [NSMutableDictionary dictionary];
    RiveViewModelInstanceDataType type = RiveViewModelInstanceDataTypeFromCpp(
        data.metaData.type);
    dataDict[@"type"] = @(type);
    dataDict[@"name"] = [NSString
        stringWithUTF8String:data.metaData.name.c_str()];

    switch (data.metaData.type)
    {
      case rive::DataType::boolean:
        dataDict[@"booleanValue"] = @(data.boolValue);
        break;
      case rive::DataType::number:
        dataDict[@"numberValue"] = @(data.numberValue);
        break;
      case rive::DataType::color:
        dataDict[@"colorValue"] = @(data.colorValue);
        break;
      case rive::DataType::string:
      case rive::DataType::enumType:
        dataDict[@"stringValue"] = [NSString
            stringWithUTF8String:data.stringValue.c_str()];
        break;
      default:
        if (!data.stringValue.empty())
        {
          dataDict[@"stringValue"] = [NSString
              stringWithUTF8String:data.stringValue.c_str()];
        }
        break;
    }

    [_observer onViewModelDataReceived:reinterpret_cast<uint64_t>(handle)
                             requestID:requestId
                                  data:dataDict];
  }
}

void _ViewModelInstanceListener::onViewModelListSizeReceived(
    const rive::ViewModelInstanceHandle handle,
    uint64_t requestId,
    std::string path,
    size_t size)
{
  if (_observer)
  {
    NSString* nsPath = [NSString stringWithUTF8String:path.c_str()];
    [_observer onViewModelListSizeReceived:reinterpret_cast<uint64_t>(handle)
                                 requestID:requestId
                                      path:nsPath
                                      size:static_cast<NSInteger>(size)];
  }
}

void _ViewModelInstanceListener::onViewModelInstanceViewModelNameReceived(
    const rive::ViewModelInstanceHandle handle,
    uint64_t requestId,
    std::string viewModelName)
{
  if (_observer)
  {
    NSString* nsName = [NSString stringWithUTF8String:viewModelName.c_str()];
    [_observer
        onViewModelInstanceViewModelNameReceived:reinterpret_cast<uint64_t>(
                                                     handle)
                                       requestID:requestId
                                   viewModelName:nsName];
  }
}

void _ViewModelInstanceListener::onViewModelInstanceNameReceived(
    const rive::ViewModelInstanceHandle handle,
    uint64_t requestId,
    std::string instanceName)
{
  if (_observer)
  {
    NSString* nsName = [NSString stringWithUTF8String:instanceName.c_str()];
    [_observer
        onViewModelInstanceNameReceived:reinterpret_cast<uint64_t>(handle)
                              requestID:requestId
                                   name:nsName];
  }
}

namespace
{
class _RenderImageListener : public rive::CommandQueue::RenderImageListener
{
public:
  _RenderImageListener(id<RiveRenderImageListener> observer)
  {
    _observer = observer;
  }

  virtual void onRenderImageDecoded(
      const rive::RenderImageHandle handle, uint64_t requestId) override;

  virtual void onRenderImageError(
      const rive::RenderImageHandle handle,
      uint64_t requestId,
      std::string error) override;

  virtual void onRenderImageDeleted(
      const rive::RenderImageHandle handle, uint64_t requestId) override;

private:
  __weak id<RiveRenderImageListener> _observer;
};
} // namespace

void _RenderImageListener::onRenderImageDecoded(
    const rive::RenderImageHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onRenderImageDecoded:reinterpret_cast<uint64_t>(handle)
                          requestID:requestId];
  }
}

void _RenderImageListener::onRenderImageError(
    const rive::RenderImageHandle handle, uint64_t requestId, std::string error)
{
  if (_observer)
  {
    [_observer
        onRenderImageError:reinterpret_cast<uint64_t>(handle)
                 requestID:requestId
                   message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _RenderImageListener::onRenderImageDeleted(
    const rive::RenderImageHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onRenderImageDeleted:reinterpret_cast<uint64_t>(handle)
                          requestID:requestId];
  }
}

namespace
{
class _FontListener : public rive::CommandQueue::FontListener
{
public:
  _FontListener(id<RiveFontListener> observer) { _observer = observer; }

  virtual void onFontDecoded(
      const rive::FontHandle handle, uint64_t requestId) override;

  virtual void onFontError(
      const rive::FontHandle handle,
      uint64_t requestId,
      std::string error) override;

  virtual void onFontDeleted(
      const rive::FontHandle handle, uint64_t requestId) override;

private:
  __weak id<RiveFontListener> _observer;
};
} // namespace

void _FontListener::onFontDecoded(
    const rive::FontHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onFontDecoded:reinterpret_cast<uint64_t>(handle)
                   requestID:requestId];
  }
}

void _FontListener::onFontError(
    const rive::FontHandle handle, uint64_t requestId, std::string error)
{
  if (_observer)
  {
    [_observer onFontError:reinterpret_cast<uint64_t>(handle)
                 requestID:requestId
                   message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _FontListener::onFontDeleted(
    const rive::FontHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onFontDeleted:reinterpret_cast<uint64_t>(handle)
                   requestID:requestId];
  }
}

namespace
{
class _BlobListener : public rive::CommandQueue::BlobAssetListener
{
public:
  _BlobListener(id<RiveBlobListener> observer) { _observer = observer; }

  virtual void onBlobAssetDecoded(
      const rive::BlobAssetHandle handle, uint64_t requestId) override;

  virtual void onBlobAssetError(
      const rive::BlobAssetHandle handle,
      uint64_t requestId,
      std::string error) override;

  virtual void onBlobAssetDeleted(
      const rive::BlobAssetHandle handle, uint64_t requestId) override;

private:
  __weak id<RiveBlobListener> _observer;
};
} // namespace

void _BlobListener::onBlobAssetDecoded(
    const rive::BlobAssetHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onBlobDecoded:reinterpret_cast<uint64_t>(handle)
                   requestID:requestId];
  }
}

void _BlobListener::onBlobAssetError(
    const rive::BlobAssetHandle handle, uint64_t requestId, std::string error)
{
  if (_observer)
  {
    [_observer onBlobError:reinterpret_cast<uint64_t>(handle)
                 requestID:requestId
                   message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _BlobListener::onBlobAssetDeleted(
    const rive::BlobAssetHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onBlobDeleted:reinterpret_cast<uint64_t>(handle)
                   requestID:requestId];
  }
}

namespace
{
class _AudioListener : public rive::CommandQueue::AudioSourceListener
{
public:
  _AudioListener(id<RiveAudioListener> observer) { _observer = observer; }

  virtual void onAudioSourceDecoded(
      const rive::AudioSourceHandle handle, uint64_t requestId) override;

  virtual void onAudioSourceError(
      const rive::AudioSourceHandle handle,
      uint64_t requestId,
      std::string error) override;

  virtual void onAudioSourceDeleted(
      const rive::AudioSourceHandle handle, uint64_t requestId) override;

private:
  __weak id<RiveAudioListener> _observer;
};
} // namespace

void _AudioListener::onAudioSourceDecoded(
    const rive::AudioSourceHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onAudioSourceDecoded:reinterpret_cast<uint64_t>(handle)
                          requestID:requestId];
  }
}

void _AudioListener::onAudioSourceError(
    const rive::AudioSourceHandle handle, uint64_t requestId, std::string error)
{
  if (_observer)
  {
    [_observer
        onAudioSourceError:reinterpret_cast<uint64_t>(handle)
                 requestID:requestId
                   message:[NSString stringWithUTF8String:error.c_str()]];
  }
}

void _AudioListener::onAudioSourceDeleted(
    const rive::AudioSourceHandle handle, uint64_t requestId)
{
  if (_observer)
  {
    [_observer onAudioSourceDeleted:reinterpret_cast<uint64_t>(handle)
                          requestID:requestId];
  }
}

/**
 * A concrete implementation of RiveCommandQueueProtocol that bridges with the
 * C++ command queue.
 */
@implementation RiveCommandQueue
{
  id<RiveAssetDataCopier> _assetDataCopier;
  /** The underlying C++ command queue that handles Rive operations */
  rive::rcp<rive::CommandQueue> _commandQueue;
  /** Dictionary mapping file handles to their listeners for proper cleanup */
  NSMutableDictionary<NSNumber*, NSValue*>* _fileListeners;
  /** Dictionary mapping file handles to the runtime extension grant set
   * (FileImportOptions::ffiGrants) released when the file is deleted */
  NSMutableDictionary<NSNumber*, NSNumber*>* _fileGrantSets;
  /** Dictionary mapping artboard handles to their listeners for proper
   * cleanup */
  NSMutableDictionary<NSNumber*, NSValue*>* _artboardListeners;
  /** Dictionary mapping state machine handles to their listeners for proper
   * cleanup */
  NSMutableDictionary<NSNumber*, NSValue*>* _stateMachineListeners;
  /** Dictionary mapping view model instance handles to their listeners for
   * proper cleanup */
  NSMutableDictionary<NSNumber*, NSValue*>* _viewModelInstanceListeners;
  /** Dictionary mapping render image handles to their listeners for proper
   * cleanup */
  NSMutableDictionary<NSNumber*, NSValue*>* _renderImageListeners;
  /** Dictionary mapping font handles to their listeners for proper cleanup */
  NSMutableDictionary<NSNumber*, NSValue*>* _fontListeners;
  NSMutableDictionary<NSNumber*, NSValue*>* _blobListeners;
  /** Dictionary mapping audio handles to their listeners for proper cleanup
   */
  NSMutableDictionary<NSNumber*, NSValue*>* _audioListeners;
  /** The next request ID to use when making a request via command queue */
  uint64_t _nextRequestID;
  /**
   * Coalescing main-queue source the command server signals when it has
   * posted messages. Assigned once during initialization so the server thread
   * can read it without synchronization.
   */
  dispatch_source_t _wakeSource;
  /**
   * Whether disconnect has been requested, after which no command is queued
   * and no message is delivered. Main-thread only.
   */
  BOOL _isDisconnected;
}

/**
 * Initializes a new RiveCommandQueue instance.
 *
 * This initializer sets up the command queue with a new C++ command queue
 * instance and a file listener for handling file-related events. The
 * initialization must occur on the MainActor to ensure proper UI integration.
 *
 * @return An initialized RiveCommandQueue instance
 * @note This method must be called on the MainActor
 */
- (instancetype)init
{
  return [self
      initWithAssetDataCopier:[[RiveCommandQueueAssetDataCopier alloc] init]];
}

- (instancetype)initWithAssetDataCopier:(id<RiveAssetDataCopier>)copier
{
  [_RiveMainActor
      assertIsolated:@"Workers must be initialized on the MainActor."];
  if (self = [super init])
  {
    _RiveInitializeTextLanguages();
    _assetDataCopier = copier;
    _commandQueue = rive::make_rcp<rive::CommandQueue>();
    _fileListeners = [[NSMutableDictionary alloc] init];
    _fileGrantSets = [[NSMutableDictionary alloc] init];
    _artboardListeners = [[NSMutableDictionary alloc] init];
    _stateMachineListeners = [[NSMutableDictionary alloc] init];
    _viewModelInstanceListeners = [[NSMutableDictionary alloc] init];
    _renderImageListeners = [[NSMutableDictionary alloc] init];
    _fontListeners = [[NSMutableDictionary alloc] init];
    _blobListeners = [[NSMutableDictionary alloc] init];
    _audioListeners = [[NSMutableDictionary alloc] init];
    _nextRequestID = 0;
    __weak RiveCommandQueue* weakSelf = self;
    _wakeSource = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_DATA_OR, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_wakeSource, ^{
      [weakSelf processMessages];
    });
    dispatch_resume(_wakeSource);
  }
  return self;
}

/**
 * Cleans up resources when the command queue is deallocated.
 */
- (void)dealloc
{
  dispatch_source_cancel(_wakeSource);

  // Clean up all file listeners
  for (NSValue* listenerValue in _fileListeners.allValues)
  {
    _FileListener* listener = static_cast<_FileListener*>(
        listenerValue.pointerValue);
    delete listener;
  }

  // Clean up all artboard listeners
  for (NSValue* listenerValue in _artboardListeners.allValues)
  {
    _ArtboardListener* listener = static_cast<_ArtboardListener*>(
        listenerValue.pointerValue);
    delete listener;
  }

  // Clean up all state machine listeners
  for (NSValue* listenerValue in _stateMachineListeners.allValues)
  {
    _StateMachineListener* listener = static_cast<_StateMachineListener*>(
        listenerValue.pointerValue);
    delete listener;
  }

  // Clean up all view model instance listeners
  for (NSValue* listenerValue in _viewModelInstanceListeners.allValues)
  {
    _ViewModelInstanceListener*
        listener = static_cast<_ViewModelInstanceListener*>(
            listenerValue.pointerValue);
    delete listener;
  }

  // Clean up all render image listeners
  for (NSValue* listenerValue in _renderImageListeners.allValues)
  {
    _RenderImageListener* listener = static_cast<_RenderImageListener*>(
        listenerValue.pointerValue);
    delete listener;
  }

  // Clean up all render image listeners
  for (NSValue* listenerValue in _fontListeners.allValues)
  {
    _FontListener* listener = static_cast<_FontListener*>(
        listenerValue.pointerValue);
    delete listener;
  }

  for (NSValue* listenerValue in _blobListeners.allValues)
  {
    _BlobListener* listener = static_cast<_BlobListener*>(
        listenerValue.pointerValue);
    delete listener;
  }

  // Clean up all render image listeners
  for (NSValue* listenerValue in _audioListeners.allValues)
  {
    _AudioListener* listener = static_cast<_AudioListener*>(
        listenerValue.pointerValue);
    delete listener;
  }

  _commandQueue = nullptr;
  // The command queue (and every file it loaded) is gone; release any grant
  // sets of files that were never deleted explicitly.
  for (NSNumber* grantSet in _fileGrantSets.allValues)
  {
    [RiveRuntimeExtensions releaseGrantSet:grantSet.unsignedIntValue];
  }
  _fileGrantSets = nil;
  _fileListeners = nil;
  _artboardListeners = nil;
  _stateMachineListeners = nil;
  _viewModelInstanceListeners = nil;
  _renderImageListeners = nil;
  _fontListeners = nil;
  _blobListeners = nil;
  _audioListeners = nil;
}

- (uint64_t)nextRequestID
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  return _nextRequestID++;
}

#pragma mark - Server

/**
 * Disconnects from the command server and stops processing messages.
 *
 * This method signals the command queue to stop processing messages and
 * disconnects from the underlying C++ command queue. It must be called
 * on the MainActor to ensure proper cleanup.
 *
 * @note This method must be called on the MainActor
 */
- (void)disconnect
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  if (_isDisconnected)
  {
    return;
  }
  _isDisconnected = YES;
  // Signals merged after cancellation are dropped, so the server may keep
  // signalling safely while it winds down.
  dispatch_source_cancel(_wakeSource);
  _commandQueue->disconnect();
}

- (void)_wakeIfNeeded
{
  _RiveCommandQueueWakeIfNeeded(_commandQueue.get(), _wakeSource);
}

#pragma mark - File

/**
 * Loads a Rive file into the command queue.
 *
 * This method loads the provided Rive file data into the command queue and
 * registers the specified observer to receive file-related events. The loading
 * process is asynchronous and the observer will be notified when the file
 * is successfully loaded or if an error occurs.
 *
 * @param data The binary data of the Rive file to load
 * @param deferDecoding Whether eligible file contents decode on first use
 * instead of at import
 * @param observer The observer that will receive file-related event
 * notifications
 * @param requestID A unique identifier for this loading request
 * @return A unique file handle identifier that can be used for subsequent
 * operations
 * @note This method must be called on the MainActor
 */
- (uint64_t)loadFile:(nonnull NSData*)data
             deferDecoding:(BOOL)deferDecoding
    runtimeExtensionGrants:(nonnull NSArray<NSString*>*)runtimeExtensionGrants
                  observer:(nonnull id<RiveFileListener>)observer
                 requestID:(uint64_t)requestID
{
  id<RiveAssetDataCopier> copier = _assetDataCopier;
  NSArray<NSString*>* grants = [runtimeExtensionGrants copy];
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    std::vector<uint8_t> fileBytes;
    if (NSString* error = copyAssetData(copier, data, fileBytes))
    {
      [observer onFileError:0 requestID:requestID message:error];
      return 0;
    }

    // Fails loudly in builds without the AnimaScript (WASM) VM.
    uint32_t grantSet = 0;
    NSError* grantError = nil;
    if (![RiveRuntimeExtensions createGrantSetForNames:grants
                                            grantSetId:&grantSet
                                                 error:&grantError])
    {
      [observer onFileError:0
                  requestID:requestID
                    message:grantError.localizedDescription];
      return 0;
    }

    auto listener = std::make_unique<_FileListener>(observer);

    rive::FileImportOptions importOptions;
    importOptions.deferDecoding = deferDecoding;
    importOptions.ffiGrants = grantSet;
    auto handle = self->_commandQueue->loadFile(
        std::move(fileBytes),
        listener.get(),
        requestID,
#ifdef WITH_RIVE_SCRIPTING
        nullptr,
#endif
        std::move(importOptions));

    // Store the listener so it doesn't get deallocated
    uint64_t fileHandleUInt = reinterpret_cast<uint64_t>(handle);
    self->_fileListeners[@(fileHandleUInt)] = [NSValue
        valueWithPointer:listener.release()];
    if (grantSet != 0)
    {
      // The file's scripts read the grant set for the file's lifetime; it is
      // released after the file is deleted (deleteFile:requestID:).
      self->_fileGrantSets[@(fileHandleUInt)] = @(grantSet);
    }

    return fileHandleUInt;
  }];
}

/**
 * Deletes a previously loaded Rive file from the command queue.
 *
 * This method removes the specified file from the command queue and releases
 * all associated resources. Any artboards instantiated from this file will
 * also be deleted.
 *
 * @param file The file handle of the file to delete
 * @note This method must be called on the MainActor
 */
- (void)deleteFile:(uint64_t)file requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(file);
    self->_commandQueue->deleteFile(handle, requestID);
    NSNumber* grantSet = self->_fileGrantSets[@(file)];
    if (grantSet != nil)
    {
      [self->_fileGrantSets removeObjectForKey:@(file)];
      // Release on the server once the file is gone (commands run in order),
      // so its scripts never lose the grant while the file still runs.
      uint32_t grantSetId = grantSet.unsignedIntValue;
      self->_commandQueue->runOnce([grantSetId](rive::CommandServer*) {
        [RiveRuntimeExtensions releaseGrantSet:grantSetId];
      });
    }
  }];
}

- (void)deleteFileListener:(uint64_t)file
{
  [self executeCommand:^{
    NSValue* listenerValue = self->_fileListeners[@(file)];
    if (listenerValue)
    {
      _FileListener* listener = static_cast<_FileListener*>(
          listenerValue.pointerValue);
      delete listener;
      [self->_fileListeners removeObjectForKey:@(file)];
    }
  }];
}

- (void)requestArtboardNames:(uint64_t)fileHandle requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    self->_commandQueue->requestArtboardNames(handle, requestID);
  }];
}

- (void)requestViewModelNames:(uint64_t)fileHandle requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    self->_commandQueue->requestViewModelNames(handle, requestID);
  }];
}

- (void)requestGlobalViewModelNames:(uint64_t)fileHandle
                          requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    self->_commandQueue->requestGlobalViewModelNames(handle, requestID);
  }];
}

- (void)requestViewModelEnums:(uint64_t)fileHandle requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    self->_commandQueue->requestViewModelEnums(handle, requestID);
  }];
}

- (void)requestViewModelInstanceNames:(uint64_t)fileHandle
                        viewModelName:(NSString*)viewModelName
                            requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    auto stdName = std::string([viewModelName UTF8String]);
    self->_commandQueue->requestViewModelInstanceNames(
        handle, stdName, requestID);
  }];
}

- (void)requestViewModelPropertyDefinitions:(uint64_t)fileHandle
                              viewModelName:(NSString*)viewModelName
                                  requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    auto stdName = std::string([viewModelName UTF8String]);
    self->_commandQueue->requestViewModelPropertyDefinitions(
        handle, stdName, requestID);
  }];
}

- (void)requestFileAssets:(uint64_t)fileHandle requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    self->_commandQueue->requestFileAssets(handle, requestID);
  }];
}

- (uint64_t)createDefaultArtboardFromFile:(uint64_t)fileHandle
                                 observer:(id<RiveArtboardListener>)observer
                                requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    // Create a new listener for this specific observer
    auto listener = std::make_unique<_ArtboardListener>(observer);

    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    rive::ArtboardHandle
        artboardHandle = self->_commandQueue->instantiateDefaultArtboard(
            handle, listener.get(), requestID);

    // Store the listener so it doesn't get deallocated
    uint64_t artboardHandleUInt = reinterpret_cast<uint64_t>(artboardHandle);
    self->_artboardListeners[@(artboardHandleUInt)] = [NSValue
        valueWithPointer:listener.release()];

    return artboardHandleUInt;
  }];
}

- (uint64_t)createArtboardNamed:(NSString*)name
                       fromFile:(uint64_t)fileHandle
                       observer:(id<RiveArtboardListener>)observer
                      requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    // Create a new listener for this specific observer
    auto listener = std::make_unique<_ArtboardListener>(observer);

    auto handle = reinterpret_cast<rive::FileHandle>(fileHandle);
    auto stdName = std::string([name UTF8String]);
    rive::ArtboardHandle
        artboardHandle = self->_commandQueue->instantiateArtboardNamed(
            handle, stdName, listener.get(), requestID);

    // Store the listener so it doesn't get deallocated
    uint64_t artboardHandleUInt = reinterpret_cast<uint64_t>(artboardHandle);
    self->_artboardListeners[@(artboardHandleUInt)] = [NSValue
        valueWithPointer:listener.release()];

    return artboardHandleUInt;
  }];
}

#pragma mark - Artboard

- (void)deleteArtboard:(uint64_t)artboard requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboard);
    self->_commandQueue->deleteArtboard(handle, requestID);
  }];
}

- (void)deleteArtboardListener:(uint64_t)artboard
{
  [self executeCommand:^{
    NSValue* listenerValue = self->_artboardListeners[@(artboard)];
    if (listenerValue)
    {
      _ArtboardListener* listener = static_cast<_ArtboardListener*>(
          listenerValue.pointerValue);
      delete listener;
      [self->_artboardListeners removeObjectForKey:@(artboard)];
    }
  }];
}

- (void)setArtboardSize:(uint64_t)artboardHandle
                  width:(float)width
                 height:(float)height
                  scale:(float)scale
              requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    self->_commandQueue->setArtboardSize(
        handle, width, height, scale, requestID);
  }];
}

- (void)resetArtboardSize:(uint64_t)artboardHandle requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    self->_commandQueue->resetArtboardSize(handle, requestID);
  }];
}

- (void)setArtboardVolume:(uint64_t)artboardHandle
                   volume:(float)volume
                requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    self->_commandQueue->setArtboardVolume(handle, volume, requestID);
  }];
}

- (void)requestArtboardVolume:(uint64_t)artboardHandle
                    requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    self->_commandQueue->requestArtboardVolume(handle, requestID);
  }];
}

- (void)setArtboardDisplayScale:(uint64_t)artboardHandle
                          scale:(float)scale
                      requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    self->_commandQueue->setArtboardDisplayScale(handle, scale, requestID);
  }];
}

- (void)requestArtboardSize:(uint64_t)artboardHandle
                  requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    self->_commandQueue->requestArtboardSize(handle, requestID);
  }];
}

- (void)requestStateMachineNames:(uint64_t)artboardHandle
                       requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    self->_commandQueue->requestStateMachineNames(handle, requestID);
  }];
}

- (void)requestDefaultViewModelInfo:(uint64_t)artboardHandle
                           fromFile:(uint64_t)fileHandle
                          requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto artboard = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    auto file = reinterpret_cast<rive::FileHandle>(fileHandle);
    self->_commandQueue->requestDefaultViewModelInfo(artboard, file, requestID);
  }];
}

- (uint64_t)
    createDefaultStateMachineFromArtboard:(uint64_t)artboardHandle
                                 observer:(id<RiveStateMachineListener>)observer
                                requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto listener = std::make_unique<_StateMachineListener>(observer);
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    rive::StateMachineHandle
        stateMachineHandle = self->_commandQueue
                                 ->instantiateDefaultStateMachine(
                                     handle, listener.get(), requestID);

    uint64_t stateMachineHandleUInt = reinterpret_cast<uint64_t>(
        stateMachineHandle);
    self->_stateMachineListeners[@(stateMachineHandleUInt)] = [NSValue
        valueWithPointer:listener.release()];

    return stateMachineHandleUInt;
  }];
}

#pragma mark - State Machine

- (uint64_t)createStateMachineNamed:(NSString*)name
                       fromArtboard:(uint64_t)artboardHandle
                           observer:(id<RiveStateMachineListener>)observer
                          requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto listener = std::make_unique<_StateMachineListener>(observer);
    auto handle = reinterpret_cast<rive::ArtboardHandle>(artboardHandle);
    auto stdName = std::string([name UTF8String]);
    rive::StateMachineHandle
        stateMachineHandle = self->_commandQueue->instantiateStateMachineNamed(
            handle, stdName, listener.get(), requestID);

    uint64_t stateMachineHandleUInt = reinterpret_cast<uint64_t>(
        stateMachineHandle);
    self->_stateMachineListeners[@(stateMachineHandleUInt)] = [NSValue
        valueWithPointer:listener.release()];

    return stateMachineHandleUInt;
  }];
}

- (void)advanceStateMachine:(uint64_t)stateMachineHandle
                         by:(NSTimeInterval)time
                  requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->advanceStateMachine(handle, float(time), requestID);
  }];
}

- (void)deleteStateMachine:(uint64_t)stateMachineHandle
                 requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->deleteStateMachine(handle, requestID);
  }];
}

- (void)deleteStateMachineListener:(uint64_t)stateMachineHandle
{
  [self executeCommand:^{
    NSValue*
        listenerValue = self->_stateMachineListeners[@(stateMachineHandle)];
    if (listenerValue)
    {
      _StateMachineListener* listener = static_cast<_StateMachineListener*>(
          listenerValue.pointerValue);
      delete listener;
      [self->_stateMachineListeners removeObjectForKey:@(stateMachineHandle)];
    }
  }];
}

- (void)pointerMove:(uint64_t)stateMachineHandle
                 id:(int)id
           position:(CGPoint)position
       screenBounds:(CGSize)screenBounds
                fit:(RiveConfigurationFit)fit
          alignment:(RiveConfigurationAlignment)alignment
        scaleFactor:(float)scaleFactor
          requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    rive::CommandQueue::PointerEvent cppEvent = RivePointerEventToCpp(
        id, position, screenBounds, fit, alignment, scaleFactor);
    self->_commandQueue->pointerMove(handle, cppEvent, requestID);
  }];
}

- (void)pointerDown:(uint64_t)stateMachineHandle
                 id:(int)id
           position:(CGPoint)position
       screenBounds:(CGSize)screenBounds
                fit:(RiveConfigurationFit)fit
          alignment:(RiveConfigurationAlignment)alignment
        scaleFactor:(float)scaleFactor
          requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    rive::CommandQueue::PointerEvent cppEvent = RivePointerEventToCpp(
        id, position, screenBounds, fit, alignment, scaleFactor);
    self->_commandQueue->pointerDown(handle, cppEvent, requestID);
  }];
}

- (void)pointerUp:(uint64_t)stateMachineHandle
               id:(int)id
         position:(CGPoint)position
     screenBounds:(CGSize)screenBounds
              fit:(RiveConfigurationFit)fit
        alignment:(RiveConfigurationAlignment)alignment
      scaleFactor:(float)scaleFactor
        requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    rive::CommandQueue::PointerEvent cppEvent = RivePointerEventToCpp(
        id, position, screenBounds, fit, alignment, scaleFactor);
    self->_commandQueue->pointerUp(handle, cppEvent, requestID);
  }];
}

- (void)pointerExit:(uint64_t)stateMachineHandle
                 id:(int)id
           position:(CGPoint)position
       screenBounds:(CGSize)screenBounds
                fit:(RiveConfigurationFit)fit
          alignment:(RiveConfigurationAlignment)alignment
        scaleFactor:(float)scaleFactor
          requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    rive::CommandQueue::PointerEvent cppEvent = RivePointerEventToCpp(
        id, position, screenBounds, fit, alignment, scaleFactor);
    self->_commandQueue->pointerExit(handle, cppEvent, requestID);
  }];
}

- (void)canLockPointer:(uint64_t)stateMachineHandle
                 value:(BOOL)value
             requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    self->_commandQueue->canLockPointer(
        reinterpret_cast<rive::StateMachineHandle>(stateMachineHandle),
        value,
        requestID);
  }];
}

- (void)pointerLockChanged:(uint64_t)stateMachineHandle
                    locked:(BOOL)locked
                 requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    self->_commandQueue->pointerLockChanged(
        reinterpret_cast<rive::StateMachineHandle>(stateMachineHandle),
        locked,
        requestID);
  }];
}

- (void)pointerMoveRelative:(uint64_t)stateMachineHandle
                         id:(int)id
                   movement:(CGPoint)movement
               screenBounds:(CGSize)screenBounds
                        fit:(RiveConfigurationFit)fit
                  alignment:(RiveConfigurationAlignment)alignment
                scaleFactor:(float)scaleFactor
                  requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    rive::CommandQueue::PointerEvent cppEvent = RivePointerEventToCpp(
        id, CGPointZero, screenBounds, fit, alignment, scaleFactor);
    cppEvent.movement = rive::Vec2D(movement.x, movement.y);
    self->_commandQueue->pointerMoveRelative(handle, cppEvent, requestID);
  }];
}

- (void)bindViewModelInstance:(uint64_t)stateMachineHandle
          toViewModelInstance:(uint64_t)viewModelInstanceHandle
                    requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto smHandle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    auto vmiHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    self->_commandQueue->bindViewModelInstance(smHandle, vmiHandle, requestID);
  }];
}

- (void)setViewModelInstance:(uint64_t)stateMachineHandle
         toViewModelInstance:(uint64_t)viewModelInstanceHandle
                   requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto smHandle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    auto vmiHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    self->_commandQueue->setViewModelInstance(smHandle, vmiHandle, requestID);
  }];
}

- (uint64_t)mainViewModelInstance:(uint64_t)stateMachineHandle
                         observer:(id<RiveViewModelInstanceListener>)observer
                        requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);
    auto smHandle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->mainViewModelInstance(
            smHandle, listener.get(), requestID);

    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (void)setGlobalViewModelInstance:(uint64_t)stateMachineHandle
                             named:(NSString*)name
               toViewModelInstance:(uint64_t)viewModelInstanceHandle
                         requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto smHandle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    auto vmiHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdName = std::string([name UTF8String]);
    self->_commandQueue->setGlobalViewModelInstance(
        smHandle, std::move(stdName), vmiHandle, requestID);
  }];
}

- (uint64_t)globalViewModelInstance:(uint64_t)stateMachineHandle
                              named:(NSString*)name
                           observer:(id<RiveViewModelInstanceListener>)observer
                          requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);
    auto smHandle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    auto stdName = std::string([name UTF8String]);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->globalViewModelInstance(
            smHandle, std::move(stdName), listener.get(), requestID);

    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (void)bind:(uint64_t)stateMachineHandle requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->bind(handle, requestID);
  }];
}

#pragma mark - Focus

- (void)requestHasFocusNodes:(uint64_t)stateMachineHandle
                   requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->requestHasFocusNodes(handle, requestID);
  }];
}

- (void)clearFocus:(uint64_t)stateMachineHandle requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->clearFocus(handle, requestID);
  }];
}

- (void)requestFocusState:(uint64_t)stateMachineHandle
                requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->requestFocusState(handle, requestID);
  }];
}

/**
 * The result of a synchronized focus traversal on a disconnected queue: focus
 * did not move and nothing is focused. A synchronized call blocks until the
 * server answers, and no server answers a disconnected queue.
 *
 * @return A traversal result reporting no movement and no focus
 */
- (RiveCommandQueueFocusTraversalResult*)_focusTraversalResultWhenDisconnected
{
  RiveCommandQueueFocusState* state = [[RiveCommandQueueFocusState alloc]
          initWithHasFocus:NO
      expectsKeyboardInput:NO];
  return [[RiveCommandQueueFocusTraversalResult alloc] initWithMoved:NO
                                                          focusState:state];
}

- (RiveCommandQueueFocusTraversalResult*)focusNextWithResultSynchronized:
    (uint64_t)stateMachineHandle
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  if (_isDisconnected)
  {
    return [self _focusTraversalResultWhenDisconnected];
  }
  auto handle = reinterpret_cast<rive::StateMachineHandle>(stateMachineHandle);
  const auto result = _commandQueue->focusNextWithResultSynchronized(handle);
  RiveCommandQueueFocusState* state = [[RiveCommandQueueFocusState alloc]
          initWithHasFocus:result.focusState.hasFocus
      expectsKeyboardInput:result.focusState.expectsKeyboardInput];
  return
      [[RiveCommandQueueFocusTraversalResult alloc] initWithMoved:result.moved
                                                       focusState:state];
}

- (RiveCommandQueueFocusTraversalResult*)focusPreviousWithResultSynchronized:
    (uint64_t)stateMachineHandle
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  if (_isDisconnected)
  {
    return [self _focusTraversalResultWhenDisconnected];
  }
  auto handle = reinterpret_cast<rive::StateMachineHandle>(stateMachineHandle);
  const auto result = _commandQueue->focusPreviousWithResultSynchronized(
      handle);
  RiveCommandQueueFocusState* state = [[RiveCommandQueueFocusState alloc]
          initWithHasFocus:result.focusState.hasFocus
      expectsKeyboardInput:result.focusState.expectsKeyboardInput];
  return
      [[RiveCommandQueueFocusTraversalResult alloc] initWithMoved:result.moved
                                                       focusState:state];
}

- (BOOL)keyInputSynchronized:(uint64_t)stateMachineHandle
                         key:(RiveCommandQueueKey)key
                   modifiers:(RiveCommandQueueKeyModifiers)modifiers
                   isPressed:(BOOL)isPressed
                    isRepeat:(BOOL)isRepeat
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  // A synchronized call blocks until the server answers, and no server
  // answers a disconnected queue.
  if (_isDisconnected)
  {
    return NO;
  }
  auto cppKey = RiveCommandQueueKeyToCpp(key);
  if (!cppKey)
    return NO;
  auto handle = reinterpret_cast<rive::StateMachineHandle>(stateMachineHandle);
  return _commandQueue->keyInputSynchronized(
      handle,
      *cppKey,
      RiveCommandQueueKeyModifiersToCpp(modifiers),
      isPressed,
      isRepeat);
}

- (BOOL)focusInDirectionSynchronized:(uint64_t)stateMachineHandle
                           direction:(RiveCommandQueueFocusDirection)direction
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  if (_isDisconnected)
  {
    return NO;
  }
  auto cppDirection = RiveCommandQueueFocusDirectionToCpp(direction);
  if (!cppDirection)
    return NO;
  auto handle = reinterpret_cast<rive::StateMachineHandle>(stateMachineHandle);
  return _commandQueue->focusInDirectionSynchronized(handle, *cppDirection);
}

#pragma mark - Semantics

- (void)enableSemantics:(uint64_t)stateMachineHandle
              requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->enableSemantics(handle, requestID);
  }];
}

- (void)drainSemanticsDiff:(uint64_t)stateMachineHandle
                       fit:(RiveConfigurationFit)fit
                 alignment:(RiveConfigurationAlignment)alignment
               scaleFactor:(float)scaleFactor
                viewBounds:(CGSize)viewBounds
                 requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->drainSemanticsDiff(
        handle,
        RiveConfigurationFitCppValue(fit),
        RiveConfigurationAlignmentCppValue(alignment),
        scaleFactor,
        rive::Vec2D(viewBounds.width, viewBounds.height),
        requestID);
  }];
}

- (void)fireSemanticAction:(uint64_t)stateMachineHandle
            semanticNodeID:(uint32_t)semanticNodeID
                actionType:(RiveSemanticActionType)actionType
                 requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    auto cppAction = RiveSemanticActionTypeToCpp(actionType);
    self->_commandQueue->fireSemanticAction(
        handle, semanticNodeID, cppAction, requestID);
  }];
}

- (void)requestSemanticFocus:(uint64_t)stateMachineHandle
              semanticNodeID:(uint32_t)semanticNodeID
                   requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->requestSemanticFocus(
        handle, semanticNodeID, requestID);
  }];
}

- (void)clearSemanticFocus:(uint64_t)stateMachineHandle
                 requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::StateMachineHandle>(
        stateMachineHandle);
    self->_commandQueue->clearSemanticFocus(handle, requestID);
  }];
}

#pragma mark - Drawing

- (uint64_t)createDrawKey
{
  return [self executeCommandWithReturn:^uint64_t {
    auto key = self->_commandQueue->createDrawKey();
    return reinterpret_cast<uint64_t>(key);
  }];
}

- (void)draw:(uint64_t)drawKey callback:(void (^)(void*))callback
{
  [self executeCommand:^{
    auto key = reinterpret_cast<rive::DrawKey>(drawKey);
    void (^blockCopy)(void*) = [callback copy];
    // Draws run at the end of a server batch, after every command in it has
    // posted its reply. A reply's own signal can miss that batch: the request
    // and its signal are queued separately, and the server can close the
    // batch between them. Signal before drawing so such a reply reaches the
    // main queue while the draw is in progress instead of after it. The raw
    // queue pointer is safe: the queue owns this callback until the server
    // runs it.
    rive::CommandQueue* queue = self->_commandQueue.get();
    dispatch_source_t wakeSource = self->_wakeSource;
    self->_commandQueue->draw(
        key,
        [blockCopy, queue, wakeSource](
            rive::DrawKey drawKey, rive::CommandServer* commandServer) {
          _RiveCommandQueueWakeIfNeeded(queue, wakeSource);
          blockCopy(static_cast<void*>(commandServer));
        });
  }];
}

#pragma mark - Data Binding

- (uint64_t)
    createBlankViewModelInstanceForArtboard:(uint64_t)artboardHandle
                                   fromFile:(uint64_t)fileHandle
                                   observer:
                                       (nonnull
                                            id<RiveViewModelInstanceListener>)
                                           observer
                                  requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    // Create a new listener for this specific observer
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->instantiateBlankViewModelInstance(
            reinterpret_cast<rive::FileHandle>(fileHandle),
            reinterpret_cast<rive::ArtboardHandle>(artboardHandle),
            listener.get(),
            requestID);

    // Store the listener so it doesn't get deallocated
    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (uint64_t)
    createBlankViewModelInstanceNamed:(NSString*)viewModelName
                             fromFile:(uint64_t)fileHandle
                             observer:
                                 (nonnull id<RiveViewModelInstanceListener>)
                                     observer
                            requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    // Create a new listener for this specific observer
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    auto stdName = std::string([viewModelName UTF8String]);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->instantiateBlankViewModelInstance(
            reinterpret_cast<rive::FileHandle>(fileHandle),
            stdName,
            listener.get(),
            requestID);

    // Store the listener so it doesn't get deallocated
    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (uint64_t)
    createDefaultViewModelInstanceForArtboard:(uint64_t)artboardHandle
                                     fromFile:(uint64_t)fileHandle
                                     observer:
                                         (nonnull
                                              id<RiveViewModelInstanceListener>)
                                             observer
                                    requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    // Create a new listener for this specific observer
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->instantiateDefaultViewModelInstance(
            reinterpret_cast<rive::FileHandle>(fileHandle),
            reinterpret_cast<rive::ArtboardHandle>(artboardHandle),
            listener.get(),
            requestID);

    // Store the listener so it doesn't get deallocated
    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (uint64_t)
    createDefaultViewModelInstanceNamed:(NSString*)viewModelName
                               fromFile:(uint64_t)fileHandle
                               observer:
                                   (nonnull id<RiveViewModelInstanceListener>)
                                       observer
                              requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    // Create a new listener for this specific observer
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    auto stdName = std::string([viewModelName UTF8String]);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->instantiateDefaultViewModelInstance(
            reinterpret_cast<rive::FileHandle>(fileHandle),
            stdName,
            listener.get(),
            requestID);

    // Store the listener so it doesn't get deallocated
    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (uint64_t)createViewModelInstanceNamed:(NSString*)instanceName
                             forArtboard:(uint64_t)artboardHandle
                                fromFile:(uint64_t)fileHandle
                                observer:
                                    (nonnull id<RiveViewModelInstanceListener>)
                                        observer
                               requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    auto stdInstanceName = std::string([instanceName UTF8String]);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->instantiateViewModelInstanceNamed(
            reinterpret_cast<rive::FileHandle>(fileHandle),
            reinterpret_cast<rive::ArtboardHandle>(artboardHandle),
            stdInstanceName,
            listener.get(),
            requestID);

    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (uint64_t)createViewModelInstanceNamed:(NSString*)instanceName
                           viewModelName:(NSString*)viewModelName
                                fromFile:(uint64_t)fileHandle
                                observer:
                                    (nonnull id<RiveViewModelInstanceListener>)
                                        observer
                               requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    auto stdViewModelName = std::string([viewModelName UTF8String]);
    auto stdInstanceName = std::string([instanceName UTF8String]);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->instantiateViewModelInstanceNamed(
            reinterpret_cast<rive::FileHandle>(fileHandle),
            stdViewModelName,
            stdInstanceName,
            listener.get(),
            requestID);

    uint64_t vmiHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(vmiHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return vmiHandle;
  }];
}

- (void)requestViewModelInstanceString:(uint64_t)viewModelInstanceHandle
                                  path:(NSString*)path
                             requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->requestViewModelInstanceString(
        handle, stdPath, requestID);
  }];
}

- (void)requestViewModelInstanceNumber:(uint64_t)viewModelInstanceHandle
                                  path:(NSString*)path
                             requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->requestViewModelInstanceNumber(
        handle, stdPath, requestID);
  }];
}

- (void)requestViewModelInstanceBool:(uint64_t)viewModelInstanceHandle
                                path:(NSString*)path
                           requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->requestViewModelInstanceBool(
        handle, stdPath, requestID);
  }];
}

- (void)requestViewModelInstanceColor:(uint64_t)viewModelInstanceHandle
                                 path:(NSString*)path
                            requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->requestViewModelInstanceColor(
        handle, stdPath, requestID);
  }];
}

- (void)requestViewModelInstanceEnum:(uint64_t)viewModelInstanceHandle
                                path:(NSString*)path
                           requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->requestViewModelInstanceEnum(
        handle, stdPath, requestID);
  }];
}

- (void)requestViewModelInstanceListSize:(uint64_t)viewModelInstanceHandle
                                    path:(NSString*)path
                               requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->requestViewModelInstanceListSize(
        handle, stdPath, requestID);
  }];
}

- (void)requestViewModelInstanceViewModelName:(uint64_t)viewModelInstanceHandle
                                    requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    self->_commandQueue->requestViewModelInstanceViewModelName(
        handle, requestID);
  }];
}

- (void)requestViewModelInstanceName:(uint64_t)viewModelInstanceHandle
                           requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    self->_commandQueue->requestViewModelInstanceName(handle, requestID);
  }];
}

- (void)setViewModelInstanceString:(uint64_t)viewModelInstanceHandle
                              path:(NSString*)path
                             value:(NSString*)value
                         requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto stdValue = std::string([value UTF8String]);
    self->_commandQueue->setViewModelInstanceString(
        handle, stdPath, stdValue, requestID);
  }];
}

- (void)setViewModelInstanceNumber:(uint64_t)viewModelInstanceHandle
                              path:(NSString*)path
                             value:(float)value
                         requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->setViewModelInstanceNumber(
        handle, stdPath, value, requestID);
  }];
}

- (void)setViewModelInstanceBool:(uint64_t)viewModelInstanceHandle
                            path:(NSString*)path
                           value:(BOOL)value
                       requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->setViewModelInstanceBool(
        handle, stdPath, value, requestID);
  }];
}

- (void)setViewModelInstanceColor:(uint64_t)viewModelInstanceHandle
                             path:(NSString*)path
                            value:(uint32_t)value
                        requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    rive::ColorInt colorValue = static_cast<rive::ColorInt>(value);
    self->_commandQueue->setViewModelInstanceColor(
        handle, stdPath, colorValue, requestID);
  }];
}

- (void)setViewModelInstanceEnum:(uint64_t)viewModelInstanceHandle
                            path:(NSString*)path
                           value:(NSString*)value
                       requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto stdValue = std::string([value UTF8String]);
    self->_commandQueue->setViewModelInstanceEnum(
        handle, stdPath, stdValue, requestID);
  }];
}

- (void)setViewModelInstanceImage:(uint64_t)viewModelInstanceHandle
                             path:(NSString*)path
                            value:(uint64_t)value
                        requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto renderImageHandle = reinterpret_cast<rive::RenderImageHandle>(value);
    self->_commandQueue->setViewModelInstanceImage(
        handle, stdPath, renderImageHandle, requestID);
  }];
}

- (void)setViewModelInstanceFont:(uint64_t)viewModelInstanceHandle
                            path:(NSString*)path
                           value:(uint64_t)value
                       requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto fontHandle = reinterpret_cast<rive::FontHandle>(value);
    self->_commandQueue->setViewModelInstanceFont(
        handle, stdPath, fontHandle, requestID);
  }];
}

- (void)setViewModelInstanceBlob:(uint64_t)viewModelInstanceHandle
                            path:(NSString*)path
                           value:(uint64_t)value
                       requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto blobHandle = reinterpret_cast<rive::BlobAssetHandle>(value);
    self->_commandQueue->setViewModelInstanceBlob(
        handle, stdPath, blobHandle, requestID);
  }];
}

- (void)setViewModelInstanceArtboard:(uint64_t)viewModelInstanceHandle
                                path:(NSString*)path
                               value:(uint64_t)value
                           requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto artboardHandle = reinterpret_cast<rive::ArtboardHandle>(value);
    self->_commandQueue->setViewModelInstanceArtboard(
        handle, stdPath, artboardHandle, requestID);
  }];
}

- (void)setViewModelInstanceNestedViewModel:(uint64_t)viewModelInstanceHandle
                                       path:(NSString*)path
                                      value:(uint64_t)value
                                  requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto valueHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(value);
    self->_commandQueue->setViewModelInstanceNestedViewModel(
        handle, stdPath, valueHandle, requestID);
  }];
}

- (void)fireViewModelTrigger:(uint64_t)viewModelInstanceHandle
                        path:(NSString*)path
                   requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->fireViewModelTrigger(handle, stdPath, requestID);
  }];
}

- (void)deleteViewModelInstance:(uint64_t)viewModelInstance
                      requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstance);
    self->_commandQueue->deleteViewModelInstance(handle, requestID);
  }];
}

- (void)deleteViewModelInstanceListener:(uint64_t)viewModelInstance
{
  [self executeCommand:^{
    NSValue*
        listenerValue = self->_viewModelInstanceListeners[@(viewModelInstance)];
    if (listenerValue)
    {
      _ViewModelInstanceListener*
          listener = static_cast<_ViewModelInstanceListener*>(
              listenerValue.pointerValue);
      delete listener;
      [self->_viewModelInstanceListeners
          removeObjectForKey:@(viewModelInstance)];
    }
  }];
}

- (void)subscribeToViewModelProperty:(uint64_t)viewModelInstance
                                path:(NSString*)path
                                type:(RiveViewModelInstanceDataType)type
                           requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstance);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->subscribeToViewModelProperty(
        handle,
        stdPath,
        RiveViewModelInstanceDataTypeToCppType(type),
        requestID);
  }];
}

- (void)unsubscribeToViewModelProperty:(uint64_t)viewModelInstance
                                  path:(NSString*)path
                                  type:(RiveViewModelInstanceDataType)type
                             requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstance);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->unsubscribeToViewModelProperty(
        handle,
        stdPath,
        RiveViewModelInstanceDataTypeToCppType(type),
        requestID);
  }];
}

#pragma mark - RenderImage

- (uint64_t)decodeImage:(NSData*)data
               listener:(id<RiveRenderImageListener>)listener
              requestID:(uint64_t)requestID
{
  id<RiveAssetDataCopier> copier = _assetDataCopier;
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    std::vector<uint8_t> imageBytes;
    if (NSString* error = copyAssetData(copier, data, imageBytes))
    {
      [listener onRenderImageError:0 requestID:requestID message:error];
      return 0;
    }

    auto renderImageListener = std::make_unique<_RenderImageListener>(listener);

    auto handle = self->_commandQueue->decodeImage(
        std::move(imageBytes), renderImageListener.get(), requestID);

    uint64_t renderImageHandleUInt = reinterpret_cast<uint64_t>(handle);
    self->_renderImageListeners[@(renderImageHandleUInt)] = [NSValue
        valueWithPointer:renderImageListener.release()];

    return renderImageHandleUInt;
  }];
}

- (void)deleteImage:(uint64_t)renderImage requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::RenderImageHandle>(renderImage);
    self->_commandQueue->deleteImage(handle, requestID);
  }];
}

- (void)deleteImageListener:(uint64_t)renderImage
{
  [self executeCommand:^{
    NSValue* listenerValue = self->_renderImageListeners[@(renderImage)];
    if (listenerValue)
    {
      _RenderImageListener* listener = static_cast<_RenderImageListener*>(
          listenerValue.pointerValue);
      delete listener;
      [self->_renderImageListeners removeObjectForKey:@(renderImage)];
    }
  }];
}

- (void)addGlobalImageAsset:(NSString*)name
                imageHandle:(uint64_t)imageHandle
                  requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto stdName = std::string([name UTF8String]);
    auto handle = reinterpret_cast<rive::RenderImageHandle>(imageHandle);
    self->_commandQueue->addGlobalImageAsset(stdName, handle, requestID);
  }];
}

- (void)removeGlobalImageAsset:(NSString*)name requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto stdName = std::string([name UTF8String]);
    self->_commandQueue->removeGlobalImageAsset(stdName, requestID);
  }];
}

#pragma mark - Blob

- (uint64_t)decodeBlob:(NSData*)data
              listener:(id<RiveBlobListener>)listener
             requestID:(uint64_t)requestID
{
  id<RiveAssetDataCopier> copier = _assetDataCopier;
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    std::vector<uint8_t> blobBytes;
    if (NSString* error = copyAssetData(copier, data, blobBytes))
    {
      [listener onBlobError:0 requestID:requestID message:error];
      return 0;
    }

    auto blobListener = std::make_unique<_BlobListener>(listener);

    auto handle = self->_commandQueue->decodeBlob(
        std::move(blobBytes), blobListener.get(), requestID);

    uint64_t blobHandle = reinterpret_cast<uint64_t>(handle);
    self->_blobListeners[@(blobHandle)] = [NSValue
        valueWithPointer:blobListener.release()];

    return blobHandle;
  }];
}

- (void)deleteBlob:(uint64_t)blob requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::BlobAssetHandle>(blob);
    self->_commandQueue->deleteBlob(handle, requestID);
  }];
}

- (void)deleteBlobListener:(uint64_t)blob
{
  [self executeCommand:^{
    NSValue* listenerValue = self->_blobListeners[@(blob)];
    if (listenerValue)
    {
      _BlobListener* listener = static_cast<_BlobListener*>(
          listenerValue.pointerValue);
      delete listener;
      [self->_blobListeners removeObjectForKey:@(blob)];
    }
  }];
}

#pragma mark - Font

- (uint64_t)decodeFont:(NSData*)data
              listener:(id<RiveFontListener>)listener
             requestID:(uint64_t)requestID
{
  id<RiveAssetDataCopier> copier = _assetDataCopier;
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    std::vector<uint8_t> fontBytes;
    if (NSString* error = copyAssetData(copier, data, fontBytes))
    {
      [listener onFontError:0 requestID:requestID message:error];
      return 0;
    }

    auto fontListener = std::make_unique<_FontListener>(listener);

    // Submission mutates the queue and cannot safely be rolled back here.
    auto handle = self->_commandQueue->decodeFont(
        std::move(fontBytes), fontListener.get(), requestID);

    uint64_t fontHandle = reinterpret_cast<uint64_t>(handle);
    self->_fontListeners[@(fontHandle)] = [NSValue
        valueWithPointer:fontListener.release()];

    return fontHandle;
  }];
}

#if !TARGET_OS_OSX || RIVE_MAC_CATALYST
- (uint64_t)decodeUIFont:(UIFont*)font
#else
- (uint64_t)decodeNSFont:(NSFont*)font
#endif
                listener:(id<RiveFontListener>)listener
               requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto fontListener = std::make_unique<_FontListener>(listener);
    auto riveFont = [RiveFont fontFromNativeFont:font useSystemShaper:YES];

    auto handle = self->_commandQueue->addExternalFont(
        std::move(riveFont), fontListener.get(), requestID);

    uint64_t fontHandle = reinterpret_cast<uint64_t>(handle);
    self->_fontListeners[@(fontHandle)] = [NSValue
        valueWithPointer:fontListener.release()];

    return fontHandle;
  }];
}

- (void)deleteFont:(uint64_t)font requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::FontHandle>(font);
    self->_commandQueue->deleteFont(handle, requestID);
  }];
}

- (void)deleteFontListener:(uint64_t)font
{
  [self executeCommand:^{
    NSValue* listenerValue = self->_fontListeners[@(font)];
    if (listenerValue)
    {
      _FontListener* listener = static_cast<_FontListener*>(
          listenerValue.pointerValue);
      delete listener;
      [self->_fontListeners removeObjectForKey:@(font)];
    }
  }];
}

- (void)addGlobalFontAsset:(NSString*)name
                fontHandle:(uint64_t)fontHandle
                 requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto stdName = std::string([name UTF8String]);
    auto handle = reinterpret_cast<rive::FontHandle>(fontHandle);
    self->_commandQueue->addGlobalFontAsset(stdName, handle, requestID);
  }];
}

- (void)removeGlobalFontAsset:(NSString*)name requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto stdName = std::string([name UTF8String]);
    self->_commandQueue->removeGlobalFontAsset(stdName, requestID);
  }];
}

#pragma mark - Audio

- (uint64_t)decodeAudio:(NSData*)data
               listener:(id<RiveAudioListener>)listener
              requestID:(uint64_t)requestID
{
  id<RiveAssetDataCopier> copier = _assetDataCopier;
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    std::vector<uint8_t> audioBytes;
    if (NSString* error = copyAssetData(copier, data, audioBytes))
    {
      [listener onAudioSourceError:0 requestID:requestID message:error];
      return 0;
    }

    auto audioListener = std::make_unique<_AudioListener>(listener);

    auto handle = self->_commandQueue->decodeAudio(
        std::move(audioBytes), audioListener.get(), requestID);

    uint64_t audioHandleUInt = reinterpret_cast<uint64_t>(handle);
    self->_audioListeners[@(audioHandleUInt)] = [NSValue
        valueWithPointer:audioListener.release()];

    return audioHandleUInt;
  }];
}

- (void)deleteAudio:(uint64_t)audio requestID:(uint64_t)requestID
{
  [self _executeCommandExpectingReply:^{
    auto handle = reinterpret_cast<rive::AudioSourceHandle>(audio);
    self->_commandQueue->deleteAudio(handle, requestID);
  }];
}

- (void)deleteAudioListener:(uint64_t)audio
{
  [self executeCommand:^{
    NSValue* listenerValue = self->_audioListeners[@(audio)];
    if (listenerValue)
    {
      _AudioListener* listener = static_cast<_AudioListener*>(
          listenerValue.pointerValue);
      delete listener;
      [self->_audioListeners removeObjectForKey:@(audio)];
    }
  }];
}

- (void)addGlobalAudioAsset:(NSString*)name
                audioHandle:(uint64_t)audioHandle
                  requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto stdName = std::string([name UTF8String]);
    auto handle = reinterpret_cast<rive::AudioSourceHandle>(audioHandle);
    self->_commandQueue->addGlobalAudioAsset(stdName, handle, requestID);
  }];
}

- (void)removeGlobalAudioAsset:(NSString*)name requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto stdName = std::string([name UTF8String]);
    self->_commandQueue->removeGlobalAudioAsset(stdName, requestID);
  }];
}

- (uint64_t)
    referenceNestedViewModelInstance:(uint64_t)viewModelInstanceHandle
                                path:(NSString*)path
                            observer:(id<RiveViewModelInstanceListener>)observer
                           requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    // Create a new listener for this specific observer
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    auto stdPath = std::string([path UTF8String]);
    auto vmiHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->referenceNestedViewModelInstance(
            vmiHandle, stdPath, listener.get(), requestID);

    // Store the listener so it doesn't get deallocated
    uint64_t returnHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(returnHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return returnHandle;
  }];
}

- (uint64_t)
    referenceListViewModelInstance:(uint64_t)viewModelInstanceHandle
                              path:(NSString*)path
                             index:(int)index
                          observer:(id<RiveViewModelInstanceListener>)observer
                         requestID:(uint64_t)requestID
{
  return [self _executeCommandExpectingReplyWithReturn:^uint64_t {
    auto listener = std::make_unique<_ViewModelInstanceListener>(observer);

    auto stdPath = std::string([path UTF8String]);
    auto vmiHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    rive::ViewModelInstanceHandle
        handle = self->_commandQueue->referenceListViewModelInstance(
            vmiHandle, stdPath, index, listener.get(), requestID);

    uint64_t returnHandle = reinterpret_cast<uint64_t>(handle);
    self->_viewModelInstanceListeners[@(returnHandle)] = [NSValue
        valueWithPointer:listener.release()];

    return returnHandle;
  }];
}

- (void)appendViewModelInstanceListViewModel:(uint64_t)viewModelInstanceHandle
                                        path:(NSString*)path
                                       value:(uint64_t)value
                                   requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto valueHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(value);
    self->_commandQueue->appendViewModelInstanceListViewModel(
        handle, stdPath, valueHandle, requestID);
  }];
}

- (void)insertViewModelInstanceListViewModel:(uint64_t)viewModelInstanceHandle
                                        path:(NSString*)path
                                       value:(uint64_t)value
                                       index:(int)index
                                   requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto valueHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(value);
    self->_commandQueue->insertViewModelInstanceListViewModel(
        handle, stdPath, valueHandle, index, requestID);
  }];
}

- (void)removeViewModelInstanceListViewModelAtIndex:
            (uint64_t)viewModelInstanceHandle
                                               path:(NSString*)path
                                              index:(int)index
                                              value:(uint64_t)value
                                          requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto valueHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(value);
    self->_commandQueue->removeViewModelInstanceListViewModel(
        handle, stdPath, index, valueHandle, requestID);
  }];
}

- (void)removeViewModelInstanceListViewModelByValue:
            (uint64_t)viewModelInstanceHandle
                                               path:(NSString*)path
                                              value:(uint64_t)value
                                          requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    auto valueHandle = reinterpret_cast<rive::ViewModelInstanceHandle>(value);
    self->_commandQueue->removeViewModelInstanceListViewModel(
        handle, stdPath, valueHandle, requestID);
  }];
}

- (void)swapViewModelInstanceListValues:(uint64_t)viewModelInstanceHandle
                                   path:(NSString*)path
                                atIndex:(int)atIndex
                              withIndex:(int)withIndex
                              requestID:(uint64_t)requestID
{
  [self executeCommand:^{
    auto handle = reinterpret_cast<rive::ViewModelInstanceHandle>(
        viewModelInstanceHandle);
    auto stdPath = std::string([path UTF8String]);
    self->_commandQueue->swapViewModelInstanceListValues(
        handle, stdPath, atIndex, withIndex, requestID);
  }];
}

#pragma mark - Private

/**
 * Returns the underlying C++ command queue instance.
 *
 * This method provides access to the C++ command queue for internal operations
 * and integration with other C++ components.
 *
 * @return A shared pointer to the C++ command queue
 */
- (rive::rcp<rive::CommandQueue>)commandQueue
{
  return _commandQueue;
}

/**
 * Asserts main-actor isolation, then executes a command block.
 *
 * Use only for commands that post no reply on success. A command whose reply
 * a caller waits for must use _executeCommandExpectingReply: instead, or that
 * reply waits for every later command in its server batch.
 *
 * Does nothing once the queue has disconnected: no server will run the
 * command, so queueing it would only hold on to what it captured.
 *
 * @param commandBlock The block containing the command logic to execute
 */
- (void)executeCommand:(void (^)(void))commandBlock
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  if (_isDisconnected)
  {
    return;
  }

  commandBlock();
}

/**
 * Asserts main-actor isolation, then executes a command block and returns its
 * result.
 *
 * Use only for commands that post no reply on success; see executeCommand:.
 *
 * @param commandBlock The block containing the command logic to execute
 * @return The result from the command block, or 0 (the null handle) once the
 *         queue has disconnected, when the block is not run
 */
- (uint64_t)executeCommandWithReturn:(uint64_t (^)(void))commandBlock
{
  [_RiveMainActor
      assertIsolated:@"Worker calls must be made on the MainActor."];
  if (_isDisconnected)
  {
    return 0;
  }

  return commandBlock();
}

/**
 * Queues an in-order signal on the server directly after the command just
 * queued.
 *
 * The server otherwise only signals once a batch ends, so a reply would wait
 * for every command after it in the same batch, however slow. The signal runs
 * as soon as the server has finished the preceding command, and delivers its
 * reply while the server moves on. The raw queue pointer is safe: the queue
 * owns this callback until the server runs it.
 *
 * For example, three images of about 40 ms each, decoded at once. The first
 * forms its own batch; the other two are queued while it decodes, so they
 * share the next one:
 *
 *   Without the signal        With the signal
 *   decode B                  decode B
 *   decode C                  signal   <- B delivered at ~80 ms
 *   (batch ends, signal)      decode C
 *                             signal   <- C delivered at ~120 ms
 *
 * Without it, B's reply waits for C and both arrive at ~120 ms.
 *
 * Does nothing once the queue has disconnected, like the commands it follows.
 */
- (void)_enqueueWake
{
  if (_isDisconnected)
  {
    return;
  }
  rive::CommandQueue* queue = _commandQueue.get();
  dispatch_source_t wakeSource = _wakeSource;
  _commandQueue->runOnce([queue, wakeSource](rive::CommandServer*) {
    _RiveCommandQueueWakeIfNeeded(queue, wakeSource);
  });
}

/**
 * Executes a command whose server-side handling posts a reply on success,
 * then queues a signal so that reply is delivered as soon as it is posted.
 *
 * @param commandBlock The block containing the command logic to execute
 */
- (void)_executeCommandExpectingReply:(void (^)(void))commandBlock
{
  [self executeCommand:commandBlock];
  [self _enqueueWake];
}

/**
 * Executes a command whose server-side handling posts a reply on success and
 * returns its result, then queues a signal so that reply is delivered as soon
 * as it is posted.
 *
 * @param commandBlock The block containing the command logic to execute
 * @return The result from the command block
 */
- (uint64_t)_executeCommandExpectingReplyWithReturn:
    (uint64_t (^)(void))commandBlock
{
  uint64_t result = [self executeCommandWithReturn:commandBlock];
  [self _enqueueWake];
  return result;
}

/**
 * Synchronously delivers every message the command server has posted. See
 * the protocol declaration for when this runs. The queue keeps itself alive
 * for the duration of the drain.
 */
- (void)processMessages
{
  if (_isDisconnected)
  {
    return;
  }
  // A listener called from this drain can disconnect and release every other
  // reference to this queue, after which the server thread drops its own.
  // Deallocating here would free the listeners and the C++ queue mid-drain,
  // so hold a reference until the drain returns.
  NS_VALID_UNTIL_END_OF_SCOPE RiveCommandQueue* strongSelf = self;
  _commandQueue->processMessages();
}

@end

NS_ASSUME_NONNULL_END
