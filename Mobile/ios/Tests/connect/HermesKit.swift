import Foundation

// The few parts of HermesKit `PhoneService` uses, so its real source runs in check.sh with Command
// Line Tools alone. ci.sh builds it with the real ones.

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct GatewayAddress: Sendable {
    public let origin: String
    public init(parsing input: String) throws { origin = input }
}

/// Only who it was made for.
@MainActor public final class AppModel {
    public let owner: String
    public let transport: any HTTPTransport
    public static var made = 0

    private init(owner: String, transport: any HTTPTransport) {
        self.owner = owner
        self.transport = transport
    }

    public static func connectedPhone(
        address: GatewayAddress, account: String, provider: String, gatewayID: String,
        transport: any HTTPTransport, session: URLSession
    ) async throws -> AppModel {
        made += 1
        return AppModel(
            owner: [address.origin, provider, account, gatewayID].joined(separator: " "), transport: transport)
    }
}
