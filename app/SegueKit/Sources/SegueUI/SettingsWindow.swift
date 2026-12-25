import AppKit
import SegueCore
import SwiftUI

/// What the settings window shows. The app fills it in from its
/// settings and services, and hears about changes through the callbacks.
@Observable
public final class SettingsModel {
    /// One hotkey: its `defaults` key, label, text ("" is off) and a problem to show.
    public struct KeyRow: Identifiable, Equatable {
        public var id: String
        public var label: String
        public var text: String
        public var problem: String?

        public init(id: String, label: String, text: String, problem: String? = nil) {
            self.id = id
            self.label = label
            self.text = text
            self.problem = problem
        }
    }

    /// One workspace number, 1–9: its apps, or empty when the number is free.
    public struct WorkspaceRow: Identifiable, Equatable {
        public var number: Int
        public var apps: [String]
        /// The displays it has a layout for, by name.
        public var displays: [String]
        public var id: Int { number }

        public init(number: Int, apps: [String], displays: [String] = []) {
            self.number = number
            self.apps = apps
            self.displays = displays
        }
    }

    /// The window's panes, in the sidebar's order: one per feature, each with its own keys.
    public enum Tab: Hashable, Sendable, CaseIterable {
        case general, switcher, launcher, windows, stash, workspaces, about

        var title: String {
            switch self {
            case .general: L("General")
            case .switcher: L("Switcher")
            case .launcher: L("Launcher")
            case .windows: L("Windows")
            case .stash: L("Drawers")
            case .workspaces: L("Workspaces")
            case .about: L("About")
            }
        }

