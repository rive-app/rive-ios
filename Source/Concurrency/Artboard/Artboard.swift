//
//  RiveUIArtboard.swift
//  RiveRuntime
//
//  Created by David Skuza on 8/4/25.
//  Copyright © 2025 Rive. All rights reserved.
//

import Foundation

/// A class that represents a Rive artboard, providing access to its data and operations.
///
/// Artboards are the top-level containers in Rive files that hold all the graphics, animations,
/// and state machines. Each artboard can have multiple state machines and can be rendered
/// independently.
public final class Artboard: Equatable, Sendable {
    /// The underlying type for the artboard handle identifier.
    ///
    /// Handle to an artboard instance in the C++ runtime. Obtained from the command queue
    /// when an artboard is created via `ArtboardService.createArtboard`, and used in all
    /// subsequent command queue operations. Automatically cleaned up when this `Artboard`
    /// instance is deallocated via `ArtboardService.deleteArtboard`.
    typealias ArtboardHandle = UInt64

    /// The internal handle that identifies this artboard instance.
    let artboardHandle: ArtboardHandle
    let sourceFile: File

    /// The dependencies required for artboard operations.
    let dependencies: Dependencies

    private static func logContext(for handle: ArtboardHandle) -> String {
        "[Artboard (\(handle))]"
    }

    /// Initializes an Artboard with an artboard handle
    ///
    /// This initializer is used internally when an artboard handle has already been
    /// created, typically by the artboard service or in test scenarios.
    ///
    /// - Parameters:
    ///   - dependencies: The dependencies required for artboard operations.
    ///   - artboardHandle: The pre-created artboard handle.
    ///
    /// - Note: This initializer is not public, and should only be used by File or in tests.
    @MainActor
    init(dependencies: Dependencies, artboardHandle: ArtboardHandle, sourceFile: File) {
        self.dependencies = dependencies
        self.artboardHandle = artboardHandle
        self.sourceFile = sourceFile
    }

    deinit {
        let service = dependencies.artboardService
        let handle = artboardHandle
        RiveLog.debug(tag: .artboard, "\(Self.logContext(for: handle)) Deinitializing artboard; scheduling cleanup")
        Task { @MainActor in
            guard let deletedHandle = try? await service.deleteArtboard(handle) else { return }
            service.deleteArtboardListener(deletedHandle)
        }
    }

    /// Compares two Artboard instances for equality.
    ///
    /// Two artboard instances are considered equal if they reference the same underlying
    /// artboard handle. This means they represent the same artboard in the C++ runtime.
    ///
    /// - Parameters:
    ///   - lhs: The left-hand side artboard instance.
    ///   - rhs: The right-hand side artboard instance.
    /// - Returns: `true` if both artboards reference the same underlying artboard handle.
    public static func ==(lhs: Artboard, rhs: Artboard) -> Bool {
        return lhs.artboardHandle == rhs.artboardHandle
    }

    /// Retrieves the names of all state machines available on this artboard.
    ///
    /// State machines manage complex animation states and transitions between them.
    /// This method allows discovery of what state machines are available for interaction.
    ///
    /// - Returns: An array of state machine names available on this artboard
    /// - Throws: `ArtboardError` if the request fails
    @MainActor
    public func getStateMachineNames() async throws -> [String] {
        return try await dependencies.artboardService.getStateMachineNames(from: artboardHandle)
    }

    /// Retrieves the current size of this artboard.
    ///
    /// The size is in artboard units. If the artboard has not been resized, this is its
    /// authored size. If it has been resized, for example by a view using `.layout` fit,
    /// this is the applied size divided by the layout scale factor, not the drawable size.
    ///
    /// - Returns: The current size of the artboard.
    /// - Throws: `ArtboardError.invalidArtboard` if the artboard handle is invalid.
    @MainActor
    public func size() async throws -> CGSize {
        return try await dependencies.artboardService.getSize(of: artboardHandle)
    }

    /// Creates and binds a state machine from this artboard using its authored defaults.
    ///
    /// If a name is provided, creates the state machine with that specific name. If `nil` is provided,
    /// creates the default state machine from the artboard.
    ///
    /// - Parameter name: The name of the state machine to create, or `nil` for the default state machine
    /// - Returns: A new `StateMachine` instance
    /// - Throws: `ArtboardError.invalidStateMachine` if the specified state machine name does not exist
    @MainActor
    public func createStateMachine(_ name: String? = nil) async throws -> StateMachine {
        return try await createStateMachine(name, binding: nil)
    }

