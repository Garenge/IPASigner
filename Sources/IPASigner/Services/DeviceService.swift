import Foundation

public enum DeviceService {
    public static func listConnectedDevices() async throws -> [ConnectedDevice] {
        let tmpJSON = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPASigner_devices_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpJSON) }

        _ = try await ShellRunner.runChecked(
            "/usr/bin/xcrun",
            arguments: ["devicectl", "list", "devices", "--json-output", tmpJSON.path]
        )

        let data = try Data(contentsOf: tmpJSON)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let devices = result["devices"] as? [[String: Any]] else {
            return []
        }

        var connected: [ConnectedDevice] = []
        for dev in devices {
            let connProps = dev["connectionProperties"] as? [String: Any]
            let tunnelState = connProps?["tunnelState"] as? String ?? ""
            let transportType = connProps?["transportType"] as? String ?? ""
            guard tunnelState == "connected" || !transportType.isEmpty else { continue }

            let deviceProps = dev["deviceProperties"] as? [String: Any]
            let hwProps = dev["hardwareProperties"] as? [String: Any]
            let platform = hwProps?["platform"] as? String ?? ""
            if !platform.isEmpty && platform != "iOS" && platform != "iPadOS" {
                continue
            }

            let identifier = (dev["identifier"] as? String)
                ?? (hwProps?["udid"] as? String)
                ?? ""
            guard !identifier.isEmpty else { continue }

            let name = deviceProps?["name"] as? String ?? "iOS Device"
            let model = hwProps?["marketingName"] as? String
                ?? hwProps?["productType"] as? String
                ?? "iPhone"
            let osVersion = deviceProps?["osVersionNumber"] as? String ?? ""

            connected.append(ConnectedDevice(
                identifier: identifier,
                name: name,
                model: model,
                osVersion: osVersion
            ))
        }
        return connected
    }

    public static func install(ipaURL: URL, to device: ConnectedDevice) async throws -> String {
        let result = try await ShellRunner.runChecked(
            "/usr/bin/xcrun",
            arguments: ["devicectl", "device", "install", "app", "--device", device.identifier, ipaURL.path]
        )
        return result.combinedOutput
    }
}
