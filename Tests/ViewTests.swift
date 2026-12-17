//
//  ViewTests.swift
//  RiveRuntimeTests
//
//  Created by David Skuza on 6/20/25.
//  Copyright © 2025 Rive. All rights reserved.
//

import XCTest
@testable import RiveRuntime

import UIKit

#if !RIVE_MAC_CATALYST // iOS tests run, Catalyst tests seem to require a running app to create a window
class ViewTests: XCTestCase {
    
    // MARK: - Window Tests

    func testIsOnscreen_WhenViewHasNoWindow_ReturnsFalse() {
        let view = UIView(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        XCTAssertFalse(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenWindowIsHidden_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        let view = UIView()
        window.addSubview(view)
        window.isHidden = true
        
        XCTAssertFalse(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenWindowHasEmptyBounds_ReturnsFalse() {
        let window = UIWindow(frame: CGRect.zero)
        window.isHidden = false
        let view = UIView(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.addSubview(view)

        XCTAssertFalse(view.isOnscreen())
    }

    func testIsOnscreen_WhenWindowIsVisible_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        let view = UIView(frame: window.bounds)
        window.addSubview(view)
        window.isHidden = false
        
        XCTAssertTrue(view.isOnscreen())
    }
    
    // MARK: - View Visibility Tests
    
    func testIsOnscreen_WhenViewIsHidden_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let view = UIView(frame: window.bounds)
        window.addSubview(view)
        view.isHidden = true
        
        XCTAssertFalse(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenViewHasEmptyBounds_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let view = UIView(frame: window.bounds)
        window.addSubview(view)
        view.frame = CGRect.zero
        
        XCTAssertFalse(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenViewHasZeroAlpha_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let view = UIView(frame: window.bounds)
        window.addSubview(view)
        view.alpha = 0
        
        XCTAssertFalse(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenViewIsVisible_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let view = UIView(frame: window.bounds)
        window.addSubview(view)
        view.isHidden = false
        view.alpha = 1.0
        
        XCTAssertTrue(view.isOnscreen())
    }
    
    // MARK: - Superview Visibility Tests
    
    func testIsOnscreen_WhenSuperviewIsHidden_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let superview = UIView(frame: window.bounds)
        let view = UIView(frame: superview.bounds)
        window.addSubview(superview)
        superview.addSubview(view)
        superview.isHidden = true
        
        XCTAssertFalse(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenSuperviewHasEmptyBoundsAndClips_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let superview = UIView(frame: window.bounds)
        let view = UIView(frame: superview.bounds)
        window.addSubview(superview)
        superview.addSubview(view)
        superview.clipsToBounds = true
        superview.frame = CGRect.zero

        XCTAssertFalse(view.isOnscreen())
    }

    func testIsOnscreen_WhenSuperviewHasEmptyBoundsAndDoesNotClip_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = false
        window.isHidden = false
        let superview = UIView(frame: window.bounds)
        let view = UIView(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.addSubview(superview)
        superview.addSubview(view)
        superview.clipsToBounds = false
        superview.frame = CGRect.zero

        XCTAssertTrue(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenSuperviewHasZeroAlpha_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let superview = UIView(frame: window.bounds)
        let view = UIView(frame: superview.bounds)
        window.addSubview(superview)
        superview.addSubview(view)
        superview.alpha = 0
        
        XCTAssertFalse(view.isOnscreen())
    }

    // MARK: - ScrollView Tests

    func testIsOnscreen_WhenInScrollViewAndContentOutsideVisibleArea_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let topView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let bottomView = UIView(frame: CGRect(x: 0, y: 10, width: 10, height: 10))

        window.addSubview(scrollView)
        scrollView.addSubview(topView)
        scrollView.addSubview(bottomView)
        scrollView.contentSize = CGSize(width: 10, height: 20)
        scrollView.contentOffset = .zero

        XCTAssertFalse(bottomView.isOnscreen())
    }

    func testIsOnscreen_WhenInScrollViewAndContentInsideVisibleArea_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.isHidden = false
        window.clipsToBounds = false
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let contentView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let view = UIView(frame: CGRect(x: 0, y: 1, width: 10, height: 10))

        window.addSubview(scrollView)
        scrollView.addSubview(contentView)
        contentView.addSubview(view)
        scrollView.contentSize = CGSize(width: 10, height: 10)
        scrollView.contentOffset = CGPoint.zero

        XCTAssertTrue(view.isOnscreen())
    }

    func testIsOnscreen_WhenInScrollViewAndScrolledToShowContent_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let topView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let bottomView = UIView(frame: CGRect(x: 0, y: 10, width: 10, height: 10))

        window.addSubview(scrollView)
        scrollView.addSubview(topView)
        scrollView.addSubview(bottomView)
        scrollView.contentSize = CGSize(width: 10, height: 20)
        scrollView.contentOffset = CGPoint(x: 0, y: 15)

        XCTAssertTrue(bottomView.isOnscreen())
    }

    // MARK: - Clipping and Bounds Tests
    
    func testIsOnscreen_WhenSuperviewClipsToBoundsAndViewOutsideBounds_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let superview = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let view = UIView(frame: CGRect(x: 20, y: 20, width: 10, height: 10))
        window.addSubview(superview)
        superview.addSubview(view)
        superview.clipsToBounds = true
        
        XCTAssertFalse(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenSuperviewClipsToBoundsAndViewInsideBounds_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let superview = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let view = UIView(frame: CGRect(x: 1, y: 1, width: 10, height: 10))
        window.addSubview(superview)
        superview.addSubview(view)
        superview.clipsToBounds = true
        
        XCTAssertTrue(view.isOnscreen())
    }
    
    func testIsOnscreen_WhenSuperviewDoesNotClipToBoundsAndViewOutsideWindow_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = false
        window.isHidden = false
        let superview = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let view = UIView(frame: CGRect(x: 20, y: 20, width: 10, height: 10))
        window.addSubview(superview)
        superview.addSubview(view)
        superview.clipsToBounds = false

        XCTAssertFalse(view.isOnscreen())
    }

    func testIsOnscreen_WhenSuperviewDoesNotClipToBoundsAndViewInsideWindow_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = false
        window.isHidden = false
        let superview = UIView(frame: CGRect(x: 0, y: 0, width: 5, height: 5))
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 5, height: 5))
        window.addSubview(superview)
        superview.addSubview(view)
        superview.clipsToBounds = false

        XCTAssertTrue(view.isOnscreen())
    }
    
