//
//  MockCommandQueue.swift
//  RiveRuntime
//
//  Created by David Skuza on 5/27/25.
//  Copyright © 2025 Rive. All rights reserved.
//

import Foundation
import UIKit
@testable import RiveRuntime

class MockCommandQueue: CommandQueueProtocol {
    private(set) var fileHandle: UInt64 = 0
    private(set) var artboardHandle: UInt64 = 0
    private(set) var stateMachineHandle: UInt64 = 0
    private(set) var viewModelInstanceHandle: UInt64 = 0

    private var _nextRequestID: UInt64 = 0
    var nextRequestID: UInt64 {
        let current = _nextRequestID
        _nextRequestID += 1
        return current
    }

    private var loadFileStub: ((Data, any FileListener, UInt64) -> UInt64)?
    private var disconnectStub: (() -> Void)?
    private var deleteFileStub: ((UInt64, UInt64) -> Void)?
    private var deleteFileListenerStub: ((UInt64) -> Void)?
    private var requestArtboardNamesStub: ((UInt64, UInt64) -> Void)?
    private var requestViewModelNamesStub: ((UInt64, UInt64) -> Void)?
    private var requestGlobalViewModelNamesStub: ((UInt64, UInt64) -> Void)?
    private var requestViewModelEnumsStub: ((UInt64, UInt64) -> Void)?
    private var requestViewModelInstanceNamesStub: ((UInt64, String, UInt64) -> Void)?
    private var requestFileAssetsStub: ((UInt64, UInt64) -> Void)?
    private var requestViewModelPropertyDefinitionsStub: ((UInt64, String, UInt64) -> Void)?
    private var createDefaultArtboardStub: ((UInt64, any ArtboardListener, UInt64) -> UInt64)?
    private var createArtboardNamedStub: ((String, UInt64, any ArtboardListener, UInt64) -> UInt64)?
    private var requestStateMachineNamesStub: ((UInt64, UInt64) -> Void)?
    private var requestDefaultViewModelInfoStub: ((UInt64, UInt64, UInt64) -> Void)?
    private var createDefaultStateMachineStub: ((UInt64, any StateMachineListener, UInt64) -> UInt64)?
    private var createStateMachineNamedStub: ((String, UInt64, any StateMachineListener, UInt64) -> UInt64)?
    private var createBlankViewModelInstanceStub: ((UInt64, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var createBlankViewModelInstanceNamedStub: ((String, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var createDefaultViewModelInstanceStub: ((UInt64, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var createDefaultViewModelInstanceNamedStub: ((String, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var createViewModelInstanceNamedForArtboardStub: ((String, UInt64, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var createViewModelInstanceNamedStub: ((String, String, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var referenceNestedViewModelInstanceStub: ((UInt64, String, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var referenceListViewModelInstanceStub: ((UInt64, String, Int32, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private var deleteViewModelInstanceStub: ((UInt64, UInt64) -> Void)?
    private var deleteViewModelInstanceListenerStub: ((UInt64) -> Void)?
    private var requestViewModelInstanceStringStub: ((UInt64, String, UInt64) -> Void)?
    private var requestViewModelInstanceNumberStub: ((UInt64, String, UInt64) -> Void)?
    private var requestViewModelInstanceBoolStub: ((UInt64, String, UInt64) -> Void)?
    private var requestViewModelInstanceColorStub: ((UInt64, String, UInt64) -> Void)?
    private var requestViewModelInstanceEnumStub: ((UInt64, String, UInt64) -> Void)?
    private var requestViewModelInstanceListSizeStub: ((UInt64, String, UInt64) -> Void)?
    private var requestViewModelInstanceViewModelNameStub: ((UInt64, UInt64) -> Void)?
    private var requestViewModelInstanceNameStub: ((UInt64, UInt64) -> Void)?
    private(set) var requestViewModelInstanceViewModelNameCallCount = 0
    private(set) var requestViewModelInstanceNameCallCount = 0
    private(set) var setViewModelInstanceStringCalls: [SetViewModelInstanceStringCall] = []
    private(set) var setViewModelInstanceNumberCalls: [SetViewModelInstanceNumberCall] = []
    private(set) var setViewModelInstanceBoolCalls: [SetViewModelInstanceBoolCall] = []
    private(set) var setViewModelInstanceColorCalls: [SetViewModelInstanceColorCall] = []
    private(set) var setViewModelInstanceEnumCalls: [SetViewModelInstanceEnumCall] = []
    private(set) var setViewModelInstanceImageCalls: [SetViewModelInstanceImageCall] = []
    private(set) var setViewModelInstanceFontCalls: [SetViewModelInstanceFontCall] = []
    private(set) var setViewModelInstanceBlobCalls: [SetViewModelInstanceBlobCall] = []
    private(set) var setViewModelInstanceArtboardCalls: [SetViewModelInstanceArtboardCall] = []
    private(set) var setViewModelInstanceNestedViewModelCalls: [SetViewModelInstanceNestedViewModelCall] = []
    private(set) var fireViewModelTriggerCalls: [FireViewModelTriggerCall] = []
    private(set) var subscribeToViewModelPropertyCalls: [SubscribeToViewModelPropertyCall] = []
    private(set) var unsubscribeToViewModelPropertyCalls: [UnsubscribeToViewModelPropertyCall] = []
    private(set) var referenceNestedViewModelInstanceCalls: [ReferenceNestedViewModelInstanceCall] = []
    private(set) var referenceListViewModelInstanceCalls: [ReferenceListViewModelInstanceCall] = []
    private(set) var appendViewModelInstanceListViewModelCalls: [AppendViewModelInstanceListViewModelCall] = []
    private(set) var insertViewModelInstanceListViewModelCalls: [InsertViewModelInstanceListViewModelCall] = []
    private(set) var removeViewModelInstanceListViewModelAtIndexCalls: [RemoveViewModelInstanceListViewModelAtIndexCall] = []
    private(set) var removeViewModelInstanceListViewModelByValueCalls: [RemoveViewModelInstanceListViewModelByValueCall] = []
    private(set) var swapViewModelInstanceListValuesCalls: [SwapViewModelInstanceListValuesCall] = []
    private var viewModelInstanceObservers: [UInt64: ViewModelInstanceListener] = [:]
    private var unsubscribeStub: ((UInt64, String, RiveViewModelInstanceDataType, UInt64) -> Void)?

    private(set) var processMessagesCalls: [ProcessMessagesCall] = []
    private(set) var disconnectCalls: [DisconnectCall] = []
    private(set) var drawCalls: [DrawCall] = []
    private(set) var loadFileCalls: [LoadFileCall] = []
    private(set) var deleteFileCalls: [DeleteFileCall] = []
    private(set) var deleteFileListenerCalls: [DeleteFileListenerCall] = []
    private(set) var requestArtboardNamesCalls: [RequestArtboardNamesCall] = []
    private(set) var requestViewModelNamesCalls: [RequestViewModelNamesCall] = []
    private(set) var requestGlobalViewModelNamesCalls: [RequestGlobalViewModelNamesCall] = []
    private(set) var requestViewModelEnumsCalls: [RequestViewModelEnumsCall] = []
    private(set) var requestViewModelInstanceNamesCalls: [RequestViewModelInstanceNamesCall] = []
    private(set) var requestFileAssetsCalls: [RequestFileAssetsCall] = []
    private(set) var requestViewModelPropertyDefinitionsCalls: [RequestViewModelPropertyDefinitionsCall] = []
    private(set) var createDefaultArtboardCalls: [CreateDefaultArtboardCall] = []
    private(set) var createArtboardNamedCalls: [CreateArtboardNamedCall] = []
    private(set) var requestStateMachineNamesCalls: [RequestStateMachineNamesCall] = []
    private(set) var requestDefaultViewModelInfoCalls: [RequestDefaultViewModelInfoCall] = []
    private(set) var createDefaultStateMachineCalls: [CreateDefaultStateMachineCall] = []
    private(set) var createStateMachineNamedCalls: [CreateStateMachineNamedCall] = []
    private(set) var deleteViewModelInstanceCalls: [DeleteViewModelInstanceCall] = []
    private(set) var deleteViewModelInstanceListenerCalls: [DeleteViewModelInstanceListenerCall] = []

    private var deleteArtboardStub: ((UInt64, UInt64) -> Void)?
    private var deleteArtboardListenerStub: ((UInt64) -> Void)?
    private(set) var deleteArtboardCalls: [DeleteArtboardCall] = []
    private(set) var deleteArtboardListenerCalls: [DeleteArtboardListenerCall] = []
    private var setArtboardSizeStub: ((UInt64, Float, Float, Float, UInt64) -> Void)?
    private(set) var setArtboardSizeCalls: [SetArtboardSizeCall] = []
    private var resetArtboardSizeStub: ((UInt64, UInt64) -> Void)?
    private(set) var resetArtboardSizeCalls: [ResetArtboardSizeCall] = []
    private var setArtboardVolumeStub: ((UInt64, Float, UInt64) -> Void)?
    private(set) var setArtboardVolumeCalls: [SetArtboardVolumeCall] = []
    private var requestArtboardVolumeStub: ((UInt64, UInt64) -> Void)?
    private(set) var requestArtboardVolumeCalls: [RequestArtboardVolumeCall] = []
    private(set) var setArtboardDisplayScaleCalls: [SetArtboardDisplayScaleCall] = []
    private var requestArtboardSizeStub: ((UInt64, UInt64) -> Void)?
    private(set) var requestArtboardSizeCalls: [RequestArtboardSizeCall] = []
    private var advanceStateMachineStub: ((UInt64, TimeInterval, UInt64) -> Void)?
    private(set) var advanceStateMachineCalls: [AdvanceStateMachineCall] = []
    private var deleteStateMachineStub: ((UInt64) -> Void)?
    private(set) var deleteStateMachineCalls: [DeleteStateMachineCall] = []
    private var deleteStateMachineListenerStub: ((UInt64) -> Void)?
    private(set) var deleteStateMachineListenerCalls: [DeleteStateMachineListenerCall] = []
    private var bindViewModelInstanceStub: ((UInt64, UInt64, UInt64) -> Void)?
    private(set) var bindViewModelInstanceCalls: [BindViewModelInstanceCall] = []
    private var setViewModelInstanceStub: ((UInt64, UInt64, UInt64) -> Void)?
    private(set) var setViewModelInstanceCalls: [SetViewModelInstanceCall] = []
    private var mainViewModelInstanceStub: ((UInt64, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private(set) var mainViewModelInstanceCalls: [MainViewModelInstanceCall] = []
    private var setGlobalViewModelInstanceStub: ((UInt64, String, UInt64, UInt64) -> Void)?
    private(set) var setGlobalViewModelInstanceCalls: [SetGlobalViewModelInstanceCall] = []
    private var globalViewModelInstanceStub: ((UInt64, String, any ViewModelInstanceListener, UInt64) -> UInt64)?
    private(set) var globalViewModelInstanceCalls: [GlobalViewModelInstanceCall] = []
    private var bindStub: ((UInt64, UInt64) -> Void)?
    private(set) var bindCalls: [BindCall] = []

    private var keyInputSynchronizedStub: ((KeyInputCall) -> Bool)?
    private(set) var keyInputSynchronizedCalls: [KeyInputCall] = []
    private var focusInDirectionSynchronizedStub: ((DirectionalFocusCall) -> Bool)?
    private(set) var focusInDirectionSynchronizedCalls: [DirectionalFocusCall] = []
    private var focusNextWithResultSynchronizedStub: ((UInt64) -> CommandQueueFocusTraversalResult)?
    private(set) var focusNextWithResultSynchronizedCalls: [FocusTraversalCall] = []
    private var focusPreviousWithResultSynchronizedStub: ((UInt64) -> CommandQueueFocusTraversalResult)?
    private(set) var focusPreviousWithResultSynchronizedCalls: [FocusTraversalCall] = []
    private var requestHasFocusNodesStub: ((UInt64, UInt64) -> Void)?
    private(set) var requestHasFocusNodesCalls: [FocusCall] = []
    private var requestFocusStateStub: ((UInt64, UInt64) -> Void)?
    private(set) var requestFocusStateCalls: [FocusCall] = []
    private var clearFocusStub: ((UInt64, UInt64) -> Void)?
    private(set) var clearFocusCalls: [FocusCall] = []

    private var enableSemanticsStub: ((UInt64, UInt64) -> Void)?
    private(set) var enableSemanticsCalls: [EnableSemanticsCall] = []
    private var drainSemanticsDiffStub: ((UInt64, RiveConfigurationFit, RiveConfigurationAlignment, Float, CGSize, UInt64) -> Void)?
    private(set) var drainSemanticsDiffCalls: [DrainSemanticsDiffCall] = []
    private var fireSemanticActionStub: ((UInt64, UInt32, SemanticActionType, UInt64) -> Void)?
    private(set) var fireSemanticActionCalls: [FireSemanticActionCall] = []
    private var requestSemanticFocusStub: ((UInt64, UInt32, UInt64) -> Void)?
    private(set) var requestSemanticFocusCalls: [RequestSemanticFocusCall] = []
    private var clearSemanticFocusStub: ((UInt64, UInt64) -> Void)?
    private(set) var clearSemanticFocusCalls: [ClearSemanticFocusCall] = []

    private var pointerMoveStub: ((UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void)?
    private(set) var pointerMoveCalls: [PointerMoveCall] = []
    private var pointerDownStub: ((UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void)?
    private(set) var pointerDownCalls: [PointerDownCall] = []
    private var pointerUpStub: ((UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void)?
    private(set) var pointerUpCalls: [PointerUpCall] = []
    private var pointerExitStub: ((UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void)?
    private(set) var pointerExitCalls: [PointerExitCall] = []
    private(set) var canLockPointerCalls: [(stateMachineHandle: UInt64, value: Bool)] = []
    private(set) var pointerLockChangedCalls: [(stateMachineHandle: UInt64, locked: Bool)] = []
    private(set) var pointerMoveRelativeCalls: [(stateMachineHandle: UInt64, id: Int32, movement: CGPoint)] = []
    
    private var decodeImageStub: ((Data, any RenderImageListener, UInt64) -> UInt64)?
    private(set) var decodeImageCalls: [DecodeImageCall] = []
    private var deleteImageStub: ((UInt64, UInt64) -> Void)?
    private var deleteImageListenerStub: ((UInt64) -> Void)?
    private(set) var deleteImageCalls: [DeleteImageCall] = []
    private(set) var deleteImageListenerCalls: [DeleteImageListenerCall] = []
    private(set) var addGlobalImageAssetCalls: [AddGlobalImageAssetCall] = []
    private(set) var removeGlobalImageAssetCalls: [RemoveGlobalImageAssetCall] = []
    private var renderImageHandle: UInt64 = 0
    private var renderImageListeners: [UInt64: RenderImageListener] = [:]
    
    private var decodeFontStub: ((Data, any FontListener, UInt64) -> UInt64)?
    private(set) var decodeFontCalls: [DecodeFontCall] = []
    private var decodeUIFontStub: ((UIFont, any FontListener, UInt64) -> UInt64)?
    private(set) var decodeUIFontCalls: [DecodeUIFontCall] = []
    private var deleteFontStub: ((UInt64) -> Void)?
    private var deleteFontListenerStub: ((UInt64) -> Void)?
    private(set) var deleteFontCalls: [DeleteFontCall] = []
    private(set) var deleteFontListenerCalls: [DeleteFontListenerCall] = []
    private(set) var addGlobalFontAssetCalls: [AddGlobalFontAssetCall] = []
    private(set) var removeGlobalFontAssetCalls: [RemoveGlobalFontAssetCall] = []
    private var fontHandle: UInt64 = 0
    private var fontListeners: [UInt64: FontListener] = [:]

    private var decodeBlobStub: ((Data, any BlobListener, UInt64) -> UInt64)?
    private(set) var decodeBlobCalls: [DecodeBlobCall] = []
    private var deleteBlobStub: ((UInt64) -> Void)?
    private var deleteBlobListenerStub: ((UInt64) -> Void)?
    private(set) var deleteBlobCalls: [DeleteBlobCall] = []
    private(set) var deleteBlobListenerCalls: [DeleteBlobListenerCall] = []
    private var blobHandle: UInt64 = 0
    private var blobListeners: [UInt64: BlobListener] = [:]

    private var decodeAudioStub: ((Data, any AudioListener, UInt64) -> UInt64)?
    private(set) var decodeAudioCalls: [DecodeAudioCall] = []
    private var deleteAudioStub: ((UInt64) -> Void)?
    private var deleteAudioListenerStub: ((UInt64) -> Void)?
    private(set) var deleteAudioCalls: [DeleteAudioCall] = []
    private(set) var deleteAudioListenerCalls: [DeleteAudioListenerCall] = []
    private(set) var addGlobalAudioAssetCalls: [AddGlobalAudioAssetCall] = []
    private(set) var removeGlobalAudioAssetCalls: [RemoveGlobalAudioAssetCall] = []
    private var audioHandle: UInt64 = 0
    private var audioListeners: [UInt64: AudioListener] = [:]

    func releaseAssetListeners() {
        decodeImageCalls.removeAll()
        decodeFontCalls.removeAll()
        decodeUIFontCalls.removeAll()
        decodeBlobCalls.removeAll()
        decodeAudioCalls.removeAll()
        renderImageListeners.removeAll()
        fontListeners.removeAll()
        blobListeners.removeAll()
        audioListeners.removeAll()
    }

    func processMessages() {
        processMessagesCalls.append(ProcessMessagesCall())
    }

    func stubDisconnect(_ stub: @escaping () -> Void) {
        disconnectStub = stub
    }

    func disconnect() {
        disconnectCalls.append(DisconnectCall())
        disconnectStub?()
    }

    func stubLoadFile(_ stub: @escaping (Data, any FileListener, UInt64) -> UInt64) {
        loadFileStub = stub
    }

    func stubDeleteFile(_ stub: @escaping (UInt64, UInt64) -> Void) {
        deleteFileStub = stub
    }

    func stubDeleteFileListener(_ stub: @escaping (UInt64) -> Void) {
        deleteFileListenerStub = stub
    }

    func stubRequestArtboardNames(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestArtboardNamesStub = stub
    }
    
    func stubRequestViewModelNames(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestViewModelNamesStub = stub
    }

    func stubRequestGlobalViewModelNames(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestGlobalViewModelNamesStub = stub
    }
    
    func stubRequestViewModelEnums(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestViewModelEnumsStub = stub
    }
    
    func stubRequestViewModelInstanceNames(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelInstanceNamesStub = stub
    }
    
    func stubRequestFileAssets(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestFileAssetsStub = stub
    }

    func stubRequestViewModelPropertyDefinitions(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelPropertyDefinitionsStub = stub
    }
    
    func stubCreateDefaultArtboard(_ stub: @escaping (UInt64, any ArtboardListener, UInt64) -> UInt64) {
        createDefaultArtboardStub = stub
    }

    func stubCreateArtboardNamed(_ stub: @escaping (String, UInt64, any ArtboardListener, UInt64) -> UInt64) {
        createArtboardNamedStub = stub
    }

    func stubRequestStateMachineNames(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestStateMachineNamesStub = stub
    }
    
    func stubRequestDefaultViewModelInfo(_ stub: @escaping (UInt64, UInt64, UInt64) -> Void) {
        requestDefaultViewModelInfoStub = stub
    }
    
    func stubCreateDefaultStateMachine(_ stub: @escaping (UInt64, any StateMachineListener, UInt64) -> UInt64) {
        createDefaultStateMachineStub = stub
    }

    func stubCreateStateMachineNamed(_ stub: @escaping (String, UInt64, any StateMachineListener, UInt64) -> UInt64) {
        createStateMachineNamedStub = stub
    }
    
    func stubCreateBlankViewModelInstance(_ stub: @escaping (UInt64, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64) {
        createBlankViewModelInstanceStub = stub
    }
    
    func stubCreateBlankViewModelInstanceNamed(_ stub: @escaping (String, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64) {
        createBlankViewModelInstanceNamedStub = stub
    }
    
    func stubCreateDefaultViewModelInstance(_ stub: @escaping (UInt64, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64) {
        createDefaultViewModelInstanceStub = stub
    }
    
    func stubCreateDefaultViewModelInstanceNamed(_ stub: @escaping (String, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64) {
        createDefaultViewModelInstanceNamedStub = stub
    }
    
    func stubCreateViewModelInstanceNamedForArtboard(_ stub: @escaping (String, UInt64, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64) {
        createViewModelInstanceNamedForArtboardStub = stub
    }
    
    func stubCreateViewModelInstanceNamed(_ stub: @escaping (String, String, UInt64, any ViewModelInstanceListener, UInt64) -> UInt64) {
        createViewModelInstanceNamedStub = stub
    }

    func stubDeleteViewModelInstance(_ stub: @escaping (UInt64, UInt64) -> Void) {
        deleteViewModelInstanceStub = stub
    }

    func stubDeleteViewModelInstanceListener(_ stub: @escaping (UInt64) -> Void) {
        deleteViewModelInstanceListenerStub = stub
    }
    
    func stubRequestViewModelInstanceString(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelInstanceStringStub = stub
    }
    
    func stubRequestViewModelInstanceNumber(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelInstanceNumberStub = stub
    }
    
    func stubRequestViewModelInstanceBool(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelInstanceBoolStub = stub
    }
    
    func stubRequestViewModelInstanceColor(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelInstanceColorStub = stub
    }
    
    func stubRequestViewModelInstanceEnum(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelInstanceEnumStub = stub
    }
    
    func stubUnsubscribeToViewModelProperty(_ stub: @escaping (UInt64, String, RiveViewModelInstanceDataType, UInt64) -> Void) {
        unsubscribeStub = stub
    }

    func stubDeleteArtboard(_ stub: @escaping (UInt64, UInt64) -> Void) {
        deleteArtboardStub = stub
    }

    func stubDeleteArtboardListener(_ stub: @escaping (UInt64) -> Void) {
        deleteArtboardListenerStub = stub
    }

    func stubSetArtboardSize(_ stub: @escaping (UInt64, Float, Float, Float, UInt64) -> Void) {
        setArtboardSizeStub = stub
    }

    func stubResetArtboardSize(_ stub: @escaping (UInt64, UInt64) -> Void) {
        resetArtboardSizeStub = stub
    }

    func stubSetArtboardVolume(_ stub: @escaping (UInt64, Float, UInt64) -> Void) {
        setArtboardVolumeStub = stub
    }

    func stubRequestArtboardVolume(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestArtboardVolumeStub = stub
    }

    func stubRequestArtboardSize(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestArtboardSizeStub = stub
    }

    func stubAdvanceStateMachine(_ stub: @escaping (UInt64, TimeInterval, UInt64) -> Void) {
        advanceStateMachineStub = stub
    }

    func stubDeleteStateMachine(_ stub: @escaping (UInt64) -> Void) {
        deleteStateMachineStub = stub
    }

    func stubDeleteStateMachineListener(_ stub: @escaping (UInt64) -> Void) {
        deleteStateMachineListenerStub = stub
    }

    func stubBindViewModelInstance(_ stub: @escaping (UInt64, UInt64, UInt64) -> Void) {
        bindViewModelInstanceStub = stub
    }

    func stubSetViewModelInstance(_ stub: @escaping (UInt64, UInt64, UInt64) -> Void) {
        setViewModelInstanceStub = stub
    }

    func stubMainViewModelInstance(_ stub: @escaping (UInt64, any ViewModelInstanceListener, UInt64) -> UInt64) {
        mainViewModelInstanceStub = stub
    }

    func stubSetGlobalViewModelInstance(_ stub: @escaping (UInt64, String, UInt64, UInt64) -> Void) {
        setGlobalViewModelInstanceStub = stub
    }

    func stubGlobalViewModelInstance(_ stub: @escaping (UInt64, String, any ViewModelInstanceListener, UInt64) -> UInt64) {
        globalViewModelInstanceStub = stub
    }

    func stubBind(_ stub: @escaping (UInt64, UInt64) -> Void) {
        bindStub = stub
    }

    func stubKeyInputSynchronized(_ stub: @escaping (KeyInputCall) -> Bool) {
        keyInputSynchronizedStub = stub
    }

    func stubFocusInDirectionSynchronized(_ stub: @escaping (DirectionalFocusCall) -> Bool) {
        focusInDirectionSynchronizedStub = stub
    }

    func stubRequestHasFocusNodes(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestHasFocusNodesStub = stub
    }

    func stubFocusNextWithResultSynchronized(_ stub: @escaping (UInt64) -> CommandQueueFocusTraversalResult) {
        focusNextWithResultSynchronizedStub = stub
    }

    func stubFocusPreviousWithResultSynchronized(_ stub: @escaping (UInt64) -> CommandQueueFocusTraversalResult) {
        focusPreviousWithResultSynchronizedStub = stub
    }

    func stubRequestFocusState(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestFocusStateStub = stub
    }

    func stubClearFocus(_ stub: @escaping (UInt64, UInt64) -> Void) {
        clearFocusStub = stub
    }

    func stubEnableSemantics(_ stub: @escaping (UInt64, UInt64) -> Void) {
        enableSemanticsStub = stub
    }

    func stubDrainSemanticsDiff(_ stub: @escaping (UInt64, RiveConfigurationFit, RiveConfigurationAlignment, Float, CGSize, UInt64) -> Void) {
        drainSemanticsDiffStub = stub
    }

    func stubFireSemanticAction(_ stub: @escaping (UInt64, UInt32, SemanticActionType, UInt64) -> Void) {
        fireSemanticActionStub = stub
    }

    func stubRequestSemanticFocus(_ stub: @escaping (UInt64, UInt32, UInt64) -> Void) {
        requestSemanticFocusStub = stub
    }

    func stubClearSemanticFocus(_ stub: @escaping (UInt64, UInt64) -> Void) {
        clearSemanticFocusStub = stub
    }

    func stubPointerMove(_ stub: @escaping (UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void) {
        pointerMoveStub = stub
    }
    
    func stubPointerDown(_ stub: @escaping (UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void) {
        pointerDownStub = stub
    }
    
    func stubPointerUp(_ stub: @escaping (UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void) {
        pointerUpStub = stub
    }
    
    func stubPointerExit(_ stub: @escaping (UInt64, Int32, CGPoint, CGSize, RiveConfigurationFit, RiveConfigurationAlignment, Float, UInt64) -> Void) {
        pointerExitStub = stub
    }
    
    func stubDecodeImage(_ stub: @escaping (Data, any RenderImageListener, UInt64) -> UInt64) {
        decodeImageStub = stub
    }
    
    func stubDeleteImage(_ stub: @escaping (UInt64, UInt64) -> Void) {
        deleteImageStub = stub
    }

    func stubDeleteImageListener(_ stub: @escaping (UInt64) -> Void) {
        deleteImageListenerStub = stub
    }
    
    func stubDecodeFont(_ stub: @escaping (Data, any FontListener, UInt64) -> UInt64) {
        decodeFontStub = stub
    }

    func stubDecodeBlob(_ stub: @escaping (Data, any BlobListener, UInt64) -> UInt64) {
        decodeBlobStub = stub
    }

    func stubDecodeUIFont(_ stub: @escaping (UIFont, any FontListener, UInt64) -> UInt64) {
        decodeUIFontStub = stub
    }
    
    func stubDeleteFont(_ stub: @escaping (UInt64) -> Void) {
        deleteFontStub = stub
    }

    func stubDeleteBlob(_ stub: @escaping (UInt64) -> Void) {
        deleteBlobStub = stub
    }

    func stubDeleteFontListener(_ stub: @escaping (UInt64) -> Void) {
        deleteFontListenerStub = stub
    }

    func stubDeleteBlobListener(_ stub: @escaping (UInt64) -> Void) {
        deleteBlobListenerStub = stub
    }
    
    func stubDecodeAudio(_ stub: @escaping (Data, any AudioListener, UInt64) -> UInt64) {
        decodeAudioStub = stub
    }
    
    func stubDeleteAudio(_ stub: @escaping (UInt64) -> Void) {
        deleteAudioStub = stub
    }

    func stubDeleteAudioListener(_ stub: @escaping (UInt64) -> Void) {
        deleteAudioListenerStub = stub
    }

    func loadFile(_ data: Data, deferDecoding: Bool, runtimeExtensionGrants: [String], observer: any FileListener, requestID: UInt64) -> UInt64 {
        loadFileCalls.append(LoadFileCall(data: data, deferDecoding: deferDecoding, runtimeExtensionGrants: runtimeExtensionGrants, requestID: requestID))
        if let stub = loadFileStub {
            return stub(data, observer, requestID)
        }
        fileHandle += 1
        return fileHandle
    }
    
    func requestArtboardNames(_ fileHandle: UInt64, requestID: UInt64) {
        requestArtboardNamesCalls.append(RequestArtboardNamesCall(fileHandle: fileHandle, requestID: requestID))
        requestArtboardNamesStub?(fileHandle, requestID)
    }
    
    func requestViewModelNames(_ fileHandle: UInt64, requestID: UInt64) {
        requestViewModelNamesCalls.append(RequestViewModelNamesCall(fileHandle: fileHandle, requestID: requestID))
        requestViewModelNamesStub?(fileHandle, requestID)
    }

    func requestGlobalViewModelNames(_ fileHandle: UInt64, requestID: UInt64) {
        requestGlobalViewModelNamesCalls.append(
            RequestGlobalViewModelNamesCall(
                fileHandle: fileHandle,
                requestID: requestID
            )
        )
        requestGlobalViewModelNamesStub?(fileHandle, requestID)
    }
    
    func requestViewModelEnums(_ fileHandle: UInt64, requestID: UInt64) {
        requestViewModelEnumsCalls.append(RequestViewModelEnumsCall(fileHandle: fileHandle, requestID: requestID))
        requestViewModelEnumsStub?(fileHandle, requestID)
    }
    
    func requestViewModelInstanceNames(_ fileHandle: UInt64, viewModelName: String, requestID: UInt64) {
        requestViewModelInstanceNamesCalls.append(RequestViewModelInstanceNamesCall(fileHandle: fileHandle, viewModelName: viewModelName, requestID: requestID))
        requestViewModelInstanceNamesStub?(fileHandle, viewModelName, requestID)
    }
    
    func requestFileAssets(_ fileHandle: UInt64, requestID: UInt64) {
        requestFileAssetsCalls.append(RequestFileAssetsCall(fileHandle: fileHandle, requestID: requestID))
        requestFileAssetsStub?(fileHandle, requestID)
    }

    func requestViewModelPropertyDefinitions(_ fileHandle: UInt64, viewModelName: String, requestID: UInt64) {
        requestViewModelPropertyDefinitionsCalls.append(RequestViewModelPropertyDefinitionsCall(fileHandle: fileHandle, viewModelName: viewModelName, requestID: requestID))
        requestViewModelPropertyDefinitionsStub?(fileHandle, viewModelName, requestID)
    }

    func createDefaultArtboard(fromFile fileHandle: UInt64, observer: any ArtboardListener, requestID: UInt64) -> UInt64 {
        createDefaultArtboardCalls.append(CreateDefaultArtboardCall(fileHandle: fileHandle, observer: observer))
        if let stub = createDefaultArtboardStub {
            return stub(fileHandle, observer, requestID)
        }
        artboardHandle += 1
        return artboardHandle
    }

    func createArtboardNamed(_ name: String, fromFile fileHandle: UInt64, observer: any ArtboardListener, requestID: UInt64) -> UInt64 {
        createArtboardNamedCalls.append(CreateArtboardNamedCall(name: name, fileHandle: fileHandle, observer: observer))
        if let stub = createArtboardNamedStub {
            return stub(name, fileHandle, observer, requestID)
        }
        artboardHandle += 1
        return artboardHandle
    }
    
    func deleteFile(_ file: UInt64, requestID: UInt64) {
        deleteFileCalls.append(DeleteFileCall(fileHandle: file, requestID: requestID))
        deleteFileStub?(file, requestID)
    }

    func deleteFileListener(_ file: UInt64) {
        deleteFileListenerCalls.append(DeleteFileListenerCall(fileHandle: file))
        deleteFileListenerStub?(file)
    }

    func deleteArtboard(_ artboard: UInt64, requestID: UInt64) {
        deleteArtboardCalls.append(DeleteArtboardCall(artboardHandle: artboard, requestID: requestID))
        deleteArtboardStub?(artboard, requestID)
    }

    func deleteArtboardListener(_ artboard: UInt64) {
        deleteArtboardListenerCalls.append(DeleteArtboardListenerCall(artboardHandle: artboard))
        deleteArtboardListenerStub?(artboard)
    }

    func setArtboardSize(_ artboardHandle: UInt64, width: Float, height: Float, scale: Float, requestID: UInt64) {
        setArtboardSizeCalls.append(SetArtboardSizeCall(artboardHandle: artboardHandle, width: width, height: height, scale: scale, requestID: requestID))
        setArtboardSizeStub?(artboardHandle, width, height, scale, requestID)
    }

    func resetArtboardSize(_ artboardHandle: UInt64, requestID: UInt64) {
        resetArtboardSizeCalls.append(ResetArtboardSizeCall(artboardHandle: artboardHandle, requestID: requestID))
        resetArtboardSizeStub?(artboardHandle, requestID)
    }

    func setArtboardVolume(_ artboardHandle: UInt64, volume: Float, requestID: UInt64) {
        setArtboardVolumeCalls.append(SetArtboardVolumeCall(artboardHandle: artboardHandle, volume: volume, requestID: requestID))
        setArtboardVolumeStub?(artboardHandle, volume, requestID)
    }

    func requestArtboardVolume(_ artboardHandle: UInt64, requestID: UInt64) {
        requestArtboardVolumeCalls.append(RequestArtboardVolumeCall(artboardHandle: artboardHandle, requestID: requestID))
        requestArtboardVolumeStub?(artboardHandle, requestID)
    }

    func setArtboardDisplayScale(_ artboardHandle: UInt64, scale: Float, requestID: UInt64) {
        setArtboardDisplayScaleCalls.append(SetArtboardDisplayScaleCall(artboardHandle: artboardHandle, scale: scale, requestID: requestID))
    }

    func requestArtboardSize(_ artboardHandle: UInt64, requestID: UInt64) {
        requestArtboardSizeCalls.append(RequestArtboardSizeCall(artboardHandle: artboardHandle, requestID: requestID))
        requestArtboardSizeStub?(artboardHandle, requestID)
    }

    func requestStateMachineNames(_ artboardHandle: UInt64, requestID: UInt64) {
        requestStateMachineNamesCalls.append(RequestStateMachineNamesCall(artboardHandle: artboardHandle, requestID: requestID))
        requestStateMachineNamesStub?(artboardHandle, requestID)
    }

    func requestDefaultViewModelInfo(_ artboardHandle: UInt64, fromFile fileHandle: UInt64, requestID: UInt64) {
        requestDefaultViewModelInfoCalls.append(RequestDefaultViewModelInfoCall(artboardHandle: artboardHandle, fileHandle: fileHandle, requestID: requestID))
        requestDefaultViewModelInfoStub?(artboardHandle, fileHandle, requestID)
    }

    func createDefaultStateMachine(fromArtboard artboardHandle: UInt64, observer: any StateMachineListener, requestID: UInt64) -> UInt64 {
        createDefaultStateMachineCalls.append(
            CreateDefaultStateMachineCall(
                artboardHandle: artboardHandle,
                observer: observer
            )
        )
        if let stub = createDefaultStateMachineStub {
            return stub(artboardHandle, observer, requestID)
        }
        stateMachineHandle += 1
        return stateMachineHandle
    }

    func createStateMachineNamed(_ name: String, fromArtboard artboardHandle: UInt64, observer: any StateMachineListener, requestID: UInt64) -> UInt64 {
        createStateMachineNamedCalls.append(
            CreateStateMachineNamedCall(
                name: name,
                artboardHandle: artboardHandle,
                observer: observer
            )
        )
        if let stub = createStateMachineNamedStub {
            return stub(name, artboardHandle, observer, requestID)
        }
        stateMachineHandle += 1
        return stateMachineHandle
    }

    func advanceStateMachine(_ stateMachineHandle: UInt64, by time: TimeInterval, requestID: UInt64) {
        advanceStateMachineCalls.append(AdvanceStateMachineCall(stateMachineHandle: stateMachineHandle, time: time, requestID: requestID))
        advanceStateMachineStub?(stateMachineHandle, time, requestID)
    }

    func deleteStateMachine(_ stateMachineHandle: UInt64, requestID: UInt64) {
        deleteStateMachineCalls.append(DeleteStateMachineCall(stateMachineHandle: stateMachineHandle, requestID: requestID))
        deleteStateMachineStub?(stateMachineHandle)
    }

    func deleteStateMachineListener(_ stateMachineHandle: UInt64) {
        deleteStateMachineListenerCalls.append(
            DeleteStateMachineListenerCall(stateMachineHandle: stateMachineHandle)
        )
        deleteStateMachineListenerStub?(stateMachineHandle)
    }

    func bindViewModelInstance(_ stateMachineHandle: UInt64, toViewModelInstance viewModelInstanceHandle: UInt64, requestID: UInt64) {
        bindViewModelInstanceCalls.append(BindViewModelInstanceCall(
            stateMachineHandle: stateMachineHandle,
            viewModelInstanceHandle: viewModelInstanceHandle,
            requestID: requestID
        ))
        bindViewModelInstanceStub?(stateMachineHandle, viewModelInstanceHandle, requestID)
    }

    func setViewModelInstance(_ stateMachineHandle: UInt64, toViewModelInstance viewModelInstanceHandle: UInt64, requestID: UInt64) {
        setViewModelInstanceCalls.append(
            SetViewModelInstanceCall(
                stateMachineHandle: stateMachineHandle,
                viewModelInstanceHandle: viewModelInstanceHandle,
                requestID: requestID
            )
        )
        setViewModelInstanceStub?(
            stateMachineHandle,
            viewModelInstanceHandle,
            requestID
        )
    }

    func mainViewModelInstance(_ stateMachineHandle: UInt64, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        mainViewModelInstanceCalls.append(
            MainViewModelInstanceCall(
                stateMachineHandle: stateMachineHandle,
                observer: observer,
                requestID: requestID
            )
        )
        if let mainViewModelInstanceStub {
            return mainViewModelInstanceStub(
                stateMachineHandle,
                observer,
                requestID
            )
        }
        viewModelInstanceHandle += 1
        viewModelInstanceObservers[viewModelInstanceHandle] = observer
        return viewModelInstanceHandle
    }

    func setGlobalViewModelInstance(_ stateMachineHandle: UInt64, named name: String, toViewModelInstance viewModelInstanceHandle: UInt64, requestID: UInt64) {
        setGlobalViewModelInstanceCalls.append(
            SetGlobalViewModelInstanceCall(
                stateMachineHandle: stateMachineHandle,
                name: name,
                viewModelInstanceHandle: viewModelInstanceHandle,
                requestID: requestID
            )
        )
        setGlobalViewModelInstanceStub?(
            stateMachineHandle,
            name,
            viewModelInstanceHandle,
            requestID
        )
    }

    func globalViewModelInstance(_ stateMachineHandle: UInt64, named name: String, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        globalViewModelInstanceCalls.append(
            GlobalViewModelInstanceCall(
                stateMachineHandle: stateMachineHandle,
                name: name,
                observer: observer,
                requestID: requestID
            )
        )
        if let globalViewModelInstanceStub {
            return globalViewModelInstanceStub(
                stateMachineHandle,
                name,
                observer,
                requestID
            )
        }
        viewModelInstanceHandle += 1
        viewModelInstanceObservers[viewModelInstanceHandle] = observer
        return viewModelInstanceHandle
    }

    func bind(_ stateMachineHandle: UInt64, requestID: UInt64) {
        bindCalls.append(
            BindCall(
                stateMachineHandle: stateMachineHandle,
                requestID: requestID
            )
        )
        bindStub?(stateMachineHandle, requestID)
    }

    func keyInputSynchronized(
        _ stateMachineHandle: UInt64,
        key: CommandQueueKey,
        modifiers: CommandQueueKeyModifiers,
        isPressed: Bool,
        isRepeat: Bool
    ) -> Bool {
        let call = KeyInputCall(stateMachineHandle: stateMachineHandle, key: key,
                                modifiers: modifiers, isPressed: isPressed, isRepeat: isRepeat)
        keyInputSynchronizedCalls.append(call)
        return keyInputSynchronizedStub?(call) ?? false
    }

    func focusInDirectionSynchronized(_ stateMachineHandle: UInt64, direction: CommandQueueFocusDirection) -> Bool {
        let call = DirectionalFocusCall(stateMachineHandle: stateMachineHandle, direction: direction)
        focusInDirectionSynchronizedCalls.append(call)
        return focusInDirectionSynchronizedStub?(call) ?? false
    }

    func requestHasFocusNodes(_ stateMachineHandle: UInt64, requestID: UInt64) {
        requestHasFocusNodesCalls.append(FocusCall(stateMachineHandle: stateMachineHandle, requestID: requestID))
        requestHasFocusNodesStub?(stateMachineHandle, requestID)
    }

    func focusNextWithResultSynchronized(_ stateMachineHandle: UInt64) -> CommandQueueFocusTraversalResult {
        focusNextWithResultSynchronizedCalls.append(.init(stateMachineHandle: stateMachineHandle))
        return focusNextWithResultSynchronizedStub?(stateMachineHandle)
            ?? .init(moved: false, focusState: .init(hasFocus: false, expectsKeyboardInput: false))
    }

    func focusPreviousWithResultSynchronized(_ stateMachineHandle: UInt64) -> CommandQueueFocusTraversalResult {
        focusPreviousWithResultSynchronizedCalls.append(.init(stateMachineHandle: stateMachineHandle))
        return focusPreviousWithResultSynchronizedStub?(stateMachineHandle)
            ?? .init(moved: false, focusState: .init(hasFocus: false, expectsKeyboardInput: false))
    }

    func requestFocusState(_ stateMachineHandle: UInt64, requestID: UInt64) {
        requestFocusStateCalls.append(FocusCall(stateMachineHandle: stateMachineHandle, requestID: requestID))
        requestFocusStateStub?(stateMachineHandle, requestID)
    }

    func clearFocus(_ stateMachineHandle: UInt64, requestID: UInt64) {
        clearFocusCalls.append(FocusCall(stateMachineHandle: stateMachineHandle, requestID: requestID))
        clearFocusStub?(stateMachineHandle, requestID)
    }

    func enableSemantics(_ stateMachineHandle: UInt64, requestID: UInt64) {
        enableSemanticsCalls.append(EnableSemanticsCall(stateMachineHandle: stateMachineHandle, requestID: requestID))
        enableSemanticsStub?(stateMachineHandle, requestID)
    }

    func drainSemanticsDiff(_ stateMachineHandle: UInt64, fit: RiveConfigurationFit, alignment: RiveConfigurationAlignment, scaleFactor: Float, viewBounds: CGSize, requestID: UInt64) {
        drainSemanticsDiffCalls.append(DrainSemanticsDiffCall(stateMachineHandle: stateMachineHandle, fit: fit, alignment: alignment, scaleFactor: scaleFactor, viewBounds: viewBounds, requestID: requestID))
        drainSemanticsDiffStub?(stateMachineHandle, fit, alignment, scaleFactor, viewBounds, requestID)
    }

    func fireSemanticAction(_ stateMachineHandle: UInt64, semanticNodeID: UInt32, actionType: SemanticActionType, requestID: UInt64) {
        fireSemanticActionCalls.append(FireSemanticActionCall(stateMachineHandle: stateMachineHandle, semanticNodeID: semanticNodeID, actionType: actionType, requestID: requestID))
        fireSemanticActionStub?(stateMachineHandle, semanticNodeID, actionType, requestID)
    }

    func requestSemanticFocus(_ stateMachineHandle: UInt64, semanticNodeID: UInt32, requestID: UInt64) {
        requestSemanticFocusCalls.append(RequestSemanticFocusCall(stateMachineHandle: stateMachineHandle, semanticNodeID: semanticNodeID, requestID: requestID))
        requestSemanticFocusStub?(stateMachineHandle, semanticNodeID, requestID)
    }

    func clearSemanticFocus(_ stateMachineHandle: UInt64, requestID: UInt64) {
        clearSemanticFocusCalls.append(ClearSemanticFocusCall(stateMachineHandle: stateMachineHandle, requestID: requestID))
        clearSemanticFocusStub?(stateMachineHandle, requestID)
    }

    func pointerMove(_ stateMachineHandle: UInt64, id: Int32, position: CGPoint, screenBounds: CGSize, fit: RiveConfigurationFit, alignment: RiveConfigurationAlignment, scaleFactor: Float, requestID: UInt64) {
        pointerMoveCalls.append(PointerMoveCall(
            stateMachineHandle: stateMachineHandle,
            id: id,
            position: position,
            screenBounds: screenBounds,
            fit: fit,
            alignment: alignment,
            scaleFactor: scaleFactor,
            requestID: requestID
        ))
        pointerMoveStub?(stateMachineHandle, id, position, screenBounds, fit, alignment, scaleFactor, requestID)
    }
    
    func pointerDown(_ stateMachineHandle: UInt64, id: Int32, position: CGPoint, screenBounds: CGSize, fit: RiveConfigurationFit, alignment: RiveConfigurationAlignment, scaleFactor: Float, requestID: UInt64) {
        pointerDownCalls.append(PointerDownCall(
            stateMachineHandle: stateMachineHandle,
            id: id,
            position: position,
            screenBounds: screenBounds,
            fit: fit,
            alignment: alignment,
            scaleFactor: scaleFactor,
            requestID: requestID
        ))
        pointerDownStub?(stateMachineHandle, id, position, screenBounds, fit, alignment, scaleFactor, requestID)
    }
    
    func pointerUp(_ stateMachineHandle: UInt64, id: Int32, position: CGPoint, screenBounds: CGSize, fit: RiveConfigurationFit, alignment: RiveConfigurationAlignment, scaleFactor: Float, requestID: UInt64) {
        pointerUpCalls.append(PointerUpCall(
            stateMachineHandle: stateMachineHandle,
            id: id,
            position: position,
            screenBounds: screenBounds,
            fit: fit,
            alignment: alignment,
            scaleFactor: scaleFactor,
            requestID: requestID
        ))
        pointerUpStub?(stateMachineHandle, id, position, screenBounds, fit, alignment, scaleFactor, requestID)
    }
    
    func pointerExit(_ stateMachineHandle: UInt64, id: Int32, position: CGPoint, screenBounds: CGSize, fit: RiveConfigurationFit, alignment: RiveConfigurationAlignment, scaleFactor: Float, requestID: UInt64) {
        pointerExitCalls.append(PointerExitCall(
            stateMachineHandle: stateMachineHandle,
            id: id,
            position: position,
            screenBounds: screenBounds,
            fit: fit,
            alignment: alignment,
            scaleFactor: scaleFactor,
            requestID: requestID
        ))
        pointerExitStub?(stateMachineHandle, id, position, screenBounds, fit, alignment, scaleFactor, requestID)
    }

    func canLockPointer(_ stateMachineHandle: UInt64, value: Bool, requestID: UInt64) {
        canLockPointerCalls.append((stateMachineHandle, value))
    }

    func pointerLockChanged(_ stateMachineHandle: UInt64, locked: Bool, requestID: UInt64) {
        pointerLockChangedCalls.append((stateMachineHandle, locked))
    }

    func pointerMoveRelative(_ stateMachineHandle: UInt64, id: Int32, movement: CGPoint, screenBounds: CGSize, fit: RiveConfigurationFit, alignment: RiveConfigurationAlignment, scaleFactor: Float, requestID: UInt64) {
        pointerMoveRelativeCalls.append((stateMachineHandle, id, movement))
    }

    func createDrawKey() -> UInt64 {
        return 0
    }

    func draw(_ drawKey: UInt64, callback: @escaping (UnsafeMutableRawPointer) -> Void) {
        drawCalls.append(DrawCall(drawKey: drawKey))
    }

    func createBlankViewModelInstance(forArtboard artboardHandle: UInt64, fromFile fileHandle: UInt64, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        if let stub = createBlankViewModelInstanceStub {
            let handle = stub(artboardHandle, fileHandle, observer, requestID)
            viewModelInstanceObservers[handle] = observer
            return handle
        }
        viewModelInstanceHandle += 1
        viewModelInstanceObservers[viewModelInstanceHandle] = observer
        return viewModelInstanceHandle
    }

    func createBlankViewModelInstanceNamed(_ viewModelName: String, fromFile fileHandle: UInt64, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        if let stub = createBlankViewModelInstanceNamedStub {
            return stub(viewModelName, fileHandle, observer, requestID)
        }
        viewModelInstanceHandle += 1
        return viewModelInstanceHandle
    }

    func createDefaultViewModelInstance(forArtboard artboardHandle: UInt64, fromFile fileHandle: UInt64, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        if let stub = createDefaultViewModelInstanceStub {
            return stub(artboardHandle, fileHandle, observer, requestID)
        }
        viewModelInstanceHandle += 1
        return viewModelInstanceHandle
    }

    func createDefaultViewModelInstanceNamed(_ viewModelName: String, fromFile fileHandle: UInt64, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        if let stub = createDefaultViewModelInstanceNamedStub {
            return stub(viewModelName, fileHandle, observer, requestID)
        }
        viewModelInstanceHandle += 1
        return viewModelInstanceHandle
    }
    
    func createViewModelInstanceNamed(_ instanceName: String, forArtboard artboardHandle: UInt64, fromFile fileHandle: UInt64, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        if let stub = createViewModelInstanceNamedForArtboardStub {
            return stub(instanceName, artboardHandle, fileHandle, observer, requestID)
        }
        viewModelInstanceHandle += 1
        return viewModelInstanceHandle
    }
    
    func createViewModelInstanceNamed(_ instanceName: String, viewModelName: String, fromFile fileHandle: UInt64, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        if let stub = createViewModelInstanceNamedStub {
            return stub(instanceName, viewModelName, fileHandle, observer, requestID)
        }
        viewModelInstanceHandle += 1
        return viewModelInstanceHandle
    }
    
    func stubReferenceNestedViewModelInstance(_ stub: @escaping (UInt64, String, any ViewModelInstanceListener, UInt64) -> UInt64) {
        referenceNestedViewModelInstanceStub = stub
    }
    
    func referenceNestedViewModelInstance(_ viewModelInstanceHandle: UInt64, path: String, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        referenceNestedViewModelInstanceCalls.append(ReferenceNestedViewModelInstanceCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            observer: observer,
            requestID: requestID
        ))
        if let stub = referenceNestedViewModelInstanceStub {
            let handle = stub(viewModelInstanceHandle, path, observer, requestID)
            viewModelInstanceObservers[handle] = observer
            return handle
        }
        self.viewModelInstanceHandle += 1
        viewModelInstanceObservers[self.viewModelInstanceHandle] = observer
        return self.viewModelInstanceHandle
    }
    
    func stubReferenceListViewModelInstance(_ stub: @escaping (UInt64, String, Int32, any ViewModelInstanceListener, UInt64) -> UInt64) {
        referenceListViewModelInstanceStub = stub
    }
    
    func referenceListViewModelInstance(_ viewModelInstanceHandle: UInt64, path: String, index: Int32, observer: any ViewModelInstanceListener, requestID: UInt64) -> UInt64 {
        referenceListViewModelInstanceCalls.append(ReferenceListViewModelInstanceCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            index: index,
            observer: observer,
            requestID: requestID
        ))
        if let stub = referenceListViewModelInstanceStub {
            let handle = stub(viewModelInstanceHandle, path, index, observer, requestID)
            viewModelInstanceObservers[handle] = observer
            return handle
        }
        self.viewModelInstanceHandle += 1
        viewModelInstanceObservers[self.viewModelInstanceHandle] = observer
        return self.viewModelInstanceHandle
    }

    func requestViewModelInstanceString(_ viewModelInstanceHandle: UInt64, path: String, requestID: UInt64) {
        requestViewModelInstanceStringStub?(viewModelInstanceHandle, path, requestID)
    }
    
    func requestViewModelInstanceNumber(_ viewModelInstanceHandle: UInt64, path: String, requestID: UInt64) {
        requestViewModelInstanceNumberStub?(viewModelInstanceHandle, path, requestID)
    }
    
    func requestViewModelInstanceBool(_ viewModelInstanceHandle: UInt64, path: String, requestID: UInt64) {
        requestViewModelInstanceBoolStub?(viewModelInstanceHandle, path, requestID)
    }
    
    func requestViewModelInstanceColor(_ viewModelInstanceHandle: UInt64, path: String, requestID: UInt64) {
        requestViewModelInstanceColorStub?(viewModelInstanceHandle, path, requestID)
    }
    
    func requestViewModelInstanceEnum(_ viewModelInstanceHandle: UInt64, path: String, requestID: UInt64) {
        requestViewModelInstanceEnumStub?(viewModelInstanceHandle, path, requestID)
    }
    
    func stubRequestViewModelInstanceListSize(_ stub: @escaping (UInt64, String, UInt64) -> Void) {
        requestViewModelInstanceListSizeStub = stub
    }
    
    func requestViewModelInstanceListSize(_ viewModelInstanceHandle: UInt64, path: String, requestID: UInt64) {
        requestViewModelInstanceListSizeStub?(viewModelInstanceHandle, path, requestID)
    }

    func stubRequestViewModelInstanceViewModelName(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestViewModelInstanceViewModelNameStub = stub
    }

    func requestViewModelInstanceViewModelName(_ viewModelInstanceHandle: UInt64, requestID: UInt64) {
        requestViewModelInstanceViewModelNameCallCount += 1
        requestViewModelInstanceViewModelNameStub?(viewModelInstanceHandle, requestID)
    }

    func stubRequestViewModelInstanceName(_ stub: @escaping (UInt64, UInt64) -> Void) {
        requestViewModelInstanceNameStub = stub
    }

    func requestViewModelInstanceName(_ viewModelInstanceHandle: UInt64, requestID: UInt64) {
        requestViewModelInstanceNameCallCount += 1
        requestViewModelInstanceNameStub?(viewModelInstanceHandle, requestID)
    }

    func setViewModelInstanceString(_ viewModelInstanceHandle: UInt64, path: String, value: String, requestID: UInt64) {
        setViewModelInstanceStringCalls.append(SetViewModelInstanceStringCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func setViewModelInstanceNumber(_ viewModelInstanceHandle: UInt64, path: String, value: Float, requestID: UInt64) {
        setViewModelInstanceNumberCalls.append(SetViewModelInstanceNumberCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func setViewModelInstanceBool(_ viewModelInstanceHandle: UInt64, path: String, value: Bool, requestID: UInt64) {
        setViewModelInstanceBoolCalls.append(SetViewModelInstanceBoolCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func setViewModelInstanceColor(_ viewModelInstanceHandle: UInt64, path: String, value: UInt32, requestID: UInt64) {
        setViewModelInstanceColorCalls.append(SetViewModelInstanceColorCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func setViewModelInstanceEnum(_ viewModelInstanceHandle: UInt64, path: String, value: String, requestID: UInt64) {
        setViewModelInstanceEnumCalls.append(SetViewModelInstanceEnumCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func setViewModelInstanceImage(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, requestID: UInt64) {
        setViewModelInstanceImageCalls.append(SetViewModelInstanceImageCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }

    func setViewModelInstanceFont(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, requestID: UInt64) {
        setViewModelInstanceFontCalls.append(SetViewModelInstanceFontCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }

    func setViewModelInstanceBlob(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, requestID: UInt64) {
        setViewModelInstanceBlobCalls.append(SetViewModelInstanceBlobCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }

    func setViewModelInstanceArtboard(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, requestID: UInt64) {
        setViewModelInstanceArtboardCalls.append(SetViewModelInstanceArtboardCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func setViewModelInstanceNestedViewModel(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, requestID: UInt64) {
        setViewModelInstanceNestedViewModelCalls.append(SetViewModelInstanceNestedViewModelCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func fireViewModelTrigger(_ viewModelInstanceHandle: UInt64, path: String, requestID: UInt64) {
        fireViewModelTriggerCalls.append(FireViewModelTriggerCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            requestID: requestID
        ))
    }

    func deleteViewModelInstance(_ viewModelInstance: UInt64, requestID: UInt64) {
        deleteViewModelInstanceCalls.append(
            DeleteViewModelInstanceCall(
                viewModelInstanceHandle: viewModelInstance,
                requestID: requestID
            )
        )
        deleteViewModelInstanceStub?(viewModelInstance, requestID)
    }

    func deleteViewModelInstanceListener(_ viewModelInstance: UInt64) {
        deleteViewModelInstanceListenerCalls.append(
            DeleteViewModelInstanceListenerCall(
                viewModelInstanceHandle: viewModelInstance
            )
        )
        deleteViewModelInstanceListenerStub?(viewModelInstance)
    }
    
    func subscribe(toViewModelProperty viewModelInstance: UInt64, path: String, type: RiveViewModelInstanceDataType, requestID: UInt64) {
        subscribeToViewModelPropertyCalls.append(SubscribeToViewModelPropertyCall(
            viewModelInstanceHandle: viewModelInstance,
            path: path,
            type: type,
            requestID: requestID
        ))
    }
    
    func unsubscribe(toViewModelProperty viewModelInstance: UInt64, path: String, type: RiveViewModelInstanceDataType, requestID: UInt64) {
        unsubscribeToViewModelPropertyCalls.append(UnsubscribeToViewModelPropertyCall(
            viewModelInstanceHandle: viewModelInstance,
            path: path,
            type: type,
            requestID: requestID
        ))
        unsubscribeStub?(viewModelInstance, path, type, requestID)
    }
    
    func setObserver(_ observer: ViewModelInstanceListener, for viewModelInstanceHandle: UInt64) {
        viewModelInstanceObservers[viewModelInstanceHandle] = observer
    }

    func getObserver(for viewModelInstanceHandle: UInt64) -> ViewModelInstanceListener? {
        return viewModelInstanceObservers[viewModelInstanceHandle]
    }
    
    func decodeImage(_ data: Data, listener: any RenderImageListener, requestID: UInt64) -> UInt64 {
        decodeImageCalls.append(DecodeImageCall(data: data, listener: listener, requestID: requestID))
        if let stub = decodeImageStub {
            let handle = stub(data, listener, requestID)
            renderImageListeners[handle] = listener
            return handle
        }
        renderImageHandle += 1
        renderImageListeners[renderImageHandle] = listener
        return renderImageHandle
    }
    
    func deleteImage(_ renderImage: UInt64, requestID: UInt64) {
        deleteImageCalls.append(DeleteImageCall(renderImageHandle: renderImage, requestID: requestID))
        deleteImageStub?(renderImage, requestID)
    }

    func deleteImageListener(_ renderImage: UInt64) {
        deleteImageListenerCalls.append(DeleteImageListenerCall(renderImageHandle: renderImage))
        deleteImageListenerStub?(renderImage)
    }
    
    func addGlobalImageAsset(_ name: String, imageHandle: UInt64, requestID: UInt64) {
        addGlobalImageAssetCalls.append(AddGlobalImageAssetCall(name: name, imageHandle: imageHandle, requestID: requestID))
    }
    
    func removeGlobalImageAsset(_ name: String, requestID: UInt64) {
        removeGlobalImageAssetCalls.append(RemoveGlobalImageAssetCall(name: name, requestID: requestID))
    }
    
    func decodeFont(_ data: Data, listener: any FontListener, requestID: UInt64) -> UInt64 {
        decodeFontCalls.append(DecodeFontCall(data: data, listener: listener, requestID: requestID))
        if let stub = decodeFontStub {
            let handle = stub(data, listener, requestID)
            fontListeners[handle] = listener
            return handle
        }
        fontHandle += 1
        fontListeners[fontHandle] = listener
        return fontHandle
    }

    func decodeBlob(_ data: Data, listener: any BlobListener, requestID: UInt64) -> UInt64 {
        decodeBlobCalls.append(DecodeBlobCall(data: data, listener: listener, requestID: requestID))
        if let stub = decodeBlobStub {
            let handle = stub(data, listener, requestID)
            blobListeners[handle] = listener
            return handle
        }
        blobHandle += 1
        blobListeners[blobHandle] = listener
        return blobHandle
    }

    func decodeFont(_ font: UIFont, listener: any FontListener, requestID: UInt64) -> UInt64 {
        decodeUIFontCalls.append(DecodeUIFontCall(font: font, listener: listener, requestID: requestID))
        if let stub = decodeUIFontStub {
            let handle = stub(font, listener, requestID)
            fontListeners[handle] = listener
            return handle
        }
        fontHandle += 1
        fontListeners[fontHandle] = listener
        return fontHandle
    }
    
    func deleteFont(_ font: UInt64, requestID: UInt64) {
        deleteFontCalls.append(DeleteFontCall(fontHandle: font, requestID: requestID))
        deleteFontStub?(font)
    }

    func deleteBlob(_ blob: UInt64, requestID: UInt64) {
        deleteBlobCalls.append(DeleteBlobCall(blobHandle: blob, requestID: requestID))
        deleteBlobStub?(blob)
    }

    func deleteFontListener(_ font: UInt64) {
        deleteFontListenerCalls.append(DeleteFontListenerCall(fontHandle: font))
        deleteFontListenerStub?(font)
    }

    func deleteBlobListener(_ blob: UInt64) {
        deleteBlobListenerCalls.append(DeleteBlobListenerCall(blobHandle: blob))
        deleteBlobListenerStub?(blob)
    }
    
    func addGlobalFontAsset(_ name: String, fontHandle: UInt64, requestID: UInt64) {
        addGlobalFontAssetCalls.append(AddGlobalFontAssetCall(name: name, fontHandle: fontHandle, requestID: requestID))
    }
    
    func removeGlobalFontAsset(_ name: String, requestID: UInt64) {
        removeGlobalFontAssetCalls.append(RemoveGlobalFontAssetCall(name: name, requestID: requestID))
    }
    
    func decodeAudio(_ data: Data, listener: any AudioListener, requestID: UInt64) -> UInt64 {
        decodeAudioCalls.append(DecodeAudioCall(data: data, listener: listener, requestID: requestID))
        if let stub = decodeAudioStub {
            let handle = stub(data, listener, requestID)
            audioListeners[handle] = listener
            return handle
        }
        audioHandle += 1
        audioListeners[audioHandle] = listener
        return audioHandle
    }
    
    func deleteAudio(_ audio: UInt64, requestID: UInt64) {
        deleteAudioCalls.append(DeleteAudioCall(audioHandle: audio, requestID: requestID))
        deleteAudioStub?(audio)
    }

    func deleteAudioListener(_ audio: UInt64) {
        deleteAudioListenerCalls.append(DeleteAudioListenerCall(audioHandle: audio))
        deleteAudioListenerStub?(audio)
    }
    
    func addGlobalAudioAsset(_ name: String, audioHandle: UInt64, requestID: UInt64) {
        addGlobalAudioAssetCalls.append(AddGlobalAudioAssetCall(name: name, audioHandle: audioHandle, requestID: requestID))
    }
    
    func removeGlobalAudioAsset(_ name: String, requestID: UInt64) {
        removeGlobalAudioAssetCalls.append(RemoveGlobalAudioAssetCall(name: name, requestID: requestID))
    }
    
    func appendViewModelInstanceListViewModel(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, requestID: UInt64) {
        appendViewModelInstanceListViewModelCalls.append(AppendViewModelInstanceListViewModelCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func insertViewModelInstanceListViewModel(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, index: Int32, requestID: UInt64) {
        insertViewModelInstanceListViewModelCalls.append(InsertViewModelInstanceListViewModelCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            index: index,
            requestID: requestID
        ))
    }
    
    func removeViewModelInstanceListViewModelAtIndex(_ viewModelInstanceHandle: UInt64, path: String, index: Int32, value: UInt64, requestID: UInt64) {
        removeViewModelInstanceListViewModelAtIndexCalls.append(RemoveViewModelInstanceListViewModelAtIndexCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            index: index,
            value: value,
            requestID: requestID
        ))
    }
    
    func removeViewModelInstanceListViewModelByValue(_ viewModelInstanceHandle: UInt64, path: String, value: UInt64, requestID: UInt64) {
        removeViewModelInstanceListViewModelByValueCalls.append(RemoveViewModelInstanceListViewModelByValueCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            value: value,
            requestID: requestID
        ))
    }
    
    func swapViewModelInstanceListValues(_ viewModelInstanceHandle: UInt64, path: String, atIndex: Int32, withIndex: Int32, requestID: UInt64) {
        swapViewModelInstanceListValuesCalls.append(SwapViewModelInstanceListValuesCall(
            viewModelInstanceHandle: viewModelInstanceHandle,
            path: path,
            atIndex: atIndex,
            withIndex: withIndex,
            requestID: requestID
        ))
    }
    
    func getRenderImageListener(for handle: UInt64) -> RenderImageListener? {
        return renderImageListeners[handle]
    }
    
    func getFontListener(for handle: UInt64) -> FontListener? {
        return fontListeners[handle]
    }

    func getBlobListener(for handle: UInt64) -> BlobListener? {
        return blobListeners[handle]
    }
    
    func getAudioListener(for handle: UInt64) -> AudioListener? {
        return audioListeners[handle]
    }
}

extension MockCommandQueue {
    struct DrawCall {
        let drawKey: UInt64
    }

    struct ProcessMessagesCall {
    }

    struct DisconnectCall {
    }
    
    /// A recorded file load, including the decoding policy sent to the command queue.
    struct LoadFileCall {
        let data: Data
        let deferDecoding: Bool
        let runtimeExtensionGrants: [String]
        let requestID: UInt64
    }

    struct DeleteFileCall {
        let fileHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteFileListenerCall {
        let fileHandle: UInt64
    }

    struct RequestArtboardNamesCall {
        let fileHandle: UInt64
        let requestID: UInt64
    }
    
    struct RequestViewModelNamesCall {
        let fileHandle: UInt64
        let requestID: UInt64
    }

    struct RequestGlobalViewModelNamesCall {
        let fileHandle: UInt64
        let requestID: UInt64
    }
    
    struct RequestViewModelEnumsCall {
        let fileHandle: UInt64
        let requestID: UInt64
    }
    
    struct RequestViewModelInstanceNamesCall {
        let fileHandle: UInt64
        let viewModelName: String
        let requestID: UInt64
    }
    
    struct RequestFileAssetsCall {
        let fileHandle: UInt64
        let requestID: UInt64
    }

    struct RequestViewModelPropertyDefinitionsCall {
        let fileHandle: UInt64
        let viewModelName: String
        let requestID: UInt64
    }
    
    struct CreateDefaultArtboardCall {
        let fileHandle: UInt64
        let observer: any ArtboardListener
    }
    
    struct CreateArtboardNamedCall {
        let name: String
        let fileHandle: UInt64
        let observer: any ArtboardListener
    }

    struct DeleteArtboardCall {
        let artboardHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteArtboardListenerCall {
        let artboardHandle: UInt64
    }

    struct SetArtboardSizeCall {
        let artboardHandle: UInt64
        let width: Float
        let height: Float
        let scale: Float
        let requestID: UInt64
    }

    struct ResetArtboardSizeCall {
        let artboardHandle: UInt64
        let requestID: UInt64
    }

    struct SetArtboardVolumeCall {
        let artboardHandle: UInt64
        let volume: Float
        let requestID: UInt64
    }

    struct RequestArtboardVolumeCall {
        let artboardHandle: UInt64
        let requestID: UInt64
    }

    struct SetArtboardDisplayScaleCall {
        let artboardHandle: UInt64
        let scale: Float
        let requestID: UInt64
    }

    struct RequestArtboardSizeCall {
        let artboardHandle: UInt64
        let requestID: UInt64
    }

    struct RequestStateMachineNamesCall {
        let artboardHandle: UInt64
        let requestID: UInt64
    }
    
    struct RequestDefaultViewModelInfoCall {
        let artboardHandle: UInt64
        let fileHandle: UInt64
        let requestID: UInt64
    }
    
    struct CreateDefaultStateMachineCall {
        let artboardHandle: UInt64
        let observer: any StateMachineListener
    }
    
    struct CreateStateMachineNamedCall {
        let name: String
        let artboardHandle: UInt64
        let observer: any StateMachineListener
    }

    struct AdvanceStateMachineCall {
        let stateMachineHandle: UInt64
        let time: TimeInterval
        let requestID: UInt64
    }

    struct DeleteStateMachineCall {
        let stateMachineHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteStateMachineListenerCall {
        let stateMachineHandle: UInt64
    }

    struct DeleteViewModelInstanceCall {
        let viewModelInstanceHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteViewModelInstanceListenerCall {
        let viewModelInstanceHandle: UInt64
    }

    struct BindViewModelInstanceCall {
        let stateMachineHandle: UInt64
        let viewModelInstanceHandle: UInt64
        let requestID: UInt64
    }

    struct SetViewModelInstanceCall {
        let stateMachineHandle: UInt64
        let viewModelInstanceHandle: UInt64
        let requestID: UInt64
    }

    struct MainViewModelInstanceCall {
        let stateMachineHandle: UInt64
        let observer: any ViewModelInstanceListener
        let requestID: UInt64
    }

    struct SetGlobalViewModelInstanceCall {
        let stateMachineHandle: UInt64
        let name: String
        let viewModelInstanceHandle: UInt64
        let requestID: UInt64
    }

    struct GlobalViewModelInstanceCall {
        let stateMachineHandle: UInt64
        let name: String
        let observer: any ViewModelInstanceListener
        let requestID: UInt64
    }

    struct BindCall {
        let stateMachineHandle: UInt64
        let requestID: UInt64
    }

    struct FocusCall {
        let stateMachineHandle: UInt64
        let requestID: UInt64
    }

    struct FocusTraversalCall {
        let stateMachineHandle: UInt64
    }

    struct KeyInputCall: Equatable {
        let stateMachineHandle: UInt64
        let key: CommandQueueKey
        let modifiers: CommandQueueKeyModifiers
        let isPressed: Bool
        let isRepeat: Bool
    }

    struct DirectionalFocusCall: Equatable {
        let stateMachineHandle: UInt64
        let direction: CommandQueueFocusDirection
    }

    struct EnableSemanticsCall {
        let stateMachineHandle: UInt64
        let requestID: UInt64
    }

    struct DrainSemanticsDiffCall {
        let stateMachineHandle: UInt64
        let fit: RiveConfigurationFit
        let alignment: RiveConfigurationAlignment
        let scaleFactor: Float
        let viewBounds: CGSize
        let requestID: UInt64
    }

    struct FireSemanticActionCall {
        let stateMachineHandle: UInt64
        let semanticNodeID: UInt32
        let actionType: SemanticActionType
        let requestID: UInt64
    }

    struct RequestSemanticFocusCall {
        let stateMachineHandle: UInt64
        let semanticNodeID: UInt32
        let requestID: UInt64
    }

    struct ClearSemanticFocusCall {
        let stateMachineHandle: UInt64
        let requestID: UInt64
    }

    struct PointerMoveCall {
        let stateMachineHandle: UInt64
        let id: Int32
        let position: CGPoint
        let screenBounds: CGSize
        let fit: RiveConfigurationFit
        let alignment: RiveConfigurationAlignment
        let scaleFactor: Float
        let requestID: UInt64
    }
    
    struct PointerDownCall {
        let stateMachineHandle: UInt64
        let id: Int32
        let position: CGPoint
        let screenBounds: CGSize
        let fit: RiveConfigurationFit
        let alignment: RiveConfigurationAlignment
        let scaleFactor: Float
        let requestID: UInt64
    }
    
    struct PointerUpCall {
        let stateMachineHandle: UInt64
        let id: Int32
        let position: CGPoint
        let screenBounds: CGSize
        let fit: RiveConfigurationFit
        let alignment: RiveConfigurationAlignment
        let scaleFactor: Float
        let requestID: UInt64
    }
    
    struct PointerExitCall {
        let stateMachineHandle: UInt64
        let id: Int32
        let position: CGPoint
        let screenBounds: CGSize
        let fit: RiveConfigurationFit
        let alignment: RiveConfigurationAlignment
        let scaleFactor: Float
        let requestID: UInt64
    }
    
    struct SetViewModelInstanceStringCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: String
        let requestID: UInt64
    }
    
    struct SetViewModelInstanceNumberCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: Float
        let requestID: UInt64
    }
    
    struct SetViewModelInstanceBoolCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: Bool
        let requestID: UInt64
    }
    
    struct SetViewModelInstanceColorCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt32
        let requestID: UInt64
    }
    
    struct SetViewModelInstanceEnumCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: String
        let requestID: UInt64
    }
    
    struct SetViewModelInstanceImageCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let requestID: UInt64
    }

    struct SetViewModelInstanceFontCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let requestID: UInt64
    }

    struct SetViewModelInstanceBlobCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let requestID: UInt64
    }

    struct SetViewModelInstanceArtboardCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let requestID: UInt64
    }
    
    struct SetViewModelInstanceNestedViewModelCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let requestID: UInt64
    }
    
    struct FireViewModelTriggerCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let requestID: UInt64
    }
    
    struct SubscribeToViewModelPropertyCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let type: RiveViewModelInstanceDataType
        let requestID: UInt64
    }
    
    struct UnsubscribeToViewModelPropertyCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let type: RiveViewModelInstanceDataType
        let requestID: UInt64
    }
    
    struct ReferenceNestedViewModelInstanceCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let observer: any ViewModelInstanceListener
        let requestID: UInt64
    }
    
    struct ReferenceListViewModelInstanceCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let index: Int32
        let observer: any ViewModelInstanceListener
        let requestID: UInt64
    }
    
    struct DecodeImageCall {
        let data: Data
        let listener: any RenderImageListener
        let requestID: UInt64
    }
    
    struct DeleteImageCall {
        let renderImageHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteImageListenerCall {
        let renderImageHandle: UInt64
    }
    
    struct AppendViewModelInstanceListViewModelCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let requestID: UInt64
    }
    
    struct InsertViewModelInstanceListViewModelCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let index: Int32
        let requestID: UInt64
    }
    
    struct RemoveViewModelInstanceListViewModelAtIndexCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let index: Int32
        let value: UInt64
        let requestID: UInt64
    }
    
    struct RemoveViewModelInstanceListViewModelByValueCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let value: UInt64
        let requestID: UInt64
    }
    
    struct SwapViewModelInstanceListValuesCall {
        let viewModelInstanceHandle: UInt64
        let path: String
        let atIndex: Int32
        let withIndex: Int32
        let requestID: UInt64
    }
    
    struct AddGlobalImageAssetCall {
        let name: String
        let imageHandle: UInt64
        let requestID: UInt64
    }
    
    struct RemoveGlobalImageAssetCall {
        let name: String
        let requestID: UInt64
    }
    
    struct DecodeFontCall {
        let data: Data
        let listener: any FontListener
        let requestID: UInt64
    }

    struct DecodeBlobCall {
        let data: Data
        let listener: any BlobListener
        let requestID: UInt64
    }

    struct DecodeUIFontCall {
        let font: UIFont
        let listener: any FontListener
        let requestID: UInt64
    }
    
    struct DeleteFontCall {
        let fontHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteBlobCall {
        let blobHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteFontListenerCall {
        let fontHandle: UInt64
    }

    struct DeleteBlobListenerCall {
        let blobHandle: UInt64
    }
    
    struct AddGlobalFontAssetCall {
        let name: String
        let fontHandle: UInt64
        let requestID: UInt64
    }
    
    struct RemoveGlobalFontAssetCall {
        let name: String
        let requestID: UInt64
    }
    
    struct DecodeAudioCall {
        let data: Data
        let listener: any AudioListener
        let requestID: UInt64
    }
    
    struct DeleteAudioCall {
        let audioHandle: UInt64
        let requestID: UInt64
    }

    struct DeleteAudioListenerCall {
        let audioHandle: UInt64
    }
    
    struct AddGlobalAudioAssetCall {
        let name: String
        let audioHandle: UInt64
        let requestID: UInt64
    }
    
    struct RemoveGlobalAudioAssetCall {
        let name: String
        let requestID: UInt64
    }
}