        /// Outlined, in the text's color. About draws its own; see SidebarIcon.
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .switcher: "rectangle.on.rectangle"
            case .launcher: "magnifyingglass"
            case .windows: "rectangle.split.2x1"
            case .stash: "sidebar.right"
            case .workspaces: "square.grid.2x2"
            case .about: "info.circle"
            }
        }
    }

    /// One group of hotkeys and the pane it shows on.
    public struct KeyGroup: Equatable {
        public var tab: Tab
        public var title: String
        public var rows: [KeyRow]

        public init(tab: Tab, title: String, rows: [KeyRow]) {
            self.tab = tab
            self.title = title
            self.rows = rows
        }
    }

    /// The first-run tour, as Settings › General shows it.
    public enum TourState: Equatable, Sendable {
        case notRunning
        /// On a card, by its title; nil on the last card. `canSkip`: Skip Step does something.
        case running(step: String?, canSkip: Bool)
        /// Closed part way (✕, Later, a quit or a restart), by the card it's on: Take the Tour
        /// picks up there.
        case paused(step: String)
    }

    /// What the tour controls in Settings › General do; the panel's buttons, for the keyboard.
    public enum TourCommand: Sendable { case start, skipStep, end }

    /// The pane showing. Set it to open a pane without history; `go(to:)` keeps history.
    public var tab = Tab.general
    /// Panes visited before this one, the last most recent, and those gone back from.
    public private(set) var backHistory: [Tab] = []
    public private(set) var forwardHistory: [Tab] = []

    /// Shows `tab`, so Back returns to the pane before.
    public func go(to tab: Tab) {
        guard tab != self.tab else { return }
        backHistory.append(self.tab)
        forwardHistory.removeAll()
        self.tab = tab
    }

    public func goBack() {
        guard let previous = backHistory.popLast() else { return }
        forwardHistory.append(tab)
        tab = previous
    }

    public func goForward() {
        guard let next = forwardHistory.popLast() else { return }
        backHistory.append(tab)
        tab = next
    }

    /// The window opened: history starts over.
    public func clearHistory() {
        backHistory.removeAll()
        forwardHistory.removeAll()
    }
    public var launchAtLogin = false
    public var showsMenuBarIcon = true
    public var language = AppLanguage.system
    /// The language Segue started with: a different choice shows once Segue reopens.
    public var startedLanguage = AppLanguage.system
    public var showDelayMs = 100.0
    public var showsMinimizedWindows = true
    /// After the focused window closes and leaves its app with none, focus the window in front.
    public var focusesBehindOnClose = true
    public var searchesBrowserTabs = true
    /// Running browsers macOS hasn't asked about yet, by name: their tabs wait for Allow….
    public var browsersAwaitingConsent: [String] = []
    public var largePreview = false
    public var previewSize = SwitcherModel.PreviewSize.large
    public var moveWithModifiers = false
    public var moveModifiers: Set<HotkeySpec.Modifier> = [.control, .option]
    public var resizeModifiers: Set<HotkeySpec.Modifier> = [.control, .option, .shift]
    public var moveProblem: String?
    public var keyGroups: [KeyGroup] = []
    /// The key group the ⇧ with a snap key switch shows under.
    public var snapGroup = ""
    /// ⇧ with a snap key also opens snap assist beside the window.
    public var shiftSnapFills = true
    /// The ⇧ keys another app has taken.
    public var shiftSnapProblem: String?
    /// The four keys that move during a hold, left, down, up, right ("hjkl"); "" is off.
    public var navigationKeys = NavigationKeyDraft(NavigationKeys.vim.text)
    public var workspaces: [WorkspaceRow] = []
    public var tour = TourState.notRunning
    /// Window previews (Screen Recording) are on.
    public var previewsOn = true
    /// Segue's version, such as "0.1.0 (1)".
    public var version = SegueVersion.string
    /// Whether the Sparkle updater is running (false under `--no-input`).
    public var updaterAvailable = true
    /// Updates are checked once a day.
    public var checksForUpdates = true
    /// An update found while Segue was in use, by version, not yet looked at.
    public var updateWaiting: String?
    /// The hotkey row currently recording a new shortcut; nil when none is. Lifted onto the
    /// model so only one field can record at a time and closing Settings always ends recording.
    public var recordingKeyID: String? {
        didSet {
            let was = oldValue != nil, now = recordingKeyID != nil
            if was != now { onRecording?(now) }
        }
    }

    /// Take the Tour, Skip Step or End Tour was clicked.
    @ObservationIgnored public var onTour: ((TourCommand) -> Void)?
    /// A setting on the General or Move tab changed.
    @ObservationIgnored public var onChange: (() -> Void)?
    /// A hotkey was recorded or cleared: its `defaults` key and new text.
    @ObservationIgnored public var onKey: ((_ id: String, _ text: String) -> Void)?
    /// Recording a hotkey started or ended: Segue's own keys are off meanwhile, so the keys
    /// reach the field.
    @ObservationIgnored public var onRecording: ((Bool) -> Void)?
    /// A workspace was dropped on another number.
    @ObservationIgnored public var onReorder: ((_ from: Int, _ to: Int) -> Void)?
    /// Forget Launcher History was clicked.
    @ObservationIgnored public var onForgetHistory: (() -> Void)?
    /// Allow… was clicked: macOS asks about each browser waiting.
    @ObservationIgnored public var onAllowBrowsers: (() -> Void)?
    /// Reopen Segue was clicked, to show the language chosen.
    @ObservationIgnored public var onReopen: (() -> Void)?
    /// Window previews' Turn On… was clicked.
    @ObservationIgnored public var onTurnOnPreviews: (() -> Void)?
    /// Delete was confirmed for a workspace.
    @ObservationIgnored public var onDeleteWorkspace: ((Int) -> Void)?
    /// Check Now, or Update…, was clicked.
    @ObservationIgnored public var onCheckForUpdates: (() -> Void)?

    public init() {}

    /// The pane to open to change a key: the one with `id` when given, else the first with a
    /// key that has a problem (a menu warning leads there), else Windows, which has most keys.
    public func tab(forKey id: String? = nil) -> Tab {
        if let id, let group = keyGroups.first(where: { $0.rows.contains { $0.id == id } }) { return group.tab }
        if let group = keyGroups.first(where: { $0.rows.contains { $0.problem != nil } }) { return group.tab }
        return .windows
    }

    /// A binding that reports the change.
    func binding<T>(_ keyPath: ReferenceWritableKeyPath<SettingsModel, T>) -> Binding<T> {
        Binding(get: { self[keyPath: keyPath] }, set: {
            self[keyPath: keyPath] = $0
            self.onChange?()
        })
    }
}

