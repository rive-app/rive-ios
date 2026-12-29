//
//  RiveUIFile.swift
//  RiveRuntime
//
//  Created by David Skuza on 8/4/25.
//  Copyright © 2025 Rive. All rights reserved.
//

import Foundation

/// A class that represents a Rive file, providing asynchronous access to its data and operations.
///
/// Files can be loaded from local bundles or remote URLs, and provide access to artboards,
/// state machines, and view models contained within the Rive file.
public final class File: Equatable, Sendable {
    /// Options applied when a file is loaded. They are fixed for the file's lifetime.
    public struct Configuration: Sendable {
        /// Whether eligible artboards, animations, and view model instances decode the first
        /// time they are used instead of while the file loads.
        ///
        /// Deferring can reduce initial loading time, especially for large files whose contents
        /// are only partly used, but may increase latency on first use. The file bytes are still
        /// read upfront, and the first artboard is decoded while loading. Deferred contents
        /// decode on the worker that owns the file, and a copy of their bytes is kept in memory
        /// until then.
        ///
        /// Malformed deferred contents are not detected while loading. Instead of the load
        /// throwing, creating a malformed artboard throws `FileError.invalidArtboard`, while an
        /// artboard that nests it loads with the nested artboard empty. A malformed view model
        /// instance keeps only the values read before the error. Defaults to `false`.
        public let deferDecoding: Bool

        /// Names of Rive Runtime Extensions (`@ffi` names such as `"rive.battery"`) this file's
        /// scripts may call. Register each extension with `RiveRuntimeExtensions` before loading;
        /// the grant lasts as long as the file. Defaults to none.
        ///
        /// Loading throws `RiveRuntimeExtensionsError.unavailable` when this list is not empty and
        /// this RiveRuntime build does not include the AnimaScript (WASM) scripting VM.
        public let runtimeExtensionGrants: [String]

        /// Creates a file configuration.
        ///
        /// - Parameters:
        ///   - deferDecoding: Whether eligible file contents decode on first use
        ///     instead of while loading. Defaults to `false`.
        ///   - runtimeExtensionGrants: Names of registered Rive Runtime Extensions the file's scripts
        ///     may call. Defaults to none.
        public init(deferDecoding: Bool = false, runtimeExtensionGrants: [String] = []) {
            self.deferDecoding = deferDecoding
            self.runtimeExtensionGrants = runtimeExtensionGrants
        }
    }

    /// The underlying type for the file handle identifier.
    ///
    /// Handle to a file instance in the C++ runtime. Obtained from the command queue
    /// when a file is loaded via `FileService.loadFile`, and used in all subsequent
    /// command queue operations. Automatically cleaned up when this `File` instance
    /// is deallocated via `FileService.deleteFile`.
    typealias FileHandle = UInt64

    /// The internal handle that identifies this file instance.
    ///
    /// This handle links this Swift object to the underlying C++ file in the runtime.
    /// It's obtained from the command queue when the file is loaded and is used for
    /// all command queue operations that reference this file.
    let fileHandle: FileHandle
    /// Dependencies required for file operations and server communication
    let dependencies: Dependencies

    let worker: Worker

    /// File asset metadata is immutable for the lifetime of a loaded file.
    @MainActor
    private var cachedAssets: [Asset]?

    @MainActor
    private var cachedGlobalViewModelNames: [String]?

    private static func logContext(for handle: FileHandle) -> String {
        "[File (\(handle))]"
    }

    /// Creates a new File instance by loading Rive file data from the specified source.
    ///
    /// The file data is loaded asynchronously in a background thread from either a local bundle or remote URL,
    /// then parsed and made available for creating artboards and accessing file contents.
    ///
    /// - Parameters:
    ///   - source: The source containing the Rive file data (local bundle or remote URL)
    ///   - worker: The worker that will process this file
    ///   - configuration: The options applied when loading the file. Defaults to eager decoding.
    /// - Throws: `FileError` if the file cannot be loaded or parsed. With deferred decoding,
    ///   malformed deferred contents are detected only when first used; see
    ///   `Configuration.deferDecoding`.
    @MainActor
    public convenience init(
        source: Source,
        worker: Worker,
        configuration: Configuration = .init()
    ) async throws {
        try await self.init(
            dependencies: Dependencies(
                fileLoader: FileLoader(source: source),
                fileService: FileService(
                    dependencies: .init(
                        commandQueue: worker.dependencies.workerService.dependencies.commandQueue
                    )
                ),
            ),
            worker: worker,
            configuration: configuration
        )
    }

