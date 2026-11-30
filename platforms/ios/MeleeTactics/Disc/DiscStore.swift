// SPDX-License-Identifier: GPL-3.0-or-later
// The player's own Melee disc. The first launch asks for it, the app keeps a
// copy in its own storage (as the page keeps one in the browser's), and later
// launches go straight into the game. Nothing from the disc ships with the
// app or leaves the device.
import Foundation

enum DiscError: LocalizedError {
    case notMelee
    case unreadable(String)
    case noSpace

    var errorDescription: String? {
        switch self {
        case .notMelee: return "That is not a Super Smash Bros. Melee (GALE01) disc image."
        case .unreadable(let why): return "The disc could not be read: \(why)"
        case .noSpace: return "There is not enough free space on this device for the disc."
        }
    }
}

enum DiscStore {
    /// Plain images are checked here; the compressed ones nod reads are
    /// checked by the game when it opens them.
    static let extensions = ["iso", "gcm", "ciso", "rvz", "gcz", "wbfs"]

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Disc", isDirectory: true)
    }

    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// The remembered disc, or one dropped into the app's folder in Files or
    /// Finder; nil when there is none.
    static func remembered() -> URL? {
        if Settings.forgetDisc {
            forget()
            Settings.forgetDisc = false
            return nil
        }
        let fm = FileManager.default
        if let name = try? String(contentsOf: folder.appendingPathComponent("done"), encoding: .utf8),
           case let disc = folder.appendingPathComponent(name), fm.fileExists(atPath: disc.path), isMelee(disc) != false {
            return disc
        }
        let dropped = (try? fm.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []
        return dropped.first { extensions.contains($0.pathExtension.lowercased()) && isMelee($0) != false }
    }

    static func forget() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// True for a GALE01 image, false for something else, nil when this kind
    /// of file cannot be checked without nod (a compressed image).
    static func isMelee(_ url: URL) -> Bool? {
        guard ["iso", "gcm"].contains(url.pathExtension.lowercased()) else { return nil }
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: 6)) == Data("GALE01".utf8)
    }

    /// Copy a disc the player chose into the app's storage, reporting progress
    /// (0...1) on the main thread. The copy is written whole before it counts.
    static func remember(_ source: URL, progress: @escaping (Double) -> Void,
                         done: @escaping (Result<URL, Error>) -> Void) {
        let scoped = source.startAccessingSecurityScopedResource()
        let finish = { (result: Result<URL, Error>) in
            if scoped { source.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async { done(result) }
        }
        if isMelee(source) == false {
            finish(.failure(DiscError.notMelee))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            do {
                let size = (try source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let free = (try? folder.deletingLastPathComponent()
                    .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    .volumeAvailableCapacityForImportantUsage) ?? Int64.max
                if Int64(size) + 64 << 20 > free {
                    throw DiscError.noSpace
                }
                forget()
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let name = "melee." + source.pathExtension.lowercased()
                let target = folder.appendingPathComponent(name)
                try copy(source, to: target, size: size, progress: progress)
                // 1.4 GB the player can import again: not for iCloud backups.
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var folderURL = folder
                try folderURL.setResourceValues(values)
                try name.write(to: folder.appendingPathComponent("done"), atomically: true, encoding: .utf8)
                finish(.success(target))
            } catch let error as DiscError {
                finish(.failure(error))
            } catch {
                finish(.failure(DiscError.unreadable(error.localizedDescription)))
            }
        }
    }

    private static func copy(_ source: URL, to target: URL, size: Int, progress: @escaping (Double) -> Void) throws {
        FileManager.default.createFile(atPath: target.path, contents: nil)
        let input = try FileHandle(forReadingFrom: source)
        let output = try FileHandle(forWritingTo: target)
        defer {
            try? input.close()
            try? output.close()
        }
        var copied = 0
        while let chunk = try input.read(upToCount: 8 << 20), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
            copied += chunk.count
            let fraction = size > 0 ? Double(copied) / Double(size) : 0
            DispatchQueue.main.async { progress(fraction) }
        }
    }
}
