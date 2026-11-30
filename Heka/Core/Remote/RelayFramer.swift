import Foundation
import Network

final class RelayFramer: NWProtocolFramerImplementation {
    static let label = "HekaRelay"
    static let definition = NWProtocolFramer.Definition(implementation: RelayFramer.self)
    private static let routeKey = "route"

    static func options(for route: RelayRoute) -> NWProtocolFramer.Options {
        let options = NWProtocolFramer.Options(definition: definition)
        options[routeKey] = route
        return options
    }

    init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        guard let route = framer.options[Self.routeKey] as? RelayRoute else {
            framer.markFailed(error: .posix(.EINVAL))
            return .willMarkReady
        }
        framer.writeOutput(data: RelayPreamble.line(.connect, id: route.hostID, password: route.password))
        framer.passThroughOutput()
        framer.passThroughInput()
        return .ready
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int { 0 }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {
        try? framer.writeOutputNoCopy(length: messageLength)
    }

    func wakeup(framer: NWProtocolFramer.Instance) {}

    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }

    func cleanup(framer: NWProtocolFramer.Instance) {}
}
