import CoreBluetooth
import Foundation
import IOBluetooth

/// Connects a paired Bluetooth device to this Mac, also when a phone is using it, like picking it in
/// Control Center. Public IOBluetooth calls only. What testing with AirPods showed:
/// - While they play from a phone they often keep a silent link to the Mac: "connected", but without an
///   audio device. Connecting then does nothing, so that link has to be closed first.
/// - For a moment after closing, macOS answers "ok" at once without connecting. So the answer isn't trusted:
///   only the audio device appearing counts, and it's asked again until there's a real link.
/// Main thread only. Nothing here touches Bluetooth (or asks for permission) until the user keeps or connects a device.
final class BluetoothConnector: NSObject, CBCentralManagerDelegate {
    enum Failure { case notAllowed, bluetoothOff, unreachable }

    /// Address of the device being connected.
    private(set) var connecting: String?

    private enum Phase {
        case closing(since: Date)
        case opening(since: Date)
        case answered(since: Date, IOReturn, took: TimeInterval)
        case waitingForAudio(since: Date)
        case pausing(until: Date)
    }
    private var phase = Phase.pausing(until: .distantPast)
    private var device: IOBluetoothDevice?
    private var isPresent: () -> Bool = { false }
    private var done: (Failure?) -> Void = { _ in }
    private var deadline = Date.distantFuture
    private var closings = 0
    private var run = 0 // tells a cancelled attempt's leftovers from the current one
    private var central: CBCentralManager?
    private var whenReady: ((CBManagerState) -> Void)?

    /// Has macOS ask for Bluetooth permission now, if it hasn't yet.
    func askPermission() {
        guard CBManager.authorization == .notDetermined, whenReady == nil else { return }
        checkBluetooth { _ in }
    }

    /// `isPresent` tells whether the device's audio shows up on this Mac. `done` gets nil on success;
    /// it isn't called after `cancel()`.
    func connect(_ address: String, isPresent: @escaping () -> Bool, done: @escaping (Failure?) -> Void) {
        cancel()
        connecting = address
        self.isPresent = isPresent
        self.done = done
        let current = run
        checkBluetooth { [weak self] state in
            guard let self, self.run == current else { return }
            switch state {
            case .poweredOn: self.start(address)
            case .poweredOff: self.finish(.bluetoothOff)
            case .unauthorized: self.finish(.notAllowed)
            default: self.finish(.unreachable)
            }
        }
    }

    func cancel() {
        run += 1
        connecting = nil
        device = nil
        isPresent = { false }
        done = { _ in }
    }

    /// Looks right away whether the audio device is there, instead of at the next step.
    func check() {
        if connecting != nil, device != nil, isPresent() { finish(nil) }
    }

    private func finish(_ failure: Failure?) {
        let done = self.done
        cancel()
        done(failure)
    }

    // MARK: Permission and power

    private func checkBluetooth(_ then: @escaping (CBManagerState) -> Void) {
        whenReady = then
        // A new manager reports its state once the user has answered the permission question.
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard manager === central, manager.state != .unknown, manager.state != .resetting else { return }
        let then = whenReady
        whenReady = nil
        central = nil
        then?(manager.state)
    }

    // MARK: Connecting

    private func start(_ address: String) {
        let dashed = stride(from: 0, to: 12, by: 2).map { i in
            String(address.dropFirst(i).prefix(2))
        }.joined(separator: "-")
        guard address.count == 12, let device = IOBluetoothDevice(addressString: dashed) else { return finish(.unreachable) }
        self.device = device
        closings = 0
        deadline = Date() + 30
        if device.isConnected() { close() } else { open() }
        let current = run
        step(current)
    }

    private func close() {
        closings += 1
        phase = .closing(since: Date())
        device?.closeConnection()
    }

    private func open() {
        phase = .opening(since: Date())
        // The timeout is in 0.625 ms slots: 16000 = 10 s.
        let result = device?.openConnection(self, withPageTimeout: 16_000, authenticationRequired: false) ?? kIOReturnNoDevice
        if result != kIOReturnSuccess { phase = .answered(since: Date(), result, took: 0) }
    }

    @objc func connectionComplete(_ answered: IOBluetoothDevice!, status: IOReturn) {
        guard case .opening(let since) = phase, connecting != nil, answered?.addressString == device?.addressString else { return }
        phase = .answered(since: Date(), status, took: Date().timeIntervalSince(since))
    }

    private func step(_ current: Int) {
        guard run == current, let device else { return }
        if isPresent() { return finish(nil) }
        let now = Date()
        if now > deadline { return finish(.unreachable) }
        switch phase {
        case .closing(let since):
            if !device.isConnected() { phase = .pausing(until: now + 0.5) }
            else if now.timeIntervalSince(since) > 3 { open() }
        case .pausing(let until):
            if now > until { open() }
        case .opening(let since):
            if now.timeIntervalSince(since) > 12 { return finish(.unreachable) }
        case .answered(let since, let result, let took):
            if result != kIOReturnSuccess {
                if took > 2 { return finish(.unreachable) } // it really looked for the device
                phase = .pausing(until: now + 1)
            } else if device.isConnected() {
                phase = .waitingForAudio(since: now)
            } else if now.timeIntervalSince(since) > 0.8 {
                phase = .pausing(until: now + 0.3) // "ok", but no link
            }
        case .waitingForAudio(let since):
            if !device.isConnected() { phase = .pausing(until: now + 0.5) }
            else if now.timeIntervalSince(since) > 8 {
                if closings >= 2 { return finish(.unreachable) }
                close()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.step(current) }
    }
}
