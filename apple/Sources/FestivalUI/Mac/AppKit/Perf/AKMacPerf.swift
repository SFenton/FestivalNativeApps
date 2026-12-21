#if os(macOS) && FST_PERF_MAC_DRIVER
import AppKit
import CoreGraphics
import Darwin
import Foundation
import FestivalAppSupport
import FestivalCore
import OSLog

// MARK: - Native probe driver

/// Starts a finite local event plan against the real native scroll owner. Never posts globally.
@MainActor
public enum AKMacPerf {
    private static var driver: AKPerfDriver?

    /// - Parameter window: The retained primary AppKit window.
    public static func start(window: NSWindow) {
        guard driver == nil else { return }
        guard let raw = ProcessInfo.processInfo.environment["FST_MAC_PERF_PAGE"],
              let surface = AKPerfSurface.named(raw) else {
            FileHandle.standardError.write(Data("FST Mac probe: missing or unknown native surface.\n".utf8))
            exit(64)
        }
        let run = AKPerfDriver(window: window, surface: surface, requestedPage: raw)
        driver = run
        run.start()
    }
}

private struct AKPerfWindow: Codable {
    let index: Int
    let phase: String
    let start_mach: UInt64
    let end_mach: UInt64
    let travel: Double
    let velocity: Double
    let direction: Int
    let occluded: Bool
    var native_phases: [UInt]?
    var start_offset: Double?
    var end_offset: Double?
    var scroll_limit: Double?
}

private struct AKPerfReceipt: Codable {
    let version: Int
    let page: String
    let pid: Int32
    let windows: [AKPerfWindow]
    let conditions: AKPerfConditions
    let error: String?
}

/// Retain adverse samples even when the host recovers before the last gesture.
private struct AKPerfConditions: Codable {
    private(set) var low_power = false
    private(set) var thermal = "nominal"

    /// Read outside the timed windows, never on the wheel dispatch path.
    mutating func sample() {
        let process = ProcessInfo.processInfo
        low_power = low_power || process.isLowPowerModeEnabled
        switch process.thermalState {
        case .nominal: break
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
    }
}

private struct AKPerfReady: Codable {
    let driver: String
    let page: String
    let pid: Int32
    let identifier: String
    let viewport: [Double]
    let low_power: Bool
    let thermal: String
}

@MainActor
private final class AKPerfDriver {
    private let window: NSWindow
    private let surface: AKPerfSurface
    private let pageName: String
    private let root: URL
    private let log = OSLog(subsystem: "com.sfenton.festivalscoretracker.mac.perf", category: "scroll")
    private var windows: [AKPerfWindow] = []
    private var conditions = AKPerfConditions()
    private var timer: Timer?
    private var scroll: NSScrollView?
    private var viewport: NSSize?
    private var ready = false
    private var running = false
    private var prepared = false
    private var searchSeeded = false
    private var filterSeeded = false
    private var formPresented = false
    private let launch = ContinuousClock.now
    private var reportedDelay = false
    private let renderOnly = ProcessInfo.processInfo.environment["FST_MAC_PERF_RENDER_ONLY"] == "1"
    private let trackpad = ProcessInfo.processInfo.environment["FST_MAC_PERF_TRACKPAD"] == "1"
    private var monitor: Any?
    private var input = AKTrackpadPhase(momentum: false)
    private var inputStart: UInt64 = 0
    private var inputOffset: Double = 0
    private var inputLimit: Double = 0

    init(window: NSWindow, surface: AKPerfSurface, requestedPage: String) {
        self.window = window
        self.surface = surface
        pageName = surface == .songsFilterSub ? requestedPage : surface.rawValue
        guard let root = try? FestivalProbeIsolation.root(
            environment: ProcessInfo.processInfo.environment, home: NSHomeDirectory()
        ) else {
            FileHandle.standardError.write(Data("FST Mac probe: isolated root unavailable.\n".utf8))
            exit(64)
        }
        self.root = root
    }

