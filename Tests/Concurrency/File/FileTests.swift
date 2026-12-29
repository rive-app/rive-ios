//
//  FileTests.swift
//  RiveRuntime
//
//  Created by David Skuza on 5/30/25.
//  Copyright © 2025 Rive. All rights reserved.
//

import XCTest
@preconcurrency @testable import RiveRuntime

class FileTests: XCTestCase {
    @MainActor
    func test_init_withValidData_succeeds() async throws {
        let mockCommandQueue = MockCommandQueue()
        let mockFileLoader = MockFileLoader()
        let mockCommandServer = MockCommandServer()
        
        let fileService = FileService(dependencies: .init(commandQueue: mockCommandQueue))
        
        let dependencies = File.Dependencies(
            fileLoader: mockFileLoader,
            fileService: fileService
        )
        
        let testData = Data([0x52, 0x49, 0x56, 0x45]) // RIVE file header
        let expectedRequestID: UInt64 = 0
        
        let expectation = expectation(description: "loadFile called")
        mockCommandQueue.stubLoadFile { data, listener, requestID in
            XCTAssertEqual(data, testData)
            XCTAssertEqual(requestID, expectedRequestID)
            expectation.fulfill()
            fileService.onFileLoaded(42, requestID: requestID)
            return 42
        }
        
        // Mock the file loader to return test data
        mockFileLoader.stubLoad {
            return testData
        }
        
        let workerService = await WorkerService(
            dependencies: .init(
                commandQueue: mockCommandQueue,
                commandServer: mockCommandServer,
                renderContext: RiveUIRenderContext(
                    device: MetalDevice.shared.defaultDevice()!.value
                )
            )
        )
        let workerDependencies = Worker.Dependencies(workerService: workerService)
        let worker = Worker(dependencies: workerDependencies)
        
        let file = try await File(dependencies: dependencies, worker: worker)
        XCTAssertEqual(file.fileHandle, 42)

        await fulfillment(of: [expectation], timeout: 1)
    }

    // MARK: - Configuration

    func test_configuration_defaultsToEagerDecoding() {
        XCTAssertFalse(File.Configuration().deferDecoding)
    }

    @MainActor
    func test_init_withoutConfiguration_loadsWithEagerDecoding() async throws {
        let call = try await loadFileCall { source, worker in
            try await File(source: source, worker: worker)
        }
        XCTAssertFalse(call.deferDecoding)
    }

    @MainActor
    func test_init_withDeferredConfiguration_loadsWithDeferredDecoding() async throws {
        let call = try await loadFileCall { source, worker in
            try await File(source: source, worker: worker, configuration: .init(deferDecoding: true))
        }
        XCTAssertTrue(call.deferDecoding)
    }

    func test_configuration_defaultsToNoRuntimeExtensionGrants() {
        XCTAssertEqual(File.Configuration().runtimeExtensionGrants, [])
    }

    @MainActor
    func test_loadFile_withRuntimeExtensionGrants_matchesVMAvailability() async throws {
        let mockCommandQueue = MockCommandQueue()
        mockCommandQueue.stubLoadFile { _, listener, requestID in
            listener.onFileLoaded(42, requestID: requestID)
            return 42
        }
        let fileService = FileService(dependencies: .init(commandQueue: mockCommandQueue))
        let configuration = File.Configuration(runtimeExtensionGrants: ["rive.battery"])

        if RiveRuntimeExtensions.isAvailable {
            _ = try await fileService.loadFile(data: Data([0x52, 0x49, 0x56, 0x45]), configuration: configuration)
            XCTAssertEqual(mockCommandQueue.loadFileCalls.first?.runtimeExtensionGrants, ["rive.battery"])
        } else {
            // Builds without the AnimaScript (WASM) VM must refuse grants instead of
            // loading the file with its scripts silently unable to reach the extension.
            do {
                _ = try await fileService.loadFile(data: Data([0x52, 0x49, 0x56, 0x45]), configuration: configuration)
                XCTFail("Expected RiveRuntimeExtensionsError.unavailable")
            } catch let error as RiveRuntimeExtensionsError {
                XCTAssertEqual(error.code, .unavailable)
            }
            XCTAssertTrue(mockCommandQueue.loadFileCalls.isEmpty)
        }
    }

    /// Loads a file through the public initializer against a mock command queue and returns the
    /// single load request it sent, so tests can assert on what reached the queue.
    @MainActor
    private func loadFileCall(
        _ load: (Source, Worker) async throws -> File
    ) async throws -> MockCommandQueue.LoadFileCall {
        let mockCommandQueue = MockCommandQueue()
        let testData = Data([0x52, 0x49, 0x56, 0x45]) // RIVE file header
        var receivedRequestID: UInt64?
        mockCommandQueue.stubLoadFile { _, listener, requestID in
            receivedRequestID = requestID
            listener.onFileLoaded(42, requestID: requestID)
            return 42
        }
        let workerService = WorkerService(
            dependencies: .init(
                commandQueue: mockCommandQueue,
                commandServer: MockCommandServer(),
                renderContext: RiveUIRenderContext(
                    device: await MetalDevice.shared.defaultDevice()!.value
                )
            )
        )
        let worker = Worker(dependencies: .init(workerService: workerService))

        let file = try await load(.data(testData), worker)

        XCTAssertEqual(file.fileHandle, 42)
        XCTAssertEqual(mockCommandQueue.loadFileCalls.count, 1)
        let call = try XCTUnwrap(mockCommandQueue.loadFileCalls.first)
        XCTAssertEqual(call.data, testData)
        XCTAssertEqual(call.requestID, receivedRequestID)
        return call
    }

