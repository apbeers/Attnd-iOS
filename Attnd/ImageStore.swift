// ImageStore.swift
// Attnd (app and App Clip)
//
// API-007 offline images: `ImageStore` (the files on disk and their downloads, the one image
// loader; moved out of AppState.swift on Dec 2, 2026) and `ImageMemoryCache` (decoded images).
// Images are public (Cloudinary / Google), so they don't go through APIClient (no auth, request
// id or attestation): this file is the arch rule `network-in-api-client`'s one image exception.

import Foundation
import UIKit

// MARK: - Offline images (API-007)

/// Location images, the event logo and the flyer (image or PDF), on disk in
/// `Application Support/attnd-images/<sha256(url)>.<ext>` (see `MediaCache` for the rules).
/// Application Support for the same reason as `EventStore`: Caches can be purged right when
/// the attendee is offline at the venue. Excluded from backups; capped at 300 MB.
///
/// `sync` prefetches everything the current bundle references (4 downloads at a time), and
/// only after all of them were attempted deletes files the bundle no longer references. A
/// failed download keeps the old file. Views load through `data(for:)` (disk first, then the
/// network, stored for next time). `removeAll` (leave / switch) bumps a generation so
/// downloads that were already running never land in the emptied directory.
actor ImageStore {
    static let shared = ImageStore()

    private let directory: URL?
    private let session: URLSession
    private var generation = 0
    /// The newest prefetch; an older one skips pruning so it can't delete the newer set.
    private var latestSync: UUID?
    private var inflight: [URL: (id: UUID, task: Task<Bool, Never>)] = [:]
    /// URLs that turned out larger than `MediaCache.maxFileBytes`, not retried this session.
    private var tooLarge: Set<URL> = []

    init(directoryName: String = "attnd-images") {
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(directoryName, isDirectory: true)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    private func fileURL(for url: URL) -> URL? {
        directory?.appendingPathComponent(MediaCache.fileName(for: url))
    }

    /// The cached bytes for `url`, without touching the network.
    func cachedData(for url: URL) -> Data? {
        guard let file = fileURL(for: url) else { return nil }
        return try? Data(contentsOf: file, options: .mappedIfSafe)
    }

    /// Disk first; otherwise downloads (and keeps) the file. nil when neither works or the
    /// file is too large to cache.
    func data(for url: URL) async -> Data? {
        // API-031: live Google photos only through the HTTP cache (their `max-age`), no file.
        if MediaCache.isLivePlacePhoto(url) {
            return await Self.httpCached(url)
        }
        if let data = cachedData(for: url) { return data }
        _ = await fetch(url)
        return cachedData(for: url)
    }

    /// Prefetches `urls`, then prunes. Returns false when something referenced could not be
    /// fetched (offline, server error), so the caller can try again later.
    func sync(_ urls: [URL]) async -> Bool {
        guard let directory else { return false }
        let token = UUID()
        latestSync = token
        let startGeneration = generation
        let files = Dictionary(listFiles().map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let total = files.values.reduce(0) { $0 + $1.bytes }
        let now = Date.now
        let todo = urls.filter { url in
            !tooLarge.contains(url)
                && MediaCache.needsDownload(existing: files[MediaCache.fileName(for: url)], now: now)
        }
        var allFetched = true
        let started = ContinuousClock.now
        await withTaskGroup(of: Bool.self) { group in
            var running = 0
            for url in todo {
                guard !Task.isCancelled, generation == startGeneration else { break }
                let isNew = files[MediaCache.fileName(for: url)] == nil
                // Over budget: keep re-checking what we have, but don't add new files.
                // (The budget is checked against the size at the start; pruning below
                // enforces it exactly once the downloads are done.)
                if isNew, total >= MediaCache.maxTotalBytes { allFetched = false; continue }
                if running >= MediaCache.maxConcurrentDownloads {
                    if await group.next() == false { allFetched = false }
                    running -= 1
                }
                running += 1
                group.addTask { await self.fetch(url) }
            }
            for await ok in group where !ok { allFetched = false }
        }
        guard !Task.isCancelled, generation == startGeneration, latestSync == token else { return false }
        // Prune: unreferenced files, then the largest referenced ones while over budget.
        let referenced = Set(urls.map(MediaCache.fileName(for:)))
        for name in MediaCache.filesToDelete(listFiles(), referenced: referenced) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        let missing = urls.contains { url in
            guard !tooLarge.contains(url), let file = fileURL(for: url) else { return false }
            return !FileManager.default.fileExists(atPath: file.path)
        }
        AppLog.debug(.storageImagesPrefetch, "Images: \(urls.count) referenced, \(todo.count) fetched", [
            "total": .int(urls.count), "fetched": .int(todo.count), "failed": .int(allFetched && !missing ? 0 : 1),
            "ms": .int((ContinuousClock.now - started).wholeMilliseconds),
        ])
        return allFetched && !missing
    }

    /// Deletes every cached file (leave / switch events).
    func removeAll() {
        generation += 1
        latestSync = nil
        inflight = [:]
        tooLarge = []
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// A session that honours HTTP caching (memory + a small disk URLCache, as the system keeps
    /// it), for content that may only be cached as the server's headers allow.
    private static let httpCachingSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 40 * 1024 * 1024)
        return URLSession(configuration: config)
    }()

    static func httpCached(_ url: URL) async -> Data? {
        guard let (data, response) = try? await httpCachingSession.data(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    // MARK: Downloads

    /// One download per URL at a time; prefetch and views share it.
    private func fetch(_ url: URL) async -> Bool {
        if let existing = inflight[url] { return await existing.task.value }
        let id = UUID()
        let startGeneration = generation
        let task = Task { await self.download(url, generation: startGeneration) }
        inflight[url] = (id, task)
        let ok = await task.value
        if inflight[url]?.id == id { inflight[url] = nil }
        return ok
    }

    private func download(_ url: URL, generation startGeneration: Int) async -> Bool {
        guard let directory, let destination = fileURL(for: url) else { return false }
        let temporary: URL
        let response: URLResponse
        do {
            (temporary, response) = try await session.download(from: url)
        } catch {
            AppLog.warning(.netImageFailed, "Image download failed", [
                "error": .string((error as? URLError).map(LogRedaction.urlErrorKind) ?? "other"), "status": 0,
            ])
            return false
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            AppLog.warning(.netImageFailed, "Image download failed (\((response as? HTTPURLResponse)?.statusCode ?? 0))",
                           ["error": "http", "status": .int((response as? HTTPURLResponse)?.statusCode ?? 0)])
            return false
        }
        let bytes = (try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard bytes > 0 else { return false }
        guard bytes <= MediaCache.maxFileBytes else {
            tooLarge.insert(url)
            return false
        }
        // Left or switched events while downloading: don't repopulate the emptied cache.
        guard generation == startGeneration else { return false }
        StorageDirectory.prepare(directory)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
            return true
        } catch {
            // The image is shown from memory and fetched again next time.
            AppLog.caught(error, .storage, "image_store", level: .warning)
            return false
        }
    }

    private func listFiles() -> [MediaCache.CachedFile] {
        guard let directory else { return [] }
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return MediaCache.CachedFile(
                name: url.lastPathComponent,
                bytes: values.fileSize ?? 0,
                modified: values.contentModificationDate ?? .distantPast
            )
        }
    }
}

/// Decoded images in memory (NSCache is thread-safe), so lists scroll without re-decoding.
final class ImageMemoryCache: @unchecked Sendable {
    static let shared = ImageMemoryCache()

    private let cache = NSCache<NSURL, UIImage>()

    init() {
        cache.totalCostLimit = 96 * 1024 * 1024
    }

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func insert(_ image: UIImage, for url: URL) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: url as NSURL, cost: cost)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
