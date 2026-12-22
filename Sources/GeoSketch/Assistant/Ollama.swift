import Foundation

/// 本机的 Ollama：看它在不在运行、装了哪些模型，不用用户自己填
enum Ollama {
    static let base = "http://localhost:11434"
    /// 每次对话要的上下文长度。默认只有几千，装不下构造脚本的说明，模型会“忘掉”怎么画
    static let context = 32768

    struct Model: Equatable, Codable {
        var name: String
        /// 参数量，例如 8.2B
        var size: String
        /// 会不会调用工具（不会就画不了图）、能不能看图；旧版 Ollama 不说，为 nil
        var tools: Bool?
        var vision: Bool?

        /// 列表里的说明
        var note: String {
            [size.isEmpty ? nil : size, tools == false ? "不能作图" : nil, vision == true ? "能看图" : nil].compactMap { $0 }.joined(separator: "，")
        }
    }

    enum State: Equatable {
        case checking
        /// 装了但没运行，或者没装
        case off
        case on([Model])

        var models: [Model] { if case .on(let m) = self { return m } else { return [] } }

        /// 设置页里显示的一句话
        var text: String {
            switch self {
            case .checking: return "正在找本机的 Ollama…"
            case .off: return "没有找到正在运行的 Ollama。装好以后打开它，再点“重新检测”。"
            case .on(let m) where m.isEmpty: return "Ollama 在运行，但还没有下载模型。在终端里运行 ollama pull qwen3，再点“重新检测”。"
            case .on(let m) where !m.contains { $0.tools != false }: return "Ollama 在运行，但现有的 \(m.count) 个模型都不会调用工具，画不了图。可以在终端里运行 ollama pull qwen3。"
            case .on(let m): return "Ollama 在运行，有 \(m.count) 个模型"
            }
        }
        var bad: Bool {
            switch self { case .checking: return false; case .off: return true; case .on(let m): return !m.contains { $0.tools != false } }
        }
    }

    /// /api/tags 的回答
    static func parseTags(_ data: Data) -> [Model]? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = d["models"] as? [[String: Any]] else { return nil }
        return list.compactMap { m in
            guard let name = m["name"] as? String else { return nil }
            return Model(name: name, size: (m["details"] as? [String: Any])?["parameter_size"] as? String ?? "")
        }
    }

    /// /api/show 的回答：capabilities 里有 tools、vision
    static func apply(_ data: Data, to m: inout Model) {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let can = d["capabilities"] as? [String] else { return }
        m.tools = can.contains("tools")
        m.vision = can.contains("vision")
    }

    /// 能作图的排前面，其余按名字
    static func sorted(_ m: [Model]) -> [Model] {
        m.sorted { a, b in (a.tools == false ? 1 : 0, a.name) < (b.tools == false ? 1 : 0, b.name) }
    }

    /// 该默认用哪个：已经填的还在就不动，否则取第一个能作图的
    static func pick(_ current: String, from models: [Model]) -> Model? {
        if models.contains(where: { $0.name == current || $0.name == current + ":latest" }) { return nil }
        return models.first { $0.tools == true } ?? models.first { $0.tools == nil }
    }
}

extension AIConfig {
    /// 检测到 Ollama 以后补上模型；用户填过的、还在的不动
    mutating func adopt(_ models: [Ollama.Model]) {
        guard provider == "ollama", let m = Ollama.pick(entry.model, from: models) else { return }
        entry.model = m.name
        entry.vision = m.vision == true
    }
}