    // MARK: - Complex Hierarchy Tests
    
    func testIsOnscreen_WithComplexViewHierarchy_AllVisible_ReturnsTrue() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let container1 = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let container2 = UIView(frame: CGRect(x: 1, y: 1, width: 10, height: 10))
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let contentView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let view = UIView(frame: CGRect(x: 2, y: 2, width: 10, height: 10))
        
        window.addSubview(container1)
        container1.addSubview(container2)
        container2.addSubview(scrollView)
        scrollView.addSubview(contentView)
        contentView.addSubview(view)
        
        scrollView.contentSize = CGSize(width: 10, height: 10)
        scrollView.contentOffset = CGPoint.zero
        
        XCTAssertTrue(view.isOnscreen())
    }
    
    func testIsOnscreen_WithComplexViewHierarchy_OneHiddenInChain_ReturnsFalse() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10)))
        window.clipsToBounds = true
        window.isHidden = false
        let container1 = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let container2 = UIView(frame: CGRect(x: 1, y: 1, width: 10, height: 10))
        let view = UIView(frame: CGRect(x: 2, y: 2, width: 10, height: 10))
        
        window.addSubview(container1)
        container1.addSubview(container2)
        container2.addSubview(view)
        container1.isHidden = true
        
        XCTAssertFalse(view.isOnscreen())
    }

    // MARK: - Resize Tests

    @MainActor
    func testDraw_WhenSettledContainFitResizedThroughBounds_RedrawsAtNewDrawableSize() throws {
        try assertRedrawsAfterBoundsResize(fit: .contain)
    }

    @MainActor
    func testDraw_WhenSettledLayoutFitResizedThroughBounds_RedrawsAtNewDrawableSize() throws {
        try assertRedrawsAfterBoundsResize(fit: .layout)
    }

    @MainActor
    func testDraw_WhenSettledViewResizedThroughBoundsWhileHidden_RedrawsAtNewDrawableSize() throws {
        let (viewModel, view, window) = try makeSettledPortraitView(fit: .contain)
        defer { withExtendedLifetime(viewModel) {} }

        view.isHidden = true
        resizeToLandscape(view, in: window)
        view.draw(view.bounds)

        XCTAssertEqual(view.drawCount, 2)
        XCTAssertEqual(view.lastDrawnSize, view.drawableSize)
    }

    @MainActor
    private func assertRedrawsAfterBoundsResize(fit: RiveFit) throws {
        let (viewModel, view, window) = try makeSettledPortraitView(fit: fit)
        defer { withExtendedLifetime(viewModel) {} }

        resizeToLandscape(view, in: window)
        view.draw(view.bounds)
        XCTAssertEqual(view.drawCount, 2)
        XCTAssertEqual(view.lastDrawnSize, view.drawableSize)

        view.draw(view.bounds)
        XCTAssertEqual(view.drawCount, 2, "A draw at an unchanged size should be skipped")
    }

    /// Returns a portrait view in a window that has drawn once and settled.
    @MainActor
    private func makeSettledPortraitView(fit: RiveFit) throws -> (RiveViewModel, DrawCountingRiveView, UIWindow) {
        let file = try RiveFile(testfileName: "layout_test")
        let viewModel = RiveViewModel(RiveModel(riveFile: file), fit: fit, autoPlay: false)
        let view = DrawCountingRiveView()
        viewModel.setView(view)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 1180))
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        window.layoutIfNeeded()
        view.draw(view.bounds)
        XCTAssertEqual(view.drawCount, 1)
        return (viewModel, view, window)
    }

    /// Resizes through `bounds` and `center`, as Auto Layout does, rather than `frame`.
    @MainActor
    private func resizeToLandscape(_ view: RiveView, in window: UIWindow) {
        let landscape = CGSize(width: 1180, height: 820)
        window.frame = CGRect(origin: .zero, size: landscape)
        view.bounds = CGRect(origin: .zero, size: landscape)
        view.center = CGPoint(x: landscape.width / 2, y: landscape.height / 2)
        window.layoutIfNeeded()
    }
}

private final class DrawCountingRiveView: RiveView {
    private(set) var drawCount = 0
    private(set) var lastDrawnSize: CGSize = .zero

    override func drawRive(_ rect: CGRect, size: CGSize) {
        super.drawRive(rect, size: size)
        drawCount += 1
        lastDrawnSize = size
    }
}
#endif
