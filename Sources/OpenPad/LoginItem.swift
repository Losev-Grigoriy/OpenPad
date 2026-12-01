import Foundation
import ServiceManagement

enum LoginItem {
    static let agentLabel = "local.openpad.launcher.autostart"
    static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled || FileManager.default.fileExists(atPath: agentURL.path)
    }

    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: return L("Включён (объект входа)")
        case .requiresApproval: return L("Ждёт разрешения в «Системные настройки → Основные → Объекты входа»")
        default:
            return FileManager.default.fileExists(atPath: agentURL.path) ? L("Включён (агент запуска)") : L("Выключен")
        }
    }

    static func apply(_ on: Bool) {
        let service = SMAppService.mainApp
        if on {
            if service.status == .enabled { removeAgent(); return }
            do {
                try service.register()
                Log.write("Автозапуск: объект входа зарегистрирован (\(service.status.rawValue))")
                if service.status == .enabled { removeAgent(); return }
            } catch {
                Log.write("Автозапуск: SMAppService не сработал — \(error.localizedDescription)")
            }
            if service.status != .enabled { installAgent() }
        } else {
            if service.status == .enabled || service.status == .requiresApproval {
                try? service.unregister()
            }
            removeAgent()
            Log.write("Автозапуск выключен")
        }
    }

    private static func installAgent() {
        let appPath = Bundle.main.bundlePath
        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": ["/usr/bin/open", "-g", "-a", appPath, "--args", "--login"],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]
        do {
            try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agentURL, options: .atomic)
            Log.write("Автозапуск: установлен агент запуска \(agentURL.path)")
        } catch {
            Log.write("Автозапуск: не удалось создать агент — \(error.localizedDescription)")
        }
    }

    private static func removeAgent() {
        if FileManager.default.fileExists(atPath: agentURL.path) {
            try? FileManager.default.removeItem(at: agentURL)
        }
    }
}