/// The settings window: a sidebar of panes, one per feature.
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    public let model: SettingsModel
    static let size = NSSize(width: 720, height: 540)

    public init(model: SettingsModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = L("Segue Settings")
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        let hosting = NSHostingController(rootView: SettingsView(model: model))
        // The pane's title and Back and Forward go in the window's toolbar.
        hosting.sceneBridgingOptions = [.toolbars, .title]
        // The window keeps its own size; SwiftUI doesn't resize it after it's placed.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(Self.size)
    }

    public func present() {
        // Each time it opens, in the middle of the display the pointer is on. `center()` puts a
        // window above the middle, and was called only once, when the window was made.
        if !window.isVisible {
            centerOnPointerScreen()
            model.clearHistory()
        }
        // Segue has no Dock icon, and macOS may decline a polite activate (it did when Settings…
        // was chosen while another app was in front): come forward regardless, so the window
        // shows on top and gets the keyboard.
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    private func centerOnPointerScreen() {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
            ?? NSScreen.main ?? NSScreen.screens.first
        else { return window.center() }
        window.setFrame(Self.centered(window.frame.size, in: screen.visibleFrame), display: false)
    }

    /// A frame of `size` in the middle of `visible`, kept inside it.
    static func centered(_ size: NSSize, in visible: NSRect) -> NSRect {
        let x = max(visible.minX, visible.midX - size.width / 2)
        let y = min(visible.maxY - size.height, visible.midY - size.height / 2)
        return NSRect(x: x.rounded(), y: max(visible.minY, y).rounded(), width: size.width, height: size.height)
    }

    public var isVisible: Bool { window.isVisible }

    public func windowWillClose(_ notification: Notification) {
        model.recordingKeyID = nil
    }

    /// The window's content on `tab`, drawn offscreen without showing it (`--render-settings`).
    public func renderImage(tab: SettingsModel.Tab, appearance: NSAppearance?) -> CGImage? {
        model.tab = tab
        window.appearance = appearance
        guard let content = window.contentView else { return nil }
        // SwiftUI applies the tab on the next turn of the run loop.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        content.layoutSubtreeIfNeeded()
        // The sidebar is drawn on its own layer, which this leaves out.
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return nil }
        content.cacheDisplay(in: content.bounds, to: rep)
        return rep.cgImage
    }

    /// Closes the window, as its close button does.
    public func close() {
        window.close()
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        NavigationSplitView {
            // Selection is drawn here, a gray rounded row, rather than by List, whose selected row
            // and icons take the accent color.
            List(SettingsModel.Tab.allCases, id: \.self) { tab in
                Button { model.go(to: tab) } label: {
                    Label {
                        Text(tab.title).foregroundStyle(Color(nsColor: .textColor))
                    } icon: {
                        SidebarIcon(tab: tab)
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(model.tab == tab ? Color.primary.opacity(0.08) : .clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
                .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
            .frame(minWidth: 200)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle(model.tab.title)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        ControlGroup {
                            Button(L("Back"), systemImage: "chevron.left") { model.goBack() }
                                .disabled(model.backHistory.isEmpty)
                                .keyboardShortcut("[", modifiers: .command)
                            Button(L("Forward"), systemImage: "chevron.right") { model.goForward() }
                                .disabled(model.forwardHistory.isEmpty)
                                .keyboardShortcut("]", modifiers: .command)
                        }
                        .controlGroupStyle(.navigation)
                    }
                }
        }
        // Fill the window rather than taking its fixed size: the title bar's safe area sits inside
        // that size, so a full-height frame ran past the bottom and cut off each pane's last row.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.tab) {
            // A key being recorded stops when its pane goes.
            model.recordingKeyID = nil
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.tab {
        case .general: general
        case .switcher: switcher
        case .launcher: launcher
        case .windows: windows
        case .stash: stash
        case .workspaces: workspaces
        case .about: AboutView(version: model.version)
        }
    }

    private var general: some View {
        Form {
            Section {
                Toggle(L("Launch at Login"), isOn: model.binding(\.launchAtLogin))
                Toggle(isOn: model.binding(\.showsMenuBarIcon)) {
                    Text(L("Show in menu bar"))
                    if !model.showsMenuBarIcon {
                        Text(L("In the launcher, search for “Segue” or press ⌘, to open Settings."))
                    }
                }
                Picker(L("Language"), selection: model.binding(\.language)) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if model.language != model.startedLanguage {
                    LabeledContent(L("Segue shows the new language after it reopens.")) {
                        Button(L("Reopen Segue")) { model.onReopen?() }
                    }
                }
            }
            Section(L("Getting started")) {
                switch model.tour {
                case .notRunning:
                    LabeledContent {
                        Button(L("Take the Tour")) { model.onTour?(.start) }
                    } label: {
                        Text(L("Segue basics"))
                        Text(L("Practice switching and snapping with your own windows."))
                    }
                case .running(let step, let canSkip):
                    LabeledContent {
                        HStack {
                            if canSkip { Button(L("Skip Step")) { model.onTour?(.skipStep) } }
                            Button(step == nil ? L("Done") : L("End Tour")) { model.onTour?(.end) }
                        }
                    } label: {
                        Text(step.map { L("Tour: \($0)") } ?? L("Tour finished"))
                        Text(L("The tour's panel is in the middle of the screen; these do what its buttons do."))
                    }
                case .paused(let step):
                    LabeledContent {
                        HStack {
                            Button(L("End Tour")) { model.onTour?(.end) }
                            Button(L("Continue Tour")) { model.onTour?(.start) }
                        }
                    } label: {
                        Text(L("Tour paused: \(step)"))
                        Text(L("It picks up where you left off."))
                    }
                }
            }
            if model.updaterAvailable {
                Section(L("Updates")) {
                    LabeledContent {
                        if let version = model.updateWaiting {
                            Button(L("Update to \(version)…")) { model.onCheckForUpdates?() }
                        } else {
                            Button(L("Check Now")) { model.onCheckForUpdates?() }
                        }
                    } label: {
                        Text(L("Segue \(model.version)"))
                        if let version = model.updateWaiting {
                            Text(L("Segue \(version) is ready to install."))
                        }
                    }
                    Toggle(L("Check for updates automatically"), isOn: model.binding(\.checksForUpdates))
                }
            }
            Section {
                LabeledContent {
                    Button(L("Quit")) { NSApp.terminate(nil) }
                        .keyboardShortcut("q", modifiers: .command)
                } label: {
                    Text(L("Quit Segue"))
                    Text(L("⌘ Tab is macOS's own until you open Segue again. Windows in drawers come back on screen, and return to their drawers when Segue starts."))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var switcher: some View {
        Form {
            Section(L("Display")) {
                // Window previews' home: the switcher's note and the menu lead here.
                LabeledContent {
                    if model.previewsOn {
                        Label(L("On"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Button(L("Turn On…")) { model.onTurnOnPreviews?() }
                    }
                } label: {
                    Text(L("Window previews"))
                    Text(model.previewsOn
                         ? L("Pictures of your windows in ⌘ Tab and ⌥ Tab. They stay in memory, never on disk.")
                         : L("Pictures of your windows in ⌘ Tab and ⌥ Tab, instead of app icons. Needs Screen Recording; Segue restarts once."))
                }
                LabeledContent {
                    HStack {
                        Slider(value: model.binding(\.showDelayMs), in: 0...250, step: 10)
                        Text(L("\(Int(model.showDelayMs)) ms")).monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                } label: {
                    Text(L("Switcher delay"))
                    Text(L("A shorter press switches without showing the switcher."))
                }
            }
            Section(L("Switching")) {
                Toggle(L("Include minimized windows in ⌘ Tab"), isOn: model.binding(\.showsMinimizedWindows))
                Picker(selection: previewChoice) {
                    Text(L("Cards only")).tag(SwitcherModel.PreviewSize?.none)
                    Divider()
                    ForEach(SwitcherModel.PreviewSize.allCases, id: \.self) { size in
                        Text(size.settingsTitle).tag(Optional(size))
                    }
                } label: {
                    Text(L("Workspace preview in ⌥ Tab"))
                    Text(L("Choose a size to show the selected layout above the cards."))
                }
            }
            Section {
                HStack(spacing: 16) {
                    navigationField(0, "←", L("Left"))
                    navigationField(1, "↓", L("Down"))
                    navigationField(2, "↑", L("Up"))
                    navigationField(3, "→", L("Right"))
                }
                if let problem = model.navigationKeys.problem {
                    Text(problem).foregroundStyle(.red)
                }
            } header: {
                Text(L("Navigation keys"))
            } footer: {
                Text(L("Use these keys in place of the arrows. Clear all four to use only the arrows."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func navigationField(_ index: Int, _ arrow: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text("\(arrow) \(label)")
            TextField(text: model.binding(\.navigationKeys[index])) { Text(label) }
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .accessibilityLabel(label)
                .multilineTextAlignment(.center)
                .font(.body.monospaced())
        }
        .frame(maxWidth: .infinity)
    }

    private var launcher: some View {
        Form {
            keySections(.launcher)
            Section {
                Toggle(isOn: model.binding(\.searchesBrowserTabs)) {
                    Text(L("Search browser tabs"))
                    Text(L("Search open tabs in Safari and Chrome-based browsers you allow. Segue reads tabs when you open the launcher and keeps them in memory only."))
                }
                if model.searchesBrowserTabs && !model.browsersAwaitingConsent.isEmpty {
                    LabeledContent {
                        Button(L("Allow…")) { model.onAllowBrowsers?() }
                    } label: {
                        Text(L("\(localizedList(model.browsersAwaitingConsent)) not allowed yet"))
                        Text(L("macOS asks for permission once per browser. You can grant access here without interrupting a search."))
                    }
                }
                LabeledContent {
                    Button(L("Clear History…")) { confirmingForget = true }
                        .confirmationDialog(L("Clear launcher history?"), isPresented: $confirmingForget) {
                            Button(L("Clear History"), role: .destructive) { model.onForgetHistory?() }
                        } message: {
                            Text(L("Suggestions start over, and ranking no longer favors the apps you use most. This can't be undone."))
                        }
                } label: {
                    Text(L("Launcher history"))
                    Text(L("Frequently used apps rank higher in search results. Only app IDs, usage counts and last-used dates are stored on this Mac."))
                }
            }
        }
        .formStyle(.grouped)
    }

    @State private var confirmingForget = false

    /// The workspace preview as one choice: cards only (nil), or the large preview at a size.
    private var previewChoice: Binding<SwitcherModel.PreviewSize?> {
        Binding(get: { model.largePreview ? model.previewSize : nil }, set: { choice in
            model.largePreview = choice != nil
            if let choice { model.previewSize = choice }
            model.onChange?()
        })
    }

    @ViewBuilder private func keySections(_ tab: SettingsModel.Tab) -> some View {
        ForEach(model.keyGroups.filter { $0.tab == tab }, id: \.title) { group in
            Section {
                ForEach(group.rows) { row in
                    LabeledContent(row.label) {
                        VStack(alignment: .trailing, spacing: 2) {
                            HotkeyField(id: row.id, text: row.text, recordingID: $model.recordingKeyID,
                                        onSet: { model.onKey?(row.id, $0) })
                            if model.recordingKeyID == row.id {
                                Text(L("Esc to cancel, Delete to turn off"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let problem = row.problem {
                                Text(problem).font(.caption).foregroundStyle(.red)
                            }
                        }
                    }
                }
                if group.title == model.snapGroup { snapFill }
            } header: {
                VStack(alignment: .leading, spacing: 12) {
                    if tab == .stash {
                        Text(L("Each edge of the screen has a drawer for one window. Press a shortcut to put the front window in that drawer. Press it again to show or hide the window. Switching to another app hides it automatically."))
                            .font(.body.weight(.regular))
                            .foregroundStyle(.primary)
                            .textCase(nil)
                    }
                    Text(group.title)
                }
            } footer: {
                if tab == .stash {
                    Text(L("The launcher lists the windows in your drawers."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The ⇧ with a snap key switch, under the snap keys.
    private var snapFill: some View {
        Toggle(isOn: model.binding(\.shiftSnapFills)) {
            Text(L("Choose the next window after snapping"))
            Text(L("Hold ⇧ while snapping to choose a window for the remaining space. This doesn’t apply to Fill the Screen."))
            if let problem = model.shiftSnapProblem {
                Text(problem).foregroundStyle(.red)
            }
        }
    }

    private var windows: some View {
        Form {
            keySections(.windows)
            Section {
                Toggle(isOn: model.binding(\.moveWithModifiers)) {
                    Text(L("Move and resize windows with a modifier"))
                    Text(L("Hold the move modifiers and move the pointer to move the window under it, no click. Let go at the left or right edge of the screen to snap it to that half. Hold the resize modifiers to resize it from the nearest corner."))
                }
                LabeledContent(L("Move")) { ModifierPicker(selection: model.binding(\.moveModifiers)) }
                    .disabled(!model.moveWithModifiers)
                LabeledContent(L("Resize")) { ModifierPicker(selection: model.binding(\.resizeModifiers)) }
                    .disabled(!model.moveWithModifiers)
                if let problem = model.moveProblem {
                    Text(problem).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text(L("With the pointer"))
            }
            Section(L("After closing a window")) {
                Toggle(isOn: model.binding(\.focusesBehindOnClose)) {
                    Text(L("Focus the window behind after closing"))
                    Text(L("When closing a window leaves its app with none, the window in front gets the keyboard, instead of the app with nothing open."))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var stash: some View {
        Form {
            keySections(.stash)
        }
        .formStyle(.grouped)
    }

    private var workspaces: some View {
        Form {
            Section {
                ForEach(model.workspaces) { row in
                    WorkspaceRowView(row: row, onDrop: { model.onReorder?($0, row.number) },
                                     onDelete: { model.onDeleteWorkspace?(row.number) })
                }
            } footer: {
                Text(L("Drag workspaces to rearrange them. Deleting a workspace leaves its windows open."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// A pane's icon in the sidebar: an outlined symbol in black (white in Dark Mode), rather than the
/// accent color the sidebar would tint it with.
struct SidebarIcon: View {
    var tab: SettingsModel.Tab

    var body: some View {
        glyph
            .foregroundStyle(Color(nsColor: .textColor))
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        if tab == .about {
            // The "info" symbols' i has a slab foot; a rounded i in a circle reads cleaner.
            ZStack {
                Circle().strokeBorder(lineWidth: 1.2)
                Text(verbatim: "i").font(.system(size: 10, weight: .semibold, design: .rounded))
            }
            .frame(width: 15, height: 15)
        } else {
            Image(systemName: tab.symbol).font(.system(size: 13))
        }
    }
}

/// A modifier set as four toggles in the usual order.
struct ModifierPicker: View {
    @Binding var selection: Set<HotkeySpec.Modifier>

    private static let choices: [(modifier: HotkeySpec.Modifier, symbol: String, name: String)] = [
        (.control, "⌃", L("Control")),
        (.option, "⌥", L("Option")),
        (.shift, "⇧", L("Shift")),
        (.command, "⌘", L("Command")),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.choices, id: \.modifier) { choice in
                Toggle(isOn: Binding(
                    get: { selection.contains(choice.modifier) },
                    set: { on in if on { selection.insert(choice.modifier) } else { selection.remove(choice.modifier) } }
                )) {
                    Text(verbatim: choice.symbol)
                }
                .toggleStyle(.button)
                .accessibilityLabel(choice.name)
            }
        }
    }
}

/// A hotkey shown as symbols; clicking it records the next combination pressed.
struct HotkeyField: View {
    var id: String
    var text: String
    @Binding var recordingID: String?
    var onSet: (String) -> Void
    @State private var monitor: Any?
    @State private var refused = false

    private var recording: Bool { recordingID == id }

    private var display: String {
        if recording { return refused ? L("Needs a modifier…") : L("Press keys…") }
        if text.isEmpty { return L("Off") }
        return HotkeySpec.parse(text)?.description ?? L("“\(text)” isn't valid")
    }

    var body: some View {
        Button(action: { recordingID = recording ? nil : id }) {
            Text(display).frame(minWidth: 150)
        }
        .onChange(of: recording) { _, active in
            if active { startMonitor() } else { stopMonitor() }
        }
        .onDisappear {
            stopMonitor()
            if recordingID == id { recordingID = nil }
        }
    }

    private func startMonitor() {
        stopMonitor()
        refused = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags
            var modifiers: Set<HotkeySpec.Modifier> = []
            if flags.contains(.control) { modifiers.insert(.control) }
            if flags.contains(.option) { modifiers.insert(.option) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.command) { modifiers.insert(.command) }
            switch (event.keyCode, modifiers.isEmpty) {
            case (53, true): recordingID = nil // esc
            case (51, true), (117, true): onSet(""); recordingID = nil // delete
            case (_, true): refused = true; NSSound.beep()
            default:
                if let text = HotkeySpec(keyCode: UInt32(event.keyCode), modifiers: modifiers).text {
                    onSet(text)
                    recordingID = nil
                } else {
                    NSSound.beep()
                }
            }
            return nil
        }
    }

    private func stopMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        refused = false
    }
}

/// One workspace number: drag a saved one onto another number to renumber it.
struct WorkspaceRowView: View {
    var row: SettingsModel.WorkspaceRow
    var onDrop: (Int) -> Void
    var onDelete: () -> Void
    @State private var targeted = false
    @State private var confirmingDelete = false

    var body: some View {
        HStack {
            Text(verbatim: "\(row.number)").font(.title3.monospacedDigit().weight(.semibold)).frame(width: 24)
            if row.apps.isEmpty {
                Text(L("Free")).foregroundStyle(.tertiary)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.apps.joined(separator: localizedNameSeparator)).lineLimit(1)
                    if !row.displays.isEmpty {
                        Text(row.displays.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Button(role: .destructive) { confirmingDelete = true } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(L("Delete workspace \(row.number)"))
                .accessibilityLabel(L("Delete workspace \(row.number)"))
                .confirmationDialog(L("Delete workspace \(row.number)?"), isPresented: $confirmingDelete) {
                    Button(L("Delete"), role: .destructive, action: onDelete)
                } message: {
                    Text(L("\(localizedList(row.apps)). Its windows stay open; only the saved layout goes."))
                }
                Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .background(targeted ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .modifier(DraggableNumber(number: row.apps.isEmpty ? nil : row.number))
        .dropDestination(for: String.self) { items, _ in
            guard let from = items.first.flatMap(Int.init), from != row.number else { return false }
            onDrop(from)
            return true
        } isTargeted: { targeted = $0 }
    }
}

/// Only saved workspaces can be dragged.
private struct DraggableNumber: ViewModifier {
    var number: Int?

    func body(content: Content) -> some View {
        if let number {
            content.draggable(String(number))
        } else {
            content
        }
    }
}
