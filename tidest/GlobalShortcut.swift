import AppKit
import Carbon

@MainActor
final class GlobalShortcut {
    private static var nextIdentifier: UInt32 = 0
    private let identifier: UInt32
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private let statistics: UsageStatisticsStore
    private var isPressed = false
    private(set) var registeredShortcut: WindowShortcut?
    var onPress: ((Int) -> Void)?
    var onRelease: (() -> Void)?

    init(statistics: UsageStatisticsStore? = nil) {
        Self.nextIdentifier += 1
        identifier = Self.nextIdentifier
        self.statistics = statistics ?? .shared
    }

    func start(_ value: WindowShortcut = .default) -> OSStatus {
        if registeredShortcut?.hasSameKeys(as: value) == true { return noErr }
        guard value.isValid else { return OSStatus(paramErr) }
        if handler == nil {
            var events = [
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
            ]
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr else { return status }
                guard identifier.signature == 0x54494445 else { return OSStatus(eventNotHandledErr) }
                return MainActor.assumeIsolated {
                    let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
                    guard identifier.id == shortcut.identifier else { return OSStatus(eventNotHandledErr) }
                    shortcut.handleEvent(GetEventKind(event))
                    return noErr
                }
            }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard result == noErr else { return result }
        }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(value.keyCode), value.carbonModifiers, EventHotKeyID(signature: 0x54494445, id: identifier), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else {
            if hotKey == nil { stop() }
            return status == noErr ? OSStatus(eventNotHandledErr) : status
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = reference
        registeredShortcut = value
        return noErr
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        registeredShortcut = nil
        isPressed = false
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    func handleEvent(_ kind: UInt32) {
        if kind == UInt32(kEventHotKeyPressed) {
            // Count the physical press before the action can be canceled or fail.
            // Keep forwarding repeats so each feature retains its input behavior.
            if !isPressed { statistics.record() }
            isPressed = true
            onPress?(1)
        } else if kind == UInt32(kEventHotKeyReleased) {
            isPressed = false
            onRelease?()
        }
    }
}
