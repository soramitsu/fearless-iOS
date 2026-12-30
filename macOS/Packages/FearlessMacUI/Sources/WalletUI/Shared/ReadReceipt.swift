import AppKit
import CoreGraphics
import SwiftUI

/// What has to hold for a message to count as read by the user.
struct ScreenState: Equatable {
    /// The app is the one the user works with, and is not hidden.
    var appIsActive = true
    /// The Mac's screen is locked: macOS can still report the window as active.
    var screenIsLocked = false
    /// The window is on the screen: not closed, in the Dock, on another space or covered.
    var windowIsVisible = true
    /// The whole message lies inside the window's visible part, or fills it.
    var messageIsShown = true

    var isReadable: Bool { appIsActive && !screenIsLocked && windowIsVisible && messageIsShown }

    @MainActor static func current(of view: NSView) -> ScreenState {
        guard let window = view.window else {
            return ScreenState(appIsActive: false, windowIsVisible: false, messageIsShown: false)
        }
        return ScreenState(
            appIsActive: NSApp?.isActive == true && !NSApp.isHidden,
            screenIsLocked: (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true,
            windowIsVisible: window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible),
            messageIsShown: isShown(view)
        )
    }

    /// Scrolled out of view is not shown. A message larger than its scroll view is once it fills that.
    @MainActor static func isShown(_ view: NSView) -> Bool {
        guard !view.isHiddenOrHasHiddenAncestor, view.bounds.width > 0, view.bounds.height > 0 else { return false }
        // Not every view clips to its bounds, so its visible part can lie beside it.
        let shown = view.visibleRect.intersection(view.bounds).size
        let room = (view.enclosingScrollView?.contentView ?? view.window?.contentView)?.bounds.size ?? view.bounds.size
        return shown.width >= min(view.bounds.width, room.width) - 1 && shown.height >= min(view.bounds.height, room.height) - 1
    }
}

extension View {
    /// Runs `action` once per `id`, as soon as this view can really be read:
    /// on a visible window of the active app, on an unlocked screen. A view that
    /// was only created, scrolled away or shown behind another app does not count.
    func onRead(_ id: some Hashable, perform action: @escaping @MainActor () -> Void) -> some View {
        background(ReadProbe(id: AnyHashable(id), action: action).accessibilityHidden(true))
    }
}

private struct ScreenStateKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (NSView) -> ScreenState = { ScreenState.current(of: $0) }
}

extension EnvironmentValues {
    /// Replaced by tests, whose process never is the active app.
    var screenState: @MainActor @Sendable (NSView) -> ScreenState {
        get { self[ScreenStateKey.self] }
        set { self[ScreenStateKey.self] = newValue }
    }
}

private struct ReadProbe: NSViewRepresentable {
    let id: AnyHashable
    let action: @MainActor () -> Void
    @Environment(\.screenState) private var screenState

    func makeNSView(context _: Context) -> ReadProbeView { ReadProbeView() }

    func updateNSView(_ view: ReadProbeView, context _: Context) {
        view.action = action
        view.screenState = screenState
        view.id = id
    }
}

/// Sits behind a message and has its size and place in the window.
final class ReadProbeView: NSView {
    var action: (@MainActor () -> Void)?
    var screenState: @MainActor (NSView) -> ScreenState = { ScreenState.current(of: $0) }
    var id: AnyHashable? { didSet { watch() } }

    private var read: AnyHashable?
    private var watching: Task<Void, Never>?

    override func hitTest(_: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watch()
    }

    /// Looks again until the message was read. Scrolling, another app in front, the
    /// Dock, spaces and the locked screen have no common event, and a missed one
    /// would leave the message unread for good.
    private func watch() {
        guard watching == nil, isUnread else { return }
        watching = Task { [weak self] in
            // The first look comes after the layout pass that shows the message.
            await Task.yield()
            while self?.look() == false {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
            }
            self?.watching = nil
        }
    }

    private var isUnread: Bool { id != nil && id != read && window != nil }

    /// True when there is nothing more to wait for.
    private func look() -> Bool {
        guard isUnread else { return true }
        guard screenState(self).isReadable else { return false }
        read = id
        action?()
        return true
    }
}