    /// Creates a new File instance with custom dependencies
    /// - Parameters:
    ///   - dependencies: The dependencies to use for this file instance
    ///   - worker: The worker that will process this file
    ///   - configuration: The options applied when loading the file
    /// - Throws: `FileError` if the file cannot be loaded
    /// - Note: This initializer is not public, and should only be used by public initializers or in tests
    @MainActor
    convenience init(
        dependencies: Dependencies,
        worker: Worker,
        configuration: Configuration = .init()
    ) async throws {
        RiveLog.debug(tag: .file, "[File] Initializing file")
        let data = try await dependencies.fileLoader.load()
        let handle = try await dependencies.fileService.loadFile(data: data, configuration: configuration)
        RiveLog.debug(tag: .file, "[File (\(handle))] Initialized file")
        self.init(dependencies: dependencies, fileHandle: handle, worker: worker)
    }

    /// Initializes a File with existing dependencies and file handle
    /// - Parameters:
    ///   - dependencies: The dependencies to use for this file instance
    ///   - fileHandle: The pre-loaded file handle
    /// - Note: This initializer is not public, and should only be used by other convenience initializers or in tests
    @MainActor
    init(dependencies: Dependencies, fileHandle: FileHandle, worker: Worker) {
        self.dependencies = dependencies
        self.fileHandle = fileHandle
        self.worker = worker
    }

    deinit {
        let service = dependencies.fileService
        let handle = fileHandle
        RiveLog.debug(tag: .file, "[File (\(handle))] Deinitializing file; scheduling cleanup")
        Task { @MainActor in
            guard let deletedHandle = try? await service.deleteFile(handle) else { return }
            service.deleteFileListener(deletedHandle)
        }
    }

    /// Compares two File instances for equality.
    ///
    /// Two file instances are considered equal if they reference the same underlying file handle,
    /// meaning they represent the same loaded Rive file.
    ///
    /// - Parameters:
    ///   - lhs: The left-hand side file instance
    ///   - rhs: The right-hand side file instance
    /// - Returns: `true` if both files reference the same underlying file handle
    public static func ==(lhs: File, rhs: File) -> Bool {
        return lhs.fileHandle == rhs.fileHandle
    }

    /// Retrieves the names of all artboards contained within this Rive file.
    ///
    /// - Returns: An array of artboard names
    /// - Throws: `FileError` if the artboard names cannot be retrieved
    @MainActor
    public func getArtboardNames() async throws -> [String] {
        return try await dependencies.fileService.getArtboardNames(fileHandle: fileHandle)
    }

    /// Creates an artboard from this file.
    ///
    /// If a name is provided, creates the artboard with that specific name. If `nil` is provided,
    /// creates the default (first) artboard from the file.
    ///
    /// - Parameter name: The name of the artboard to create, or `nil` for the default artboard
    /// - Returns: A new `Artboard` instance
    /// - Throws: `FileError.invalidArtboard` if the server could not instantiate the artboard
    @MainActor
    public func createArtboard(_ name: String? = nil) async throws -> Artboard {
        let logContext = Self.logContext(for: fileHandle)
        if let name {
            RiveLog.debug(tag: .file, "\(logContext) Creating artboard '\(name)'")
        } else {
            RiveLog.debug(tag: .file, "\(logContext) Creating default artboard")
        }
        let commandQueue = worker.dependencies.workerService.dependencies.commandQueue
        let artboardService = ArtboardService(
            dependencies: .init(
                commandQueue: commandQueue
            )
        )
        let handle = try await dependencies.fileService.instantiateArtboard(
            name: name,
            fileHandle: fileHandle,
            observer: artboardService
        )
        return Artboard(
            dependencies: .init(artboardService: artboardService),
            artboardHandle: handle,
            sourceFile: self
        )
    }

    /// Creates a view model instance from this file based on the specified source.
    ///
    /// View model instances provide access to the data structure and bindings defined in the
    /// Rive file. The source determines which view model and instance to create.
    ///
    /// - Parameter source: The source specifying which view model instance to create
    /// - Returns: A new `ViewModelInstance` instance
    /// - Throws: `FileError.invalidViewModelInstance` if the server could not instantiate the view model instance
    @MainActor
    public func createViewModelInstance(_ source: ViewModelInstanceSource) async throws -> ViewModelInstance {
        let logContext = Self.logContext(for: fileHandle)
        RiveLog.debug(tag: .file, "\(logContext) Creating view model instance")
        let commandQueue = worker.dependencies.workerService.dependencies.commandQueue
        let viewModelInstanceService = ViewModelInstanceService(
            dependencies: .init(
                commandQueue: commandQueue
            )
        )
        let handle = try await dependencies.fileService.instantiateViewModelInstance(
            source: source,
            fileHandle: fileHandle,
            observer: viewModelInstanceService
        )
        return ViewModelInstance(
            handle: handle,
            dependencies: .init(viewModelInstanceService: viewModelInstanceService)
        )
    }

