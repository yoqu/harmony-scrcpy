import Foundation

/// A connected HarmonyOS device as reported by `hdc list targets`.
public struct Device: Identifiable, Hashable, Sendable {
    public let serial: String
    public var model: String?
    public var brand: String?
    public var displaySize: DisplaySize?

    public var id: String { serial }

    public init(serial: String, model: String? = nil, brand: String? = nil, displaySize: DisplaySize? = nil) {
        self.serial = serial
        self.model = model
        self.brand = brand
        self.displaySize = displaySize
    }

    public var displayName: String {
        if let model, !model.isEmpty {
            return "\(model) (\(serial))"
        }
        return serial
    }
}
