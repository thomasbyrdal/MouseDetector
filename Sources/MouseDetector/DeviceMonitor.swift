import Foundation
import IOKit
import IOKit.hid

enum PointingDeviceKind: String {
    case mouse
    case trackpad
}

struct PointingDevice: Equatable {
    let name: String
    let kind: PointingDeviceKind
}

struct PointingSnapshot: Equatable {
    var mice: [PointingDevice]
    var trackpads: [PointingDevice]

    var mouseConnected: Bool { !mice.isEmpty }
    var trackpadConnected: Bool { !trackpads.isEmpty }

    /// Mouse wins when both are present. Trackpad-only enables natural scrolling.
    /// If neither is found, leave the current system setting alone.
    var desiredNaturalScrolling: Bool? {
        if mouseConnected { return false }
        if trackpadConnected { return true }
        return nil
    }

    static let empty = PointingSnapshot(mice: [], trackpads: [])
}

/// Watches HID pointing devices through the I/O Registry. This only inspects
/// which devices are connected, so it does not need Input Monitoring.
@MainActor
final class DeviceMonitor {
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var iterators: [io_iterator_t] = []
    private var debounceWork: DispatchWorkItem?
    private var backupTimer: Timer?
    private let onChange: @MainActor (PointingSnapshot) -> Void
    private(set) var snapshot = PointingSnapshot.empty

    init(onChange: @escaping @MainActor (PointingSnapshot) -> Void) {
        self.onChange = onChange
        snapshot = Self.currentSnapshot()
        startNotifications()
        startBackupTimer()
    }

    isolated deinit {
        backupTimer?.invalidate()
        debounceWork?.cancel()
        for iterator in iterators {
            IOObjectRelease(iterator)
        }
        if let port {
            IONotificationPortDestroy(port)
        }
    }

    func refreshNow() {
        applySnapshot(Self.currentSnapshot(), notifyIfUnchanged: true)
    }

    static func currentSnapshot() -> PointingSnapshot {
        var mice: [String: PointingDevice] = [:]
        var trackpads: [String: PointingDevice] = [:]

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey), &iterator) == KERN_SUCCESS else {
            return .empty
        }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let classified = classify(service) else { continue }
            switch classified.kind {
            case .mouse:
                mice[classified.name] = classified
            case .trackpad:
                trackpads[classified.name] = classified
            }
        }

        return PointingSnapshot(
            mice: mice.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
            trackpads: trackpads.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        )
    }

    private func startNotifications() {
        guard let port else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()

        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(
                port,
                type,
                IOServiceMatching(kIOHIDDeviceKey),
                { refcon, iterator in
                    DeviceMonitor.drain(iterator)
                    nonisolated(unsafe) let data = refcon
                    DispatchQueue.main.async {
                        guard let data else { return }
                        Unmanaged<DeviceMonitor>.fromOpaque(data).takeUnretainedValue().devicesChanged()
                    }
                },
                context,
                &iterator
            )
            guard result == KERN_SUCCESS else { continue }
            Self.drain(iterator)
            iterators.append(iterator)
        }
    }

    private func startBackupTimer() {
        backupTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNow()
            }
        }
        if let backupTimer {
            RunLoop.main.add(backupTimer, forMode: .common)
        }
    }

    private func devicesChanged() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshNow()
        }
        debounceWork = work
        // Bluetooth devices can drop and reappear during wake or roaming.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func applySnapshot(_ next: PointingSnapshot, notifyIfUnchanged: Bool) {
        let changed = next != snapshot
        snapshot = next
        if changed || notifyIfUnchanged {
            onChange(next)
        }
    }

    private static func classify(_ service: io_service_t) -> PointingDevice? {
        let product = stringProperty(service, kIOHIDProductKey) ?? "Unknown device"
        let transport = (stringProperty(service, kIOHIDTransportKey) ?? "").lowercased()
        let builtIn = boolProperty(service, kIOHIDBuiltInKey)
        let vendorID = intProperty(service, kIOHIDVendorIDKey) ?? 0
        let primaryPage = intProperty(service, kIOHIDPrimaryUsagePageKey) ?? 0
        let primaryUsage = intProperty(service, kIOHIDPrimaryUsageKey) ?? 0
        let pairs = usagePairs(service)
        let loweredName = product.lowercased()

        if isVirtual(transport: transport, product: loweredName, vendorID: vendorID) {
            return nil
        }

        let isTouchPad = pairs.contains { $0.page == kHIDPage_Digitizer && $0.usage == kHIDUsage_Dig_TouchPad }
            || (primaryPage == kHIDPage_Digitizer && primaryUsage == kHIDUsage_Dig_TouchPad)
            || loweredName.contains("trackpad")

        if isTouchPad {
            return PointingDevice(name: product, kind: .trackpad)
        }

        let isMouseUsage = isPointerUsage(page: primaryPage, usage: primaryUsage)
            || pairs.contains { isPointerUsage(page: $0.page, usage: $0.usage) }

        guard isMouseUsage else { return nil }

        // Built-in Mac pointing devices report as mice in HID, but they are trackpads.
        if builtIn {
            return PointingDevice(name: product, kind: .trackpad)
        }

        return PointingDevice(name: product, kind: .mouse)
    }

    private static func isPointerUsage(page: Int, usage: Int) -> Bool {
        page == kHIDPage_GenericDesktop && (usage == kHIDUsage_GD_Mouse || usage == kHIDUsage_GD_Pointer)
    }

    private static func isVirtual(transport: String, product: String, vendorID: Int) -> Bool {
        if transport.contains("virtual") || transport.contains("universalcontrol") {
            return true
        }
        if product.contains("automouse") || product.contains("universal control") {
            return true
        }
        // Universal Control publishes a synthetic mouse with vendor 0xFF00.
        if vendorID == 0xFF00 {
            return true
        }
        return false
    }

    private static func usagePairs(_ service: io_service_t) -> [(page: Int, usage: Int)] {
        guard let raw = property(service, kIOHIDDeviceUsagePairsKey) as? [[String: Any]] else {
            return []
        }
        return raw.compactMap { pair in
            guard let page = intValue(pair[kIOHIDDeviceUsagePageKey]),
                  let usage = intValue(pair[kIOHIDDeviceUsageKey]) else {
                return nil
            }
            return (page, usage)
        }
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func stringProperty(_ service: io_service_t, _ key: String) -> String? {
        property(service, key) as? String
    }

    private static func boolProperty(_ service: io_service_t, _ key: String) -> Bool {
        if let value = property(service, key) as? Bool { return value }
        if let value = property(service, key) as? NSNumber { return value.boolValue }
        return false
    }

    private static func intProperty(_ service: io_service_t, _ key: String) -> Int? {
        intValue(property(service, key))
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        return nil
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != 0 {
            IOObjectRelease(object)
        }
    }
}