    /// Retrieves the names of all view models defined in this Rive file.
    ///
    /// View models define the data structure and bindings for artboards. This method
    /// allows discovery of all available view models in the file.
    ///
    /// - Returns: An array of view model names
    /// - Throws: `FileError` if the view model names cannot be retrieved
    @MainActor
    public func getViewModelNames() async throws -> [String] {
        return try await dependencies.fileService.getViewModelNames(fileHandle: fileHandle)
    }

    /// Retrieves the names of all global view models defined in this Rive file.
    ///
    /// Successful results are cached for the lifetime of the file.
    ///
    /// - Returns: An array of global view model names
    /// - Throws: `FileError` if the global view model names cannot be retrieved
    @MainActor
    public func getGlobalViewModelNames() async throws -> [String] {
        if let cachedGlobalViewModelNames {
            return cachedGlobalViewModelNames
        }
        let names = try await dependencies.fileService.getGlobalViewModelNames(fileHandle: fileHandle)
        cachedGlobalViewModelNames = names
        return names
    }

    /// Retrieves the names of all instances for a specific view model.
    ///
    /// A view model can have multiple instances, each representing a different configuration
    /// or state of the same data structure.
    ///
    /// - Parameter viewModel: The name of the view model to query
    /// - Returns: An array of instance names for the specified view model
    /// - Throws: `FileError` if the instance names cannot be retrieved
    @MainActor
    public func getInstanceNames(of viewModel: String) async throws -> [String] {
        return try await dependencies.fileService.getInstanceNames(of: viewModel, from: fileHandle)
    }

    /// Retrieves the property definitions for a specific view model.
    ///
    /// Properties define the data fields available in a view model instance, including
    /// their types, names, and optional metadata.
    ///
    /// - Parameter viewModel: The name of the view model to query
    /// - Returns: An array of `ViewModelProperty` instances describing each property
    /// - Throws: `FileError` if the request fails, `ViewModelPropertyError` if property parsing fails
    @MainActor
    public func getProperties(of viewModel: String) async throws -> [ViewModelProperty] {
        return try await dependencies.fileService.getProperties(of: viewModel, from: fileHandle)
    }

    /// Retrieves all enum definitions defined in this Rive file.
    ///
    /// Enums define named sets of string values that can be used as property types in view models.
    ///
    /// - Returns: An array of `ViewModelEnum` instances, each containing the enum name and its values
    /// - Throws: `FileError` if the request fails, `ViewModelEnumError` if enum parsing fails
    @MainActor
    public func getViewModelEnums() async throws -> [ViewModelEnum] {
        return try await dependencies.fileService.getViewModelEnums(from: fileHandle)
    }

    /// Retrieves all assets contained in this Rive file.
    ///
    /// Assets include images, fonts, and audio files that are embedded in or referenced by
    /// the Rive file. Each asset includes metadata such as its name, type, CDN information,
    /// and file extension. Use an asset's `uniqueName` when registering its replacement with
    /// this file's worker.
    ///
    /// - Returns: An array of `Asset` instances describing each asset in the file
    /// - Throws: `FileError` if the request fails
    @MainActor
    public func getAssets() async throws -> [Asset] {
        if let cachedAssets {
            return cachedAssets
        }

        let assets = try await dependencies.fileService.getFileAssets(fileHandle: fileHandle)
        cachedAssets = assets
        return assets
    }

    /// Retrieves the default view model information for an artboard.
    ///
    /// View models define the data structure and bindings for an artboard. This method
    /// allows discovery of which view model and instance are associated with the artboard by default.
    ///
    /// - Parameter artboard: The artboard to query for default view model information
    /// - Returns: A tuple containing the view model name and instance name
    /// - Throws: `ArtboardError` if the request fails
    @MainActor
    public func getDefaultViewModelInfo(for artboard: Artboard) async throws -> (viewModelName: String, instanceName: String) {
        return try await artboard.getDefaultViewModelInfo(parent: self)
    }
}

extension File {
    /// Container for all dependencies required by a File instance.
    struct Dependencies: Sendable {
        /// Handles loading of Rive file data from various sources.
        /// Does not interact with the command queue; only handles data retrieval.
        let fileLoader: FileLoaderProtocol
        /// Provides file-level services via command queue interactions.
        /// Implements `FileListener` to receive callbacks from the command server.
        let fileService: FileService
    }
}
