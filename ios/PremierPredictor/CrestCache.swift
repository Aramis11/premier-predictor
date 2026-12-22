import SwiftUI
import UIKit

/// Descarga los escudos una sola vez y los guarda en disco (Caches) y memoria.
@MainActor
final class CrestCache {
    static let shared = CrestCache()

    private var memory: [URL: UIImage] = [:]
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("crests")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func cached(_ url: URL) -> UIImage? {
        if let img = memory[url] { return img }
        if let data = try? Data(contentsOf: file(for: url)), let img = UIImage(data: data) {
            memory[url] = img
            return img
        }
        return nil
    }

    func load(_ url: URL) async -> UIImage? {
        if let img = cached(url) { return img }
        if let task = inFlight[url] { return await task.value }
        let target = file(for: url)
        let task = Task<UIImage?, Never> {
            guard let (data, resp) = try? await URLSession.shared.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = UIImage(data: data) else { return nil }
            try? data.write(to: target, options: .atomic)
            return img
        }
        inFlight[url] = task
        let img = await task.value
        inFlight[url] = nil
        if let img { memory[url] = img }
        return img
    }

    private func file(for url: URL) -> URL {
        dir.appendingPathComponent(url.lastPathComponent)
    }
}