    @MainActor
    func test_getArtboardNames_withValidFileHandle_returnsArtboardNames() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)
        let fileService = file.dependencies.fileService
        
        // Mock the command queue to trigger the onArtboardsListed callback
        let expectation = expectation(description: "artboard names received")
        mockCommandQueue.stubRequestArtboardNames { fileHandle, requestID in
            XCTAssertEqual(fileHandle, 1)
            // Simulate the callback from the command queue
            fileService.onArtboardsListed(1, requestID: requestID, names: ["Artboard 1", "Artboard 2", "Artboard 3"])
            expectation.fulfill()
        }
        
        let artboardNames = try await file.getArtboardNames()
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(artboardNames, ["Artboard 1", "Artboard 2", "Artboard 3"])
    }

    @MainActor
    func test_getArtboardNames_withEmptyArtboardList_returnsEmptyArray() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)
        let fileService = file.dependencies.fileService
        
        // Mock the command queue to trigger the onArtboardsListed callback
        let expectation = expectation(description: "artboard names received")
        mockCommandQueue.stubRequestArtboardNames { fileHandle, requestID in
            XCTAssertEqual(fileHandle, 1)
            // Simulate the callback from the command queue
            fileService.onArtboardsListed(1, requestID: requestID, names: [])
            expectation.fulfill()
        }
        
        let artboardNames = try await file.getArtboardNames()
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertTrue(artboardNames.isEmpty)
    }

    @MainActor
    func test_getArtboardNames_passesCorrectFileHandle() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 42)
        let fileService = file.dependencies.fileService
        
        // Mock the command queue to trigger the onArtboardsListed callback
        let expectation = expectation(description: "artboard names received")
        mockCommandQueue.stubRequestArtboardNames { fileHandle, requestID in
            XCTAssertEqual(fileHandle, 42)
            // Simulate the callback from the command queue
            fileService.onArtboardsListed(42, requestID: requestID, names: ["Test Artboard"])
            expectation.fulfill()
        }
        
        _ = try await file.getArtboardNames()
        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_getGlobalViewModelNames_resumesWithNames() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 42)
        let fileService = file.dependencies.fileService
        let expectedNames = ["Theme", "Localization"]

        let expectation = expectation(description: "global view model names received")
        mockCommandQueue.stubRequestGlobalViewModelNames { fileHandle, requestID in
            XCTAssertEqual(fileHandle, 42)
            fileService.onGlobalViewModelsListed(
                fileHandle,
                requestID: requestID,
                names: expectedNames
            )
            expectation.fulfill()
        }

        let names = try await file.getGlobalViewModelNames()
        await fulfillment(of: [expectation], timeout: 1)

        XCTAssertEqual(names, expectedNames)
        XCTAssertEqual(mockCommandQueue.requestGlobalViewModelNamesCalls.count, 1)
        XCTAssertEqual(mockCommandQueue.requestGlobalViewModelNamesCalls.first?.requestID, 0)
    }
    
    @MainActor
    func test_createDefaultArtboard_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createDefaultArtboard called")
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateDefaultArtboard { fileHandle, _, requestID in
            capturedFileHandle = fileHandle
            fileService.onArtboardInstantiated(fileHandle, requestID: requestID, artboardHandle: 42)
            expectation.fulfill()
            return 42
        }

        let artboard = try await file.createArtboard()
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(artboard.artboardHandle, 42)
        XCTAssertTrue(artboard.sourceFile === file)
    }

    @MainActor
    func test_createArtboardNamed_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createArtboardNamed called")
        var capturedName: String = ""
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateArtboardNamed { name, fileHandle, _, requestID in
            capturedName = name
            capturedFileHandle = fileHandle
            fileService.onArtboardInstantiated(fileHandle, requestID: requestID, artboardHandle: 42)
            expectation.fulfill()
            return 42
        }

        let artboard = try await file.createArtboard("Test Artboard")
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedName, "Test Artboard")
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(artboard.artboardHandle, 42)
        XCTAssertTrue(artboard.sourceFile === file)
    }

    @MainActor
    func test_createDefaultArtboard_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createDefaultArtboard called")
        mockCommandQueue.stubCreateDefaultArtboard { fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "file 123 not found when trying to create artboard")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createArtboard()
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidArtboard(let message) = error else {
                XCTFail("Expected FileError.invalidArtboard, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("not found"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_createArtboardNamed_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createArtboardNamed called")
        mockCommandQueue.stubCreateArtboardNamed { _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "artboard \"Invalid Artboard\" not found.")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createArtboard("Invalid Artboard")
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidArtboard(let message) = error else {
                XCTFail("Expected FileError.invalidArtboard, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("Invalid Artboard"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_createArtboardNamed_whenServerReportsError_deletesListener() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        mockCommandQueue.stubCreateArtboardNamed { _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "")
            return 7
        }

        _ = try? await file.createArtboard("Invalid Artboard")

        XCTAssertEqual(mockCommandQueue.deleteArtboardListenerCalls.map(\.artboardHandle), [7])
        // The server created nothing, so there is no artboard to delete.
        XCTAssertTrue(mockCommandQueue.deleteArtboardCalls.isEmpty)
    }

    @MainActor
    func test_createDefaultArtboard_whenServerReportsError_deletesListener() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        mockCommandQueue.stubCreateDefaultArtboard { fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "")
            return 7
        }

        _ = try? await file.createArtboard()

        XCTAssertEqual(mockCommandQueue.deleteArtboardListenerCalls.map(\.artboardHandle), [7])
        // The server created nothing, so there is no artboard to delete.
        XCTAssertTrue(mockCommandQueue.deleteArtboardCalls.isEmpty)
    }

    @MainActor
    func test_createArtboardNamed_whenCancelled_deletesArtboardAndListener() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let requestSent = expectation(description: "createArtboardNamed called")
        mockCommandQueue.stubCreateArtboardNamed { _, _, _, _ in
            requestSent.fulfill()
            return 7
        }

        let task = Task { @MainActor in
            try await file.createArtboard("Artboard")
        }
        await fulfillment(of: [requestSent], timeout: 1)
        task.cancel()
        _ = try? await task.value

        // The server may still create the artboard, so both it and its listener are deleted.
        XCTAssertEqual(mockCommandQueue.deleteArtboardCalls.map(\.artboardHandle), [7])
        XCTAssertEqual(mockCommandQueue.deleteArtboardListenerCalls.map(\.artboardHandle), [7])
    }

    @MainActor
    func test_createArtboardNamed_whenServerSucceeds_keepsListener() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        mockCommandQueue.stubCreateArtboardNamed { _, fileHandle, _, requestID in
            fileService.onArtboardInstantiated(fileHandle, requestID: requestID, artboardHandle: 7)
            return 7
        }

        let artboard = try await file.createArtboard("Artboard")

        // The returned artboard owns the listener until it is deinitialized.
        XCTAssertEqual(artboard.artboardHandle, 7)
        XCTAssertTrue(mockCommandQueue.deleteArtboardListenerCalls.isEmpty)
    }

    // MARK: - createViewModelInstance success paths

    @MainActor
    func test_createBlankViewModelInstanceForArtboard_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboard = Artboard(dependencies: .init(artboardService: artboardService), artboardHandle: 42)

        let expectation = expectation(description: "createBlankViewModelInstance called")
        var capturedArtboardHandle: UInt64 = 0
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateBlankViewModelInstance { artboardHandle, fileHandle, _, requestID in
            capturedArtboardHandle = artboardHandle
            capturedFileHandle = fileHandle
            fileService.onViewModelInstanceInstantiated(fileHandle, requestID: requestID, viewModelInstanceHandle: 99)
            expectation.fulfill()
            return 99
        }

        let vmi = try await file.createViewModelInstance(.blank(from: .artboardDefault(artboard)))
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedArtboardHandle, 42)
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(vmi.viewModelInstanceHandle, 99)
    }

    @MainActor
    func test_createBlankViewModelInstanceNamed_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createBlankViewModelInstanceNamed called")
        var capturedViewModelName: String = ""
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateBlankViewModelInstanceNamed { viewModelName, fileHandle, _, requestID in
            capturedViewModelName = viewModelName
            capturedFileHandle = fileHandle
            fileService.onViewModelInstanceInstantiated(fileHandle, requestID: requestID, viewModelInstanceHandle: 100)
            expectation.fulfill()
            return 100
        }

        let vmi = try await file.createViewModelInstance(.blank(from: .name("TestViewModel")))
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedViewModelName, "TestViewModel")
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(vmi.viewModelInstanceHandle, 100)
    }

    @MainActor
    func test_createDefaultViewModelInstanceForArtboard_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboard = Artboard(dependencies: .init(artboardService: artboardService), artboardHandle: 42)

        let expectation = expectation(description: "createDefaultViewModelInstance called")
        var capturedArtboardHandle: UInt64 = 0
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateDefaultViewModelInstance { artboardHandle, fileHandle, _, requestID in
            capturedArtboardHandle = artboardHandle
            capturedFileHandle = fileHandle
            fileService.onViewModelInstanceInstantiated(fileHandle, requestID: requestID, viewModelInstanceHandle: 101)
            expectation.fulfill()
            return 101
        }

        let vmi = try await file.createViewModelInstance(.viewModelDefault(from: .artboardDefault(artboard)))
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedArtboardHandle, 42)
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(vmi.viewModelInstanceHandle, 101)
    }

    @MainActor
    func test_createDefaultViewModelInstanceNamed_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createDefaultViewModelInstanceNamed called")
        var capturedViewModelName: String = ""
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateDefaultViewModelInstanceNamed { viewModelName, fileHandle, _, requestID in
            capturedViewModelName = viewModelName
            capturedFileHandle = fileHandle
            fileService.onViewModelInstanceInstantiated(fileHandle, requestID: requestID, viewModelInstanceHandle: 102)
            expectation.fulfill()
            return 102
        }

        let vmi = try await file.createViewModelInstance(.viewModelDefault(from: .name("TestViewModel")))
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedViewModelName, "TestViewModel")
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(vmi.viewModelInstanceHandle, 102)
    }

    @MainActor
    func test_createNamedViewModelInstanceForArtboard_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboard = Artboard(dependencies: .init(artboardService: artboardService), artboardHandle: 42)

        let expectation = expectation(description: "createViewModelInstanceNamedForArtboard called")
        var capturedInstanceName: String = ""
        var capturedArtboardHandle: UInt64 = 0
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateViewModelInstanceNamedForArtboard { instanceName, artboardHandle, fileHandle, _, requestID in
            capturedInstanceName = instanceName
            capturedArtboardHandle = artboardHandle
            capturedFileHandle = fileHandle
            fileService.onViewModelInstanceInstantiated(fileHandle, requestID: requestID, viewModelInstanceHandle: 103)
            expectation.fulfill()
            return 103
        }

        let vmi = try await file.createViewModelInstance(.name("TestInstance", from: .artboardDefault(artboard)))
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedInstanceName, "TestInstance")
        XCTAssertEqual(capturedArtboardHandle, 42)
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(vmi.viewModelInstanceHandle, 103)
    }

    @MainActor
    func test_createNamedViewModelInstance_resumesOnInstantiatedCallback() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createViewModelInstanceNamed called")
        var capturedInstanceName: String = ""
        var capturedViewModelName: String = ""
        var capturedFileHandle: UInt64 = 0
        mockCommandQueue.stubCreateViewModelInstanceNamed { instanceName, viewModelName, fileHandle, _, requestID in
            capturedInstanceName = instanceName
            capturedViewModelName = viewModelName
            capturedFileHandle = fileHandle
            fileService.onViewModelInstanceInstantiated(fileHandle, requestID: requestID, viewModelInstanceHandle: 104)
            expectation.fulfill()
            return 104
        }

        let vmi = try await file.createViewModelInstance(.name("TestInstance", from: .name("TestViewModel")))
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(capturedInstanceName, "TestInstance")
        XCTAssertEqual(capturedViewModelName, "TestViewModel")
        XCTAssertEqual(capturedFileHandle, 123)
        XCTAssertEqual(vmi.viewModelInstanceHandle, 104)
    }

    // MARK: - createViewModelInstance error paths

    @MainActor
    func test_createBlankViewModelInstanceForArtboard_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboard = Artboard(dependencies: .init(artboardService: artboardService), artboardHandle: 42)

        let expectation = expectation(description: "createBlankViewModelInstance called")
        mockCommandQueue.stubCreateBlankViewModelInstance { _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "view model not found")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createViewModelInstance(.blank(from: .artboardDefault(artboard)))
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidViewModelInstance(let message) = error else {
                XCTFail("Expected FileError.invalidViewModelInstance, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("not found"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_createBlankViewModelInstanceNamed_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createBlankViewModelInstanceNamed called")
        mockCommandQueue.stubCreateBlankViewModelInstanceNamed { _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "view model \"Invalid\" not found")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createViewModelInstance(.blank(from: .name("Invalid")))
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidViewModelInstance(let message) = error else {
                XCTFail("Expected FileError.invalidViewModelInstance, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("Invalid"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_createDefaultViewModelInstanceForArtboard_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboard = Artboard(dependencies: .init(artboardService: artboardService), artboardHandle: 42)

        let expectation = expectation(description: "createDefaultViewModelInstance called")
        mockCommandQueue.stubCreateDefaultViewModelInstance { _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "no default view model for artboard")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createViewModelInstance(.viewModelDefault(from: .artboardDefault(artboard)))
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidViewModelInstance(let message) = error else {
                XCTFail("Expected FileError.invalidViewModelInstance, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("no default"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_createDefaultViewModelInstanceNamed_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createDefaultViewModelInstanceNamed called")
        mockCommandQueue.stubCreateDefaultViewModelInstanceNamed { _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "view model \"Missing\" not found")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createViewModelInstance(.viewModelDefault(from: .name("Missing")))
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidViewModelInstance(let message) = error else {
                XCTFail("Expected FileError.invalidViewModelInstance, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("Missing"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_createNamedViewModelInstanceForArtboard_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService
        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboard = Artboard(dependencies: .init(artboardService: artboardService), artboardHandle: 42)

        let expectation = expectation(description: "createViewModelInstanceNamedForArtboard called")
        mockCommandQueue.stubCreateViewModelInstanceNamedForArtboard { _, _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "instance \"BadInstance\" not found")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createViewModelInstance(.name("BadInstance", from: .artboardDefault(artboard)))
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidViewModelInstance(let message) = error else {
                XCTFail("Expected FileError.invalidViewModelInstance, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("BadInstance"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_createNamedViewModelInstance_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "createViewModelInstanceNamed called")
        mockCommandQueue.stubCreateViewModelInstanceNamed { _, _, fileHandle, _, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "instance \"BadInstance\" not found in \"TestVM\"")
            expectation.fulfill()
            return 0
        }

        do {
            _ = try await file.createViewModelInstance(.name("BadInstance", from: .name("TestVM")))
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidViewModelInstance(let message) = error else {
                XCTFail("Expected FileError.invalidViewModelInstance, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("BadInstance"))
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    // MARK: - getAssets

    @MainActor
    func test_getAssets_withValidFileHandle_returnsAssets() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "file assets received")
        mockCommandQueue.stubRequestFileAssets { fileHandle, requestID in
            XCTAssertEqual(fileHandle, 1)
            let assets: [[String: Any]] = [
                ["name": "hero.png", "uniqueName": "hero-1", "assetID": UInt32(1), "cdnUUID": "uuid-1", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "png", "type": RiveFileAssetType.image.rawValue, "rawType": UInt16(105)],
                ["name": "body.ttf", "uniqueName": "body-2", "assetID": UInt32(2), "cdnUUID": "uuid-2", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "ttf", "type": RiveFileAssetType.font.rawValue, "rawType": UInt16(141)],
                ["name": "click.mp3", "uniqueName": "click-3", "assetID": UInt32(3), "cdnUUID": "uuid-3", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "mp3", "type": RiveFileAssetType.audio.rawValue, "rawType": UInt16(406)],
                ["name": "data.bin", "uniqueName": "data-4", "assetID": UInt32(4), "cdnUUID": "", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "bin", "type": RiveFileAssetType.blob.rawValue, "rawType": UInt16(649)],
                ["name": "script.luau", "uniqueName": "script-5", "assetID": UInt32(5), "cdnUUID": "", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "luau", "type": RiveFileAssetType.unknown.rawValue, "rawType": UInt16(529)],
                ["name": "module.wasm", "uniqueName": "module-6", "assetID": UInt32(6), "cdnUUID": "", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "wasm", "type": RiveFileAssetType.unknown.rawValue, "rawType": UInt16(1071)],
                ["name": "shader.rstb", "uniqueName": "shader-7", "assetID": UInt32(7), "cdnUUID": "", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "rstb", "type": RiveFileAssetType.unknown.rawValue, "rawType": UInt16(970)],
                ["name": "manifest", "uniqueName": "manifest-8", "assetID": UInt32(8), "cdnUUID": "", "cdnBaseURL": "https://cdn.example.com", "fileExtension": "", "type": RiveFileAssetType.unknown.rawValue, "rawType": UInt16(642)]
            ]
            fileService.onFileAssetsListed(1, requestID: requestID, assets: assets)
            expectation.fulfill()
        }

        let assets = try await file.getAssets()
        await fulfillment(of: [expectation], timeout: 1)
        let expectedTypes: [File.Asset.AssetType] = [
            .image, .font, .audio, .blob,
            .unknown(529), .unknown(1071), .unknown(970), .unknown(642)
        ]
        XCTAssertEqual(assets.count, expectedTypes.count)
        XCTAssertEqual(assets.map(\.type), expectedTypes)
        XCTAssertEqual(assets[0].name, "hero.png")
        XCTAssertEqual(assets[0].uniqueName, "hero-1")
        XCTAssertEqual(assets[0].assetID, 1)
        XCTAssertEqual(assets[0].cdn?.uuid, "uuid-1")
        XCTAssertEqual(assets[0].cdn?.baseURL, "https://cdn.example.com")
        XCTAssertEqual(assets[0].fileExtension, "png")
        XCTAssertEqual(assets[0].type, .image)
        XCTAssertEqual(assets[1].name, "body.ttf")
        XCTAssertEqual(assets[1].uniqueName, "body-2")
        XCTAssertEqual(assets[1].type, .font)
        XCTAssertEqual(assets[2].name, "click.mp3")
        XCTAssertEqual(assets[2].uniqueName, "click-3")
        XCTAssertEqual(assets[2].type, .audio)

        let cachedAssets = try await file.getAssets()
        XCTAssertEqual(cachedAssets, assets)
        XCTAssertEqual(mockCommandQueue.requestFileAssetsCalls.count, 1)
    }

    @MainActor
    func test_getAssets_withEmptyAssets_returnsEmptyArray() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "file assets received")
        mockCommandQueue.stubRequestFileAssets { fileHandle, requestID in
            XCTAssertEqual(fileHandle, 1)
            fileService.onFileAssetsListed(1, requestID: requestID, assets: [])
            expectation.fulfill()
        }

        let assets = try await file.getAssets()
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertTrue(assets.isEmpty)

        let cachedAssets = try await file.getAssets()
        XCTAssertTrue(cachedAssets.isEmpty)
        XCTAssertEqual(mockCommandQueue.requestFileAssetsCalls.count, 1)
    }

    @MainActor
    func test_getAssets_withInvalidAssetDictionary_throwsInvalidAsset() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "file assets error")
        mockCommandQueue.stubRequestFileAssets { fileHandle, requestID in
            let invalidAssets: [[String: Any]] = [["missing": "keys"]]
            fileService.onFileAssetsListed(1, requestID: requestID, assets: invalidAssets)
            expectation.fulfill()
        }

        do {
            _ = try await file.getAssets()
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidAsset = error else {
                XCTFail("Expected FileError.invalidAsset, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_getAssets_whenServerReportsError_throws() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let expectation = expectation(description: "file assets error")
        mockCommandQueue.stubRequestFileAssets { fileHandle, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "file not found")
            expectation.fulfill()
        }

        do {
            _ = try await file.getAssets()
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidFile = error else {
                XCTFail("Expected FileError.invalidFile, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError, got \(type(of: error)): \(error)")
        }

        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_getAssets_afterServerError_retries() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let fileService = file.dependencies.fileService

        let errorExpectation = expectation(description: "file assets error")
        mockCommandQueue.stubRequestFileAssets { fileHandle, requestID in
            fileService.onFileError(fileHandle, requestID: requestID, message: "file not found")
            errorExpectation.fulfill()
        }

        do {
            _ = try await file.getAssets()
            XCTFail("Expected FileError to be thrown")
        } catch let error as FileError {
            guard case .invalidFile = error else {
                XCTFail("Expected FileError.invalidFile, got \(error)")
                return
            }
        }

        await fulfillment(of: [errorExpectation], timeout: 1)

        let retryExpectation = expectation(description: "file assets retry")
        mockCommandQueue.stubRequestFileAssets { fileHandle, requestID in
            fileService.onFileAssetsListed(fileHandle, requestID: requestID, assets: [])
            retryExpectation.fulfill()
        }

        let assets = try await file.getAssets()
        await fulfillment(of: [retryExpectation], timeout: 1)
        XCTAssertTrue(assets.isEmpty)
        XCTAssertEqual(mockCommandQueue.requestFileAssetsCalls.count, 2)
    }

    @MainActor
    func test_getAssets_whenCancelled_throwsCancelledError() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)
        let fileService = file.dependencies.fileService

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubRequestFileAssets { _, _ in
            enteredContinuation.fulfill()
        }

        let task = Task { @MainActor in
            try await file.getAssets()
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }

        let retryExpectation = expectation(description: "file assets retry")
        mockCommandQueue.stubRequestFileAssets { fileHandle, requestID in
            fileService.onFileAssetsListed(fileHandle, requestID: requestID, assets: [])
            retryExpectation.fulfill()
        }

        let assets = try await file.getAssets()
        await fulfillment(of: [retryExpectation], timeout: 1)
        XCTAssertTrue(assets.isEmpty)
        XCTAssertEqual(mockCommandQueue.requestFileAssetsCalls.count, 2)
    }

    // MARK: - File.Asset type mapping

    func test_assetType_image_mapsFromRiveFileAssetType() throws {
        let dict: [String: Any] = [
            "name": "hero.png", "uniqueName": "hero-1", "assetID": UInt32(1),
            "cdnUUID": "uuid-1", "cdnBaseURL": "https://cdn.example.com",
            "fileExtension": "png", "type": RiveFileAssetType.image.rawValue,
            "rawType": UInt16(105)
        ]
        let asset = try File.Asset(from: dict)
        XCTAssertEqual(asset.name, "hero.png")
        XCTAssertEqual(asset.uniqueName, "hero-1")
        XCTAssertEqual(asset.assetID, 1)
        XCTAssertEqual(asset.cdn?.uuid, "uuid-1")
        XCTAssertEqual(asset.cdn?.baseURL, "https://cdn.example.com")
        XCTAssertEqual(asset.fileExtension, "png")
        XCTAssertEqual(asset.type, .image)
    }

    func test_assetType_font_mapsFromRiveFileAssetType() throws {
        let dict: [String: Any] = [
            "name": "body.ttf", "uniqueName": "body-2", "assetID": UInt32(2),
            "cdnUUID": "uuid-2", "cdnBaseURL": "https://cdn.example.com/fonts",
            "fileExtension": "ttf", "type": RiveFileAssetType.font.rawValue,
            "rawType": UInt16(141)
        ]
        let asset = try File.Asset(from: dict)
        XCTAssertEqual(asset.name, "body.ttf")
        XCTAssertEqual(asset.uniqueName, "body-2")
        XCTAssertEqual(asset.assetID, 2)
        XCTAssertEqual(asset.cdn?.uuid, "uuid-2")
        XCTAssertEqual(asset.cdn?.baseURL, "https://cdn.example.com/fonts")
        XCTAssertEqual(asset.fileExtension, "ttf")
        XCTAssertEqual(asset.type, .font)
    }

    func test_assetType_audio_mapsFromRiveFileAssetType() throws {
        let dict: [String: Any] = [
            "name": "click.mp3", "uniqueName": "click-3", "assetID": UInt32(3),
            "cdnUUID": "uuid-3", "cdnBaseURL": "https://cdn.example.com/audio",
            "fileExtension": "mp3", "type": RiveFileAssetType.audio.rawValue,
            "rawType": UInt16(406)
        ]
        let asset = try File.Asset(from: dict)
        XCTAssertEqual(asset.name, "click.mp3")
        XCTAssertEqual(asset.uniqueName, "click-3")
        XCTAssertEqual(asset.assetID, 3)
        XCTAssertEqual(asset.cdn?.uuid, "uuid-3")
        XCTAssertEqual(asset.cdn?.baseURL, "https://cdn.example.com/audio")
        XCTAssertEqual(asset.fileExtension, "mp3")
        XCTAssertEqual(asset.type, .audio)
    }

    func test_assetType_unknown_preservesRawType() throws {
        let dict: [String: Any] = [
            "name": "data.bin", "uniqueName": "data-4", "assetID": UInt32(4),
            "cdnUUID": "uuid-4", "cdnBaseURL": "https://cdn.example.com/other",
            "fileExtension": "bin", "type": RiveFileAssetType.unknown.rawValue,
            "rawType": UInt16(999)
        ]
        let asset = try File.Asset(from: dict)
        XCTAssertEqual(asset.name, "data.bin")
        XCTAssertEqual(asset.uniqueName, "data-4")
        XCTAssertEqual(asset.assetID, 4)
        XCTAssertEqual(asset.cdn?.uuid, "uuid-4")
        XCTAssertEqual(asset.cdn?.baseURL, "https://cdn.example.com/other")
        XCTAssertEqual(asset.fileExtension, "bin")
        XCTAssertEqual(asset.type, .unknown(999))
    }

    func test_asset_withEmptyCDNUUIDAndDefaultBaseURL_hasNoCDN() throws {
        let dict: [String: Any] = [
            "name": "embedded.png", "uniqueName": "embedded-5", "assetID": UInt32(5),
            "cdnUUID": "", "cdnBaseURL": "https://public.rive.app/cdn/uuid",
            "fileExtension": "png", "type": RiveFileAssetType.image.rawValue,
            "rawType": UInt16(105)
        ]

        let asset = try File.Asset(from: dict)

        XCTAssertNil(asset.cdn)
    }

    // MARK: - Cancellation

    @MainActor
    func test_loadFile_whenCancelled_throwsCancelledError() async throws {
        let mockCommandQueue = MockCommandQueue()
        let fileService = FileService(dependencies: .init(commandQueue: mockCommandQueue))

        let testData = Data([0x52, 0x49, 0x56, 0x45])

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubLoadFile { data, listener, requestID in
            enteredContinuation.fulfill()
            return 0
        }

        let task = Task { @MainActor in
            try await fileService.loadFile(data: testData, configuration: .init())
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }
    }

    @MainActor
    func test_getArtboardNames_whenCancelled_throwsCancelledError() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubRequestArtboardNames { _, _ in
            enteredContinuation.fulfill()
        }

        let task = Task { @MainActor in
            try await file.getArtboardNames()
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }
    }

    @MainActor
    func test_getViewModelNames_whenCancelled_throwsCancelledError() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubRequestViewModelNames { _, _ in
            enteredContinuation.fulfill()
        }

        let task = Task { @MainActor in
            try await file.getViewModelNames()
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }
    }

    @MainActor
    func test_getViewModelEnums_whenCancelled_throwsCancelledError() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 1)

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubRequestViewModelEnums { _, _ in
            enteredContinuation.fulfill()
        }

        let task = Task { @MainActor in
            try await file.getViewModelEnums()
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }
    }

    @MainActor
    func test_createDefaultArtboard_whenCancelled_throwsCancelledError() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubCreateDefaultArtboard { _, _, _ in
            enteredContinuation.fulfill()
            return 0
        }

        let task = Task { @MainActor in
            try await file.createArtboard()
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }
    }

    @MainActor
    func test_createDefaultViewModelInstance_whenCancelled_throwsCancelledError() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)
        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboard = Artboard(dependencies: .init(artboardService: artboardService), artboardHandle: 42)

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubCreateDefaultViewModelInstance { _, _, _, _ in
            enteredContinuation.fulfill()
            return 0
        }

        let task = Task { @MainActor in
            try await file.createViewModelInstance(.viewModelDefault(from: .artboardDefault(artboard)))
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }
    }

    @MainActor
    func test_deleteFile_whenCancelled_throwsCancelledError() async throws {
        let mockCommandQueue = MockCommandQueue()
        let fileService = FileService(dependencies: .init(commandQueue: mockCommandQueue))

        let enteredContinuation = expectation(description: "entered continuation")
        mockCommandQueue.stubDeleteFile { _, _ in
            enteredContinuation.fulfill()
        }

        let task = Task { @MainActor in
            try await fileService.deleteFile(123)
        }

        await fulfillment(of: [enteredContinuation], timeout: 1)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected FileError.cancelled to be thrown")
        } catch let error as FileError {
            guard case .cancelled = error else {
                XCTFail("Expected FileError.cancelled, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected FileError.cancelled, got \(type(of: error)): \(error)")
        }
    }

    // MARK: - Equality

    @MainActor
    func test_equality_withSameFileHandle_returnsTrue() async {
        let (file1, _, _, _) = await File.mock(fileHandle: 1)
        let (file2, _, _, _) = await File.mock(fileHandle: 1)

        XCTAssertEqual(file1, file2)
    }

    @MainActor
    func test_equality_withDifferentFileHandles_returnsFalse() async {
        let (file1, _, _, _) = await File.mock(fileHandle: 1)
        let (file2, _, _, _) = await File.mock(fileHandle: 2)

        XCTAssertNotEqual(file1, file2)
    }

    @MainActor
    func test_deinit_deletesFileAndThenDeletesFileListener() async {
        let deleteFileExpectation = expectation(description: "deleteFile called")
        let deleteFileListenerExpectation = expectation(description: "deleteFileListener called")
        let mockCommandQueue = MockCommandQueue()
        let mockCommandServer = MockCommandServer()
        var file: File? = await File.mock(
            fileHandle: 123,
            commandQueue: mockCommandQueue,
            commandServer: mockCommandServer
        ).file
        let fileService = file!.dependencies.fileService

        mockCommandQueue.stubDeleteFile { fileHandle, requestID in
            XCTAssertEqual(fileHandle, 123)
            XCTAssertTrue(
                mockCommandQueue.deleteFileListenerCalls.isEmpty,
                "Listener should not be removed before delete callback is received"
            )
            deleteFileExpectation.fulfill()
            fileService.onFileDeleted(fileHandle, requestID: requestID)
        }

        mockCommandQueue.stubDeleteFileListener { fileHandle in
            XCTAssertEqual(fileHandle, 123)
            deleteFileListenerExpectation.fulfill()
        }

        weak var weakFile = file
        autoreleasepool {
            file = nil
        }
        XCTAssertNil(weakFile)

        await fulfillment(of: [deleteFileExpectation, deleteFileListenerExpectation], timeout: 1)
        XCTAssertEqual(mockCommandQueue.deleteFileCalls.count, 1)
        XCTAssertEqual(mockCommandQueue.deleteFileListenerCalls.count, 1)
        XCTAssertEqual(mockCommandQueue.deleteFileListenerCalls.first?.fileHandle, 123)
    }
    
    @MainActor
    func test_getDefaultViewModelInfo_withValidArtboard_returnsViewModelInfo() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 123)

        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboardDependencies = Artboard.Dependencies(
            artboardService: artboardService
        )
        let artboard = Artboard(dependencies: artboardDependencies, artboardHandle: 42)
        
        // Mock the command queue to trigger the onDefaultViewModelInfoReceived callback
        let expectation = expectation(description: "default view model info received")
        mockCommandQueue.stubRequestDefaultViewModelInfo { artboardHandle, fileHandle, requestID in
            XCTAssertEqual(artboardHandle, 42)
            XCTAssertEqual(fileHandle, 123)
            // Simulate the callback from the command queue
            artboardService.onDefaultViewModelInfoReceived(artboardHandle, requestID: requestID, viewModelName: "TestViewModel", instanceName: "TestInstance")
            expectation.fulfill()
        }
        
        let (viewModelName, instanceName) = try await file.getDefaultViewModelInfo(for: artboard)
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(viewModelName, "TestViewModel")
        XCTAssertEqual(instanceName, "TestInstance")
        
        // Verify that the request was tracked
        XCTAssertEqual(mockCommandQueue.requestDefaultViewModelInfoCalls.count, 1)
        XCTAssertEqual(mockCommandQueue.requestDefaultViewModelInfoCalls.first?.artboardHandle, 42)
        XCTAssertEqual(mockCommandQueue.requestDefaultViewModelInfoCalls.first?.fileHandle, 123)
    }
    
    @MainActor
    func test_getDefaultViewModelInfo_passesCorrectArtboardAndFileHandles() async throws {
        let (file, mockCommandQueue, _, _) = await File.mock(fileHandle: 456)

        let artboardService = ArtboardService(dependencies: .init(commandQueue: mockCommandQueue))
        let artboardDependencies = Artboard.Dependencies(
            artboardService: artboardService
        )
        let artboard = Artboard(dependencies: artboardDependencies, artboardHandle: 789)
        
        // Mock the command queue to verify correct handles are passed
        let expectation = expectation(description: "default view model info received")
        mockCommandQueue.stubRequestDefaultViewModelInfo { artboardHandle, fileHandle, requestID in
            XCTAssertEqual(artboardHandle, 789)
            XCTAssertEqual(fileHandle, 456)
            // Simulate the callback from the command queue
            artboardService.onDefaultViewModelInfoReceived(artboardHandle, requestID: requestID, viewModelName: "AnotherViewModel", instanceName: "AnotherInstance")
            expectation.fulfill()
        }
        
        _ = try await file.getDefaultViewModelInfo(for: artboard)
        await fulfillment(of: [expectation], timeout: 1)
    }

    @MainActor
    func test_getGlobalViewModelNames_cachesEmptyMetadata() async throws {
        let (file, commandQueue, _, _) = await File.mock(fileHandle: 123)
        let service = file.dependencies.fileService
        commandQueue.stubRequestGlobalViewModelNames { handle, requestID in
            service.onGlobalViewModelsListed(handle, requestID: requestID, names: [])
        }
        let first = try await file.getGlobalViewModelNames()
        let second = try await file.getGlobalViewModelNames()
        XCTAssertTrue(first.isEmpty)
        XCTAssertTrue(second.isEmpty)
        XCTAssertEqual(commandQueue.requestGlobalViewModelNamesCalls.count, 1)
    }


    // MARK: - Allocation errors

    @MainActor
    func test_loadFile_whenCopyThrowsBadAlloc_throwsError() async throws {
        try await assertCopyError(.badAlloc)
    }

    @MainActor
    func test_loadFile_whenCopyThrowsLengthError_throwsError() async throws {
        try await assertCopyError(.lengthError)
    }

    @MainActor
    func test_loadFile_withValidData_succeeds() async throws {
        let worker = try await Worker()
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "empty", withExtension: "riv"
        ))
        let validData = try Data(contentsOf: url)
        let asset = try await File(source: .data(validData), worker: worker)
        XCTAssertNotEqual(asset.fileHandle, 0)
    }

    @MainActor
    private func assertCopyError(_ failure: AssetCopyFailure) async throws {
        let copier = TestAssetDataCopier(failure: failure)
        let worker = try await Worker(assetDataCopier: copier)
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "empty", withExtension: "riv"
        ))
        let validData = try Data(contentsOf: url)
        let finished = expectation(description: "Swift receives copy error")
        let task = Task { @MainActor in
            defer { finished.fulfill() }
            do {
                _ = try await File(source: .data(validData), worker: worker)
                XCTFail("Expected FileError.invalidFile")
            } catch FileError.invalidFile {
            } catch {
                XCTFail("Expected FileError.invalidFile, got \(error)")
            }
        }
        await fulfillment(of: [finished], timeout: 1)
        task.cancel()
    }

}
