import Foundation
import Observation

struct StockPosition: Codable, Hashable {
    var shares: Double
    var cost: Double
}

@MainActor
@Observable
final class StockStore {
    /// 工具和界面共用一份，避免「助手记了持仓、页面还是旧的」
    static let shared = StockStore()

    private static let storageKey = "stock.watchlist.v1"
    private static let positionsKey = "stock.positions.v1"

    private(set) var codes: [String]
    private(set) var positions: [String: StockPosition]

    init() {
        codes = UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? []
        if let data = UserDefaults.standard.data(forKey: Self.positionsKey),
           let saved = try? JSONDecoder().decode([String: StockPosition].self, from: data) {
            positions = saved
        } else {
            positions = [:]
        }
    }

    func position(for code: String) -> StockPosition? {
        positions[code]
    }

    func setPosition(_ position: StockPosition, for code: String) {
        positions[code] = position
        savePositions()
    }

    func removePosition(for code: String) {
        positions.removeValue(forKey: code)
        savePositions()
    }

    private func savePositions() {
        guard let data = try? JSONEncoder().encode(positions) else { return }
        UserDefaults.standard.set(data, forKey: Self.positionsKey)
    }

    var isEmpty: Bool { codes.isEmpty }

    /// 返回 nil 表示加成功，否则是给用户看的错误
    func add(_ input: String) -> String? {
        guard let code = StockService.normalize(input) else { return StockError.badCode.errorDescription }
        guard !codes.contains(code) else { return "已经在自选里了" }
        codes.append(code)
        save()
        return nil
    }

    func remove(_ code: String) {
        codes.removeAll { $0 == code }
        save()
    }

    private func save() {
        UserDefaults.standard.set(codes, forKey: Self.storageKey)
    }
}
