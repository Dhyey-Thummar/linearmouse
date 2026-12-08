// MIT License
// Copyright (c) 2026 LinearMouse contributors

import AppKit
import Defaults
import os.log

@MainActor
final class TrackpadMiddleClickManager {
    static let shared = TrackpadMiddleClickManager()

    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier!, category: "TrackpadMiddleClick")
    private let maximumMovement: CGFloat = 0.025
    private let maximumDuration: TimeInterval = 0.35
    private let clickCooldown: TimeInterval = 0.45

    private var bridge: TrackpadMiddleClickBridge?
    private var threeFingerActive = false
    private var gestureCancelled = false
    private var startPoint: CGPoint?
    private var startTime: TimeInterval?
    private var lastClickTime: TimeInterval = 0

    func startIfEnabled() {
        guard Defaults[.trackpadMiddleClickEnabled], bridge == nil else {
            return
        }

        let bridge = TrackpadMiddleClickBridge()
        let callback: @Sendable (Int32, Float, Float) -> Void = { [weak self] count, x, y in
            Task { @MainActor [weak self] in
                self?.handleFrame(Int(count), point: CGPoint(x: CGFloat(x), y: CGFloat(y)))
            }
        }

        guard bridge.start(callback: callback) else {
            os_log("Could not start the built-in trackpad middle-click listener", log: Self.log, type: .error)
            return
        }
        self.bridge = bridge
    }

    func stop() {
        bridge?.stop()
        bridge = nil
        resetGesture()
    }

    private func handleFrame(_ count: Int, point: CGPoint) {
        guard bridge != nil else {
            return
        }

        if count == 3 {
            if !threeFingerActive {
                threeFingerActive = true
                startPoint = point
                startTime = ProcessInfo.processInfo.systemUptime
            }

            if let startPoint,
               hypot(point.x - startPoint.x, point.y - startPoint.y) > maximumMovement {
                gestureCancelled = true
            }
            if let startTime,
               ProcessInfo.processInfo.systemUptime - startTime > maximumDuration {
                gestureCancelled = true
            }
            return
        }

        guard count == 0 else {
            // A normal tap may lift one finger at a time (3 -> 2 -> 1 -> 0).
            // Keep tracking that release sequence; movement and duration checks
            // above distinguish a tap from a three-finger swipe.
            if threeFingerActive && count > 3 {
                gestureCancelled = true
            }
            return
        }

        if threeFingerActive, !gestureCancelled {
            let now = ProcessInfo.processInfo.systemUptime
            let duration = now - (startTime ?? now)
            if duration <= maximumDuration, now - lastClickTime >= clickCooldown {
                lastClickTime = now
                postMiddleClick()
            }
        }
        resetGesture()
    }

    private func resetGesture() {
        threeFingerActive = false
        gestureCancelled = false
        startPoint = nil
        startTime = nil
    }

    private func postMiddleClick() {
        let location = NSEvent.mouseLocation
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = CGPoint(x: location.x, y: primaryScreenHeight - location.y)
        guard
            let down = CGEvent(
                mouseEventSource: nil,
                mouseType: .otherMouseDown,
                mouseCursorPosition: point,
                mouseButton: .center
            ),
            let up = CGEvent(
                mouseEventSource: nil,
                mouseType: .otherMouseUp,
                mouseCursorPosition: point,
                mouseButton: .center
            )
        else {
            return
        }

        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }
}