    func start() {
        // A directly launched probe doesn't get Launch Services' ordinary window ordering.
        // Order its own window once without taking keyboard focus or changing its level.
        window.orderFrontRegardless()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        if running { return }
        if !ready {
            if !prepared {
                prepared = true
                Task { [weak self] in await self?.prepare() }
            }
            let sheet = window.attachedSheet
            let search = surface == .search ? sheet?.contentViewController as? AKSearchSheetController : nil
            let found: NSScrollView?
            if surface == .search {
                if let sheet, let search, !searchSeeded,
                   surface.prepareSheet(sheet, controller: search), let field = field(in: search.view) {
                    sheet.orderFrontRegardless()
                    field.stringValue = "the"
                    search.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
                    searchSeeded = true
                }
                found = searchSeeded ? find(sheet?.contentView) : nil
            } else {
                found = find(window.contentView) ?? sheet.flatMap({ find($0.contentView) })
                    ?? NSApp.windows.lazy.compactMap({ self.find($0.contentView) }).first
            }
            if surface == .songsFilterSub, !filterSeeded, let sheet = window.attachedSheet?.contentViewController as? AKSongsFilterController {
                filterSeeded = seedFilter(sheet.view)
            }
            if !formPresented, [.songsFilter, .songsFilterSub, .songsSort, .suggestionsFilter].contains(surface),
               let page = findPage(window.contentViewController) {
                if surface == .songsSort, let action = page.pageMenus.page?.sort {
                    action(); formPresented = true
                } else if surface != .songsSort, let action = page.pageMenus.page?.filter {
                    action(); formPresented = true
                }
            }
            guard let found, visible(found), surface != .songsFilterSub || filterSeeded else {
                if !reportedDelay && launch.duration(to: .now) > .seconds(5) {
                    reportedDelay = true
                    let page = findPage(window.contentViewController)
                    let viewport = found ?? page?.activeScrollView
                    let targetWindow = found?.window ?? sheet ?? window
                    let message = "FST Mac probe waiting: \(surface.rawValue), "
                        + "target=\(found != nil), sheet=\(sheet != nil), seeded=\(searchSeeded), "
                        + "window=\(targetWindow.contentLayoutRect.size), "
                        + "viewport=\(viewport?.contentSize ?? .zero), "
                        + "document=\(viewport?.documentView?.frame.size ?? .zero), "
                        + "hidden=\(viewport?.isHiddenOrHasHiddenAncestor ?? true), "
                        + "occluded=\(!targetWindow.occlusionState.contains(.visible)).\n"
                    FileHandle.standardError.write(Data(message.utf8))
                }
                return
            }
            scroll = found
            viewport = found.contentSize
            ready = true
            conditions.sample()
            // `owns` has already matched the registered identifier, which may be on an
            // enclosing sheet or a descendant table rather than the scroll view itself.
            guard let identifier = surface.identifier else { return }
            let driver = trackpad ? "appkit-trackpad-v1" : renderOnly ? "appkit-clip-v1" : "appkit-wheel-v1"
            write("ready.json", AKPerfReady(driver: driver,
                page: pageName, pid: getpid(), identifier: identifier,
                viewport: [Double(found.contentSize.width), Double(found.contentSize.height)],
                low_power: conditions.low_power, thermal: conditions.thermal))
            return
        }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("start").path) else { return }
        running = true
        timer?.invalidate()
        if trackpad {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] wheel in
                MainActor.assumeIsolated { self?.record(wheel) }
                return wheel
            }
        } else {
            Task { [weak self] in await self?.run() }
        }
    }

    private func find(_ view: NSView?) -> NSScrollView? {
        guard let view, !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let scroll = view as? NSScrollView, surface.owns(scroll) { return scroll }
        for child in view.subviews {
            if let found = find(child) { return found }
        }
        return nil
    }

    private func visible(_ scroll: NSScrollView) -> Bool {
        if let viewport, scroll.contentSize != viewport { return false }
        guard let scrollWindow = scroll.window, scrollWindow.isVisible, !scrollWindow.isMiniaturized,
              scrollWindow.occlusionState.contains(.visible), !scroll.isHiddenOrHasHiddenAncestor,
              scroll.contentSize.width > 0, scroll.contentSize.height > 0 else { return false }
        let rect = scroll.convert(scroll.bounds, to: nil)
        return rect.intersection(scrollWindow.contentLayoutRect).width > 1
            && rect.intersection(scrollWindow.contentLayoutRect).height > 1
    }

    private func prepare() async {
        guard let navigator = window.windowController as? any AKNavigating else { return }
        let context = navigator.context
        switch surface {
        case .songDetail, .songLeaderboard, .songPaths, .playerHistory, .songBandLeaderboard:
            guard let token = ProcessInfo.processInfo.environment["FST_DEBUG_SONG"] else { return }
            do {
                let catalogue = try await context.session.currentCatalog()
                guard let song = catalogue.catalog.songs.first(where: {
                    $0.songId == token || $0.title.caseInsensitiveCompare(token) == .orderedSame
                }) else { return }
                switch surface {
                case .songDetail: navigator.push(.songDetail(song))
                case .songLeaderboard: navigator.push(.songLeaderboard(song, .lead, 1))
                case .playerHistory: navigator.push(.playerHistory(song, .lead))
                case .songBandLeaderboard: navigator.push(.songBandLeaderboard(song, bandType: BandType.duets.rawValue, page: 1))
                case .songPaths:
                    if let paths = AKSongDetailRoutes.paths(song: song, context: context.with(surface: .sheet)) {
                        navigator.presentSheet(paths)
                    }
                default: break
                }
            } catch {
                FileHandle.standardError.write(Data("FST Mac probe: fixture catalogue unavailable: \(error)\n".utf8))
            }
        case .notifications: navigator.presentNotifications()
        case .search: navigator.openSearch()
        case .settings: navigator.openSettings(.general)
        case .bandDetail: navigator.push(.band(bandId: "fixture-band-1", name: "Fixture Band", bandType: "Band_Duets", teamKey: "fixture-team-1"))
        case .privacyPolicy: navigator.push(.settingsTopic(.privacyPolicy))
        default: break
        }
    }

    private func findPage(_ controller: NSViewController?) -> AKPageController? {
        guard let controller else { return nil }
        if let page = controller as? AKPageController { return page }
        for child in controller.children {
            if let found = findPage(child) { return found }
        }
        return nil
    }

    private func field(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField, field.accessibilityIdentifier() == "fst.global-search.field" { return field }
        return view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    private func seedFilter(_ view: NSView) -> Bool {
        guard let suffix = pageName.split(separator: ":", maxSplits: 1).last else { return false }
        let key = String(suffix)
        let disclosure: String
        switch key {
        case "score.global", "score.individual": disclosure = "score-sections"
        default: disclosure = key
        }
        if ["season", "percentile", "stars", "intensity"].contains(key),
           let chart = button("fst.songs.filter.instrument.Solo_Guitar", in: view) {
            if chart.state != .on { chart.performClick(nil); return false }
        }
        guard let control = button("fst.songs.filter.\(disclosure)", in: view) else { return false }
        if control.state != .on { control.performClick(nil); return false }
        guard expandedBody(of: control) else { return false }
        if key == "score.individual" {
            guard let chart = button("fst.songs.filter.score.instrument.Solo_Guitar", in: view) else { return false }
            if chart.state != .on { chart.performClick(nil); return false }
            return expandedBody(of: chart)
        }
        return true
    }

    /// - Returns: Whether the requested disclosure, not just its scrollable parent, is ready.
    private func expandedBody(of button: NSButton) -> Bool {
        guard let group = button.superview as? NSStackView else { return false }
        return group.arrangedSubviews.contains { ($0 as? AKAccordionView)?.interactive == true }
    }

    private func button(_ identifier: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityIdentifier() == identifier { return button }
        return view.subviews.lazy.compactMap { self.button(identifier, in: $0) }.first
    }

    // MARK: - Physical trackpad

    /// Observe the target's own native events without consuming, posting or modifying them.
    private func record(_ wheel: NSEvent) {
        guard let scroll, visible(scroll), let owner = scroll.window, wheel.window === owner,
              wheel.hasPreciseScrollingDeltas, wheel.scrollingDeltaX.isFinite, wheel.scrollingDeltaY.isFinite,
              scroll.contentView.bounds.contains(scroll.contentView.convert(wheel.locationInWindow, from: nil)) else {
            finishTrackpad(error: "wrong-trackpad-target")
            return
        }
        if wheel.phase == .mayBegin && wheel.momentumPhase.isEmpty && input.samples.isEmpty && !input.momentum { return }
        let beginning = input.samples.isEmpty
        guard input.record(contact: wheel.phase, coast: wheel.momentumPhase) else {
            finishTrackpad(error: "invalid-trackpad-sequence")
            return
        }
        let index = windows.count / 2 + 1
        let direction = index.isMultiple(of: 2) ? -1 : 1
        let position = offset(scroll)
        let limit = AKPerfMotion.range(documentHeight: Double(scroll.documentView?.frame.height ?? 0),
                                        viewportHeight: Double(scroll.contentSize.height))
        if beginning {
            guard surface.owns(scroll) else { finishTrackpad(error: "target-disappeared"); return }
            guard (0...limit).contains(position) else { finishTrackpad(error: "trackpad-hit-edge"); return }
            if input.momentum, let contact = windows.last,
               contact.scroll_limit != limit || abs(position - inputOffset - contact.travel * Double(direction)) >= 1 {
                finishTrackpad(error: "discontinuous-native-motion")
                return
            }
            conditions.sample()
            inputOffset = position
            inputLimit = limit
            inputStart = mach_absolute_time()
            event(input.momentum ? .coastBegan : .contactBegan, index: index)
            return
        }
        // The monitor runs before dispatch. A zero-delta finger begin can leave
        // the clip at its starting edge until the first change is delivered.
        let atStart = !input.momentum && input.samples.count == 2 && position == inputOffset
        guard limit == inputLimit, atStart || (position > 0 && position < limit) else {
            finishTrackpad(error: "trackpad-hit-edge")
            return
        }
        guard input.complete else { return }
        let end = mach_absolute_time()
        event(input.momentum ? .coastEnded : .contactEnded, index: index)
        let distance = (position - inputOffset) * Double(direction)
        let seconds = Double(end - inputStart) * Double(clock.numer) / Double(clock.denom) / 1e9
        let speed = AKPerfMotion.velocity(distance, seconds: seconds)
        let compact = surface.usesCompactMotion
        let required = (0..<AKPerfMotion.ticks).reduce(0) { sum, tick in
            sum + (input.momentum ? AKPerfMotion.coastDelta(tick, compact: compact)
                                  : AKPerfMotion.contactDelta(tick, compact: compact))
        }
        guard distance >= Double(required), !input.momentum || speed >= AKPerfMotion.minimumVelocity else {
            finishTrackpad(error: "incomplete-trackpad-motion")
            return
        }
        windows.append(.init(index: index, phase: input.momentum ? "coast" : "contact", start_mach: inputStart,
                             end_mach: end, travel: distance, velocity: speed, direction: direction, occluded: false,
                             native_phases: input.samples, start_offset: inputOffset, end_offset: position, scroll_limit: limit))
        conditions.sample()
        input = AKTrackpadPhase(momentum: !input.momentum)
        if windows.count == 2 * AKPerfMotion.gestures { finishTrackpad(error: nil) }
    }

    /// - Parameter error: A rejected gesture or target, or nil after six pairs.
    private func finishTrackpad(error: String?) {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        write("receipt.json", AKPerfReceipt(version: 1, page: pageName, pid: getpid(), windows: windows,
                                           conditions: conditions, error: error))
        event(error == nil ? .complete : .failed, index: 0)
    }

    // MARK: - Scripted diagnostics

    private func run() async {
        do {
            guard let scroll, visible(scroll), surface.owns(scroll) else { throw AKPerfError("target-not-visible") }
            for index in 1...AKPerfMotion.gestures {
                guard visible(scroll), self.scroll === scroll, surface.owns(scroll) else { throw AKPerfError("target-disappeared") }
                let direction = index.isMultiple(of: 2) ? -1 : 1
                let maximum = AKPerfMotion.range(documentHeight: Double(scroll.documentView?.frame.height ?? 0),
                                                 viewportHeight: Double(scroll.contentSize.height))
                if maximum < Double(AKPerfMotion.plannedTravel(compact: surface.usesCompactMotion)) {
                    throw AKPerfError("insufficient-scroll-range")
                }
                let target = direction == 1 ? 0 : maximum
                scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(target)))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await Task.sleep(for: .milliseconds(100))
                guard abs(offset(scroll) - target) < 2 else { throw AKPerfError("reset-not-committed") }
                conditions.sample()
                let start = offset(scroll)
                var plannedContact = 0
                let began = mach_absolute_time()
                event(.contactBegan, index: index)
                for tick in 0..<AKPerfMotion.ticks {
                    guard visible(scroll) else { throw AKPerfError("occluded-contact") }
                    let delta = AKPerfMotion.contactDelta(tick, compact: surface.usesCompactMotion)
                    plannedContact += delta
                    try advance(scroll, by: direction * delta)
                    try await Task.sleep(for: .milliseconds(AKPerfMotion.intervalMS), tolerance: .zero)
                }
                let contactEnd = mach_absolute_time()
                let contactTravel = (offset(scroll) - start) * Double(direction)
                windows.append(.init(index: index, phase: "contact", start_mach: began, end_mach: contactEnd,
                                     travel: contactTravel, velocity: 0, direction: direction, occluded: false))
                event(.contactEnded, index: index)
                guard AKPerfMotion.completed(contactTravel, planned: plannedContact) else { throw AKPerfError("incomplete-contact-travel") }
                conditions.sample()
                let coastStart = offset(scroll)
                let coastBegan = mach_absolute_time()
                event(.coastBegan, index: index)
                var plannedCoast = 0
                for tick in 0..<AKPerfMotion.ticks {
                    guard visible(scroll) else { throw AKPerfError("occluded-coast") }
                    let delta = AKPerfMotion.coastDelta(tick, compact: surface.usesCompactMotion)
                    if delta == 0 { break }
                    try advance(scroll, by: direction * delta)
                    plannedCoast += delta
                    try await Task.sleep(for: .milliseconds(AKPerfMotion.intervalMS), tolerance: .zero)
                }
                let coastEnd = mach_absolute_time()
                let coastTravel = (offset(scroll) - coastStart) * Double(direction)
                let seconds = Double(coastEnd - coastBegan) * Double(clock.numer) / Double(clock.denom) / 1e9
                let velocity = AKPerfMotion.velocity(coastTravel, seconds: seconds)
                windows.append(.init(index: index, phase: "coast", start_mach: coastBegan, end_mach: coastEnd,
                                     travel: coastTravel, velocity: velocity, direction: direction, occluded: false))
                event(.coastEnded, index: index)
                guard AKPerfMotion.completed(coastTravel, planned: plannedCoast) else { throw AKPerfError("incomplete-coast-travel") }
                guard velocity >= AKPerfMotion.minimumVelocity else { throw AKPerfError("incomplete-fast-coast") }
                conditions.sample()
                try await Task.sleep(for: .milliseconds(120))
            }
            write("receipt.json", AKPerfReceipt(version: 1, page: pageName, pid: getpid(), windows: windows,
                                               conditions: conditions, error: nil))
            event(.complete, index: 0)
        } catch {
            let reason = (error as? AKPerfError)?.message ?? "driver-interrupted"
            write("receipt.json", AKPerfReceipt(version: 1, page: pageName, pid: getpid(), windows: windows,
                                               conditions: conditions, error: reason))
            event(.failed, index: 0)
        }
    }

    private var clock: mach_timebase_info_data_t {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }

    private func offset(_ scroll: NSScrollView) -> Double { Double(scroll.contentView.bounds.origin.y) }

    /// Deliver a precise local event, never a global event or hardware latency proxy.
    private func advance(_ scroll: NSScrollView, by delta: Int) throws {
        if !renderOnly {
            // A phase-bearing gesture requires a WindowServer tracking sequence. Local
            // wheel deltas instead follow the two velocity profiles bounded by signposts.
            guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                      wheel1: Int32(-delta), wheel2: 0, wheel3: 0),
                  let event = NSEvent(cgEvent: wheel), event.hasPreciseScrollingDeltas,
                  event.scrollingDeltaY == CGFloat(-delta) else {
                throw AKPerfError("invalid-wheel-translation")
            }
            scroll.scrollWheel(with: event)
            return
        }
        let clip = scroll.contentView
        let origin = clip.bounds.origin
        let limit = AKPerfMotion.range(documentHeight: Double(scroll.documentView?.frame.height ?? 0),
                                       viewportHeight: Double(clip.bounds.height))
        let target = Double(origin.y) + Double(delta)
        guard target >= 0, target <= limit else { throw AKPerfError("insufficient-scroll-range") }
        clip.scroll(to: NSPoint(x: origin.x, y: CGFloat(target)))
        scroll.reflectScrolledClipView(clip)
    }

    private enum Marker { case contactBegan, contactEnded, coastBegan, coastEnded, complete, failed }

    private func event(_ marker: Marker, index: Int) {
        switch marker {
        case .contactBegan: os_signpost(.event, log: log, name: "AKPerfContactBegan", "index=%{public}d", index)
        case .contactEnded: os_signpost(.event, log: log, name: "AKPerfContactEnded", "index=%{public}d", index)
        case .coastBegan: os_signpost(.event, log: log, name: "AKPerfCoastBegan", "index=%{public}d", index)
        case .coastEnded: os_signpost(.event, log: log, name: "AKPerfCoastEnded", "index=%{public}d", index)
        case .complete: os_signpost(.event, log: log, name: "AKPerfComplete", "index=%{public}d", index)
        case .failed: os_signpost(.event, log: log, name: "AKPerfFailed", "index=%{public}d", index)
        }
    }

    private func write<T: Encodable>(_ name: String, _ value: T) {
        do {
            let data = try JSONEncoder().encode(value)
            let temporary = root.appendingPathComponent(name + ".tmp")
            try data.write(to: temporary, options: .atomic)
            try FileManager.default.moveItem(at: temporary, to: root.appendingPathComponent(name))
        } catch {
            FileHandle.standardError.write(Data("FST Mac probe: could not write \(name): \(error.localizedDescription)\n".utf8))
        }
    }
}

private struct AKPerfError: Error { let message: String; init(_ message: String) { self.message = message } }
#endif