    /// Creates and binds a state machine from this artboard with optional view model instances.
    ///
    /// If a name is provided, creates the state machine with that specific name. If `nil` is provided,
    /// creates the default state machine from the artboard. Supplied main and global view model
    /// instances are applied before binding. When an instance is not supplied, the runtime creates
    /// and binds its authored default when available.
    ///
    /// Retain references to any supplied instances you need to read or modify after binding.
    /// Bound instances cannot be retrieved through the state machine.
    ///
    /// - Parameters:
    ///   - name: The name of the state machine to create, or `nil` for the default state machine
    ///   - main: The main view model instance to bind, or `nil` to use the authored default
    ///   - globals: The global view model instances to bind
    /// - Returns: A new `StateMachine` instance
    /// - Throws: `ArtboardError.invalidStateMachine` if the specified state machine name does not
    ///   exist, or ``StateMachineError.duplicateGlobalViewModelInstance(_:)`` if the same global name
    ///   appears more than once. Throws ``StateMachineError.invalidGlobalViewModelName(_:)`` for
    ///   names not defined as globals in the source file, or ``StateMachineError.error(_:)`` if
    ///   metadata cannot be read
    @MainActor
    public func createStateMachine(
        _ name: String? = nil,
        binding main: ViewModelInstance? = nil,
        @GlobalViewModelInstanceBindingsBuilder globals: () -> [(String, ViewModelInstance)] = { [] }
    ) async throws -> StateMachine {
        let globals = globals()
        try GlobalViewModelInstanceBindingsBuilder.validate(globals)
        let stateMachine = try await instantiateStateMachine(name)
        try await stateMachine.bindViewModelInstances(main: main) {
            for binding in globals {
                binding
            }
        }
        return stateMachine
    }

    @MainActor
    func instantiateStateMachine(_ name: String? = nil) async throws -> StateMachine {
        let logContext = Self.logContext(for: artboardHandle)
        if let name {
            RiveLog.debug(tag: .artboard, "\(logContext) Creating state machine '\(name)'")
        } else {
            RiveLog.debug(tag: .artboard, "\(logContext) Creating default state machine")
        }
        let stateMachineService = StateMachineService(
            dependencies: .init(
                commandQueue: dependencies.artboardService.dependencies.commandQueue
            )
        )
        let handle = try await dependencies.artboardService.instantiateStateMachine(
            name: name,
            artboardHandle: artboardHandle,
            observer: stateMachineService
        )
        return StateMachine(
            dependencies: .init(stateMachineService: stateMachineService),
            stateMachineHandle: handle,
            sourceArtboard: self
        )
    }

    // MARK: - Internal Methods

    /// Retrieves the default view model information for this artboard.
    ///
    /// This method asynchronously queries the artboard for its default view model name
    /// and instance name using the command queue.
    ///
    /// View models define the data structure and bindings for an artboard. This method
    /// allows clients to discover which view model and instance are associated with
    /// this artboard by default.
    ///
    /// - Parameter file: The file containing the Rive file data.
    /// - Returns: A tuple containing the view model name and instance name.
    /// - Throws: `ArtboardError` if the request fails.
    @MainActor
    func getDefaultViewModelInfo(parent file: File) async throws -> (viewModelName: String, instanceName: String) {
        return try await dependencies.artboardService.getDefaultViewModelInfo(from: artboardHandle, file: file.fileHandle)
    }

    @MainActor
    func setSize(_ size: CGSize, scale: Float = 1) {
        dependencies.artboardService.setSize(of: artboardHandle, size: size, scale: scale)
    }

    @MainActor
    func resetSize() {
        dependencies.artboardService.resetSize(of: artboardHandle)
    }

    /// Sets the audio volume for this artboard.
    ///
    /// Volume is propagated to all nested artboards.
    ///
    /// - Parameter volume: The volume level (0.0 = muted, 1.0 = full volume)
    @MainActor
    public func setVolume(_ volume: Float) {
        dependencies.artboardService.setVolume(of: artboardHandle, volume: volume)
    }

    /// Sets the device pixels per layout point reported to this artboard's layout scripts.
    ///
    /// A Rive view showing this artboard sets this when it first draws and whenever its fit
    /// or screen scale changes. A scale that isn't finite and greater than zero is ignored.
    @MainActor
    public func setDisplayScale(_ scale: Float) {
        guard scale.isFinite, scale > 0 else {
            let logContext = Self.logContext(for: artboardHandle)
            RiveLog.warning(tag: .artboard, "\(logContext) Ignoring display scale \(scale)")
            return
        }
        dependencies.artboardService.setDisplayScale(of: artboardHandle, scale: scale)
    }

    /// Retrieves the current volume of this artboard.
    ///
    /// - Returns: The current volume (0.0 = muted, 1.0 = full volume)
    /// - Throws: `ArtboardError` if the request fails
    @MainActor
    public func volume() async throws -> Float {
        return try await dependencies.artboardService.getVolume(of: artboardHandle)
    }
}

extension Artboard {
    /// Container for all dependencies required by an Artboard instance.
    struct Dependencies: Sendable {
        /// Provides artboard-level services via command queue interactions.
        /// Implements `ArtboardListener` to receive callbacks from the command server.
        let artboardService: ArtboardService
    }
}
