import Foundation
import Darwin
import UIKit

// MARK: - Models

struct InstalledApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let containerPath: String
    let version: String
    let icon: UIImage?

    var id: String { bundleID }
    var displayName: String {
        AppDisplayNamePolicy.resolve(bundleID: bundleID, candidates: [name])
    }

    static func == (lhs: InstalledApp, rhs: InstalledApp) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct FileEntry: Identifiable, Hashable {
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int64

    var id: String { path }
    var sizeText: String {
        if isDirectory { return "—" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

// MARK: - Store

enum ContainerStore {
    static let appDataRoot = "/var/mobile/Containers/Data/Application"
    static let systemDataRoot = "/var/mobile/Containers/Data/System"
    private static var shouldUseBadQuery: Bool {
        !shouldUseWorseQuery && ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    }
    static var shouldUseWorseQuery: Bool {
        let v = AppInfo.versionTuple
        return ExploitSupportPolicy.usesWorseQuery(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
    }
    private static let applicationBundleRoots: [(path: String, nested: Bool)] = [
        ("/var/containers/Bundle/Application", true),
        ("/Applications", false),
        ("/System/Applications", false)
    ]
    static let researchAppIdentifiers = [
        "com.apple.mobilesafari", "com.apple.mobilenotes", "com.apple.Maps",
        "com.apple.facetime", "com.apple.iBooks", "com.apple.podcasts",
        "com.apple.PosterBoard", "com.apple.mobilemail", "com.apple.weather",
        "com.apple.camera", "com.apple.Health", "com.apple.Fitness",
        "com.apple.tips", "com.apple.Passbook", "com.apple.reminders",
        "com.apple.stocks", "com.apple.news", "com.apple.Home", "com.apple.tv",
        "com.apple.shortcuts", "com.apple.freeform", "com.apple.calculator",
        "com.apple.MobileSMS", "com.apple.InCallService", "com.apple.Preferences",
        "com.apple.springboard", "com.apple.Photos", "com.apple.AppStore",
        "com.apple.Music", "com.apple.Bridge", "com.apple.Clock",
        "com.apple.VoiceMemos", "com.apple.Translate", "com.apple.measure",
        "com.apple.compass", "com.apple.Magnifier", "com.apple.DocumentsApp"
    ]

    static func resolveAppContainerPath(bundleID: String) -> String? {
        guard (try? PatchPathValidator.canonicalBundleIdentifier(bundleID)) == bundleID else {
            return nil
        }
        // One database read names the container. Do not grant every UUID
        // looking for a single bundle id.
        if let mapped = applicationContainerPathFromLaunchServices(bundleID),
           isApplicationContainerPath(mapped) {
            log("patch: LaunchServices store resolved \(bundleID) -> \(mapped)")
            return mapped
        }
        if shouldUseWorseQuery {
            if let indexed = indexedContainerPath(bundleID: bundleID) {
                log("patch: container index resolved \(bundleID) -> \(indexed)")
                return indexed
            }
            // Erosion never grants the Application root. The kernel refuses
            // a token for that directory (-6). Grant each UUID container.
            if let scanned = resolveAppContainerPathByMetadataScan(bundleID: bundleID) {
                log("patch: worse_query resolved \(bundleID) -> \(scanned)")
                return scanned
            }
            log("patch: worse_query could not resolve \(bundleID)")
            return nil
        }
        var lookupError: NSString?
        if let path = MCMActivateContainerPath(2, bundleID, false, &lookupError),
           isApplicationContainerPath(path) {
            log("patch: MHA-C2 resolved \(bundleID)")
            return path
        }
        let detail = lookupError.map(String.init) ?? "unavailable"
        log("patch: MHA-C2 could not resolve \(bundleID), detail=\(detail)")

        // Fallback for iOS builds where MCM refuses to hand out sandbox
        // tokens (e.g. iOS 18.1.x): scan the app-data root with the inode
        // walk and read each container's MCM metadata plist directly. The
        // raw reads only succeed when the sandbox escape is active.
        if let scanned = resolveAppContainerPathByMetadataScan(bundleID: bundleID) {
            log("patch: filesystem metadata scan resolved \(bundleID)")
            return scanned
        }
        return nil
    }

    static func resolveAppContainerPathByMetadataScan(bundleID: String) -> String? {
        // iOS < 26: kernel R/W is enough, no need to require full sandbox escape
        // iOS >= 26: with worse_query, container scan is possible on-device without kernel exploit
        if KernelExploit.requiresSandboxEscape, !KernelExploit.hasSandboxAccess(), !shouldUseWorseQuery {
            log("patch: metadata scan skipped — sandbox access not active")
            return nil
        }
        let dirs = shouldUseWorseQuery
            ? enumerateDirectories(path: appDataRoot)
            : enumerateDirectoriesWithTraversalGrant(path: appDataRoot)
        guard !dirs.isEmpty else {
            log("patch: metadata scan unavailable — no containers enumerated")
            return nil
        }
        var granted = 0
        var failed = 0
        for raw in dirs {
            guard UUID(uuidString: (raw as NSString).lastPathComponent) != nil else { continue }
            // fsgetpath and containermanagerd use /private/var. The inode list
            // strips that prefix, and a token for /var/... does not cover the
            // real directory, so every xattr read misses.
            let dir = shouldUseWorseQuery ? ContainerDiscoveryMerger.canonicalPath(raw) : raw
            if shouldUseWorseQuery {
                let handle = grantContainerAccess(dir)
                if handle < 0 {
                    failed += 1
                    continue
                }
                granted += 1
                let matched = containerMatches(dir, bundleID: bundleID)
                worse_query_release(handle)
                guard matched else { continue }
            } else {
                guard let metadata = readContainerMetadata(containerPath: dir),
                      metadata.bundleID == bundleID else { continue }
            }
            let canonical = ContainerDiscoveryMerger.canonicalPath(dir)
            guard isApplicationContainerPath(canonical) else { continue }
            log("patch: matched \(bundleID) granted=\(granted) failed=\(failed)")
            return canonical
        }
        if shouldUseWorseQuery {
            log("patch: no container matched \(bundleID) granted=\(granted) failed=\(failed) listed=\(dirs.count)")
        }
        return nil
    }

    // MARK: Primary — MobileInstallation / LSApplicationWorkspace

    static func installedAppsFromAPI() -> [InstalledApp] {
        let raw = installedAppInfo() as? [String: [String: Any]] ?? [:]
        var apps: [InstalledApp] = []
        var missingContainer = 0
        for (bundleID, info) in raw {
            var containerPath = info["container"] as? String ?? ""
            if containerPath.isEmpty {
                var lookupError: NSString?
                if let resolved = MCMActivateContainerPath(2, bundleID, false, &lookupError),
                   isApplicationContainerPath(resolved) {
                    containerPath = resolved
                } else {
                    missingContainer += 1
                }
            }
            // Skip entries we cannot browse — empty path is dropped by mergers anyway.
            guard !containerPath.isEmpty else { continue }
            apps.append(InstalledApp(
                bundleID: bundleID,
                name: info["name"] as? String ?? "",
                containerPath: containerPath,
                version: info["version"] as? String ?? "",
                icon: info["icon"] as? UIImage
            ))
        }
        log("browser: LS/API apps=\(apps.count) raw=\(raw.count) missingContainer=\(missingContainer)")
        return apps
    }

    static func applicationBundleMetadataCatalog() -> [String: ApplicationBundleMetadata] {
        var catalog: [String: ApplicationBundleMetadata] = [:]
        for root in applicationBundleRoots {
            for metadata in applicationBundleMetadata(at: root.path, nested: root.nested) {
                catalog[metadata.bundleID] = metadata
            }
        }
        log("browser: app-bundle metadata resolved \(catalog.count) names")
        return catalog
    }

    static func applyingBundleMetadata(
        to apps: [InstalledApp],
        catalog: [String: ApplicationBundleMetadata]
    ) -> [InstalledApp] {
        apps.map { app in
            guard let metadata = catalog[app.bundleID] else { return app }
            return InstalledApp(
                bundleID: app.bundleID,
                name: AppDisplayNamePolicy.resolve(
                    bundleID: app.bundleID,
                    candidates: [metadata.displayName, app.name]
                ),
                containerPath: app.containerPath,
                version: app.version.isEmpty ? metadata.version : app.version,
                icon: app.icon
            )
        }
    }

    static func dynamicAppIdentifiers() -> [String] {
        var enumerationError: NSString?
        let identifiers = MCMEnumerateIdentifiersForClass(2, 1_024, &enumerationError)
        let enumerationDetail = enumerationError.map { String($0) } ?? "none"
        log("browser: MCM class-2 identifiers=\(identifiers.count) detail=\(enumerationDetail)")
        return identifiers
    }

    static func installedAppsFromMCM(
        identifiers: [String]? = nil,
        bundleMetadata: [String: ApplicationBundleMetadata] = [:]
    ) -> [InstalledApp] {
        let identifiers = identifiers ?? dynamicAppIdentifiers()

        var apps: [InstalledApp] = []
        for (index, bundleID) in identifiers.enumerated() {
            var lookupError: NSString?
            guard let containerPath = MCMActivateContainerPath(2, bundleID, false, &lookupError) else {
                let lookupDetail = lookupError.map { String($0) } ?? "no path"
                if index < 3 { log("mcm[\(index)]: \(bundleID) -> \(lookupDetail)") }
                continue
            }
            if index < 3 { log("mcm[\(index)]: \(bundleID) -> \(containerPath)") }

            let rawInfo = appInfoForBundleID(bundleID) as? [String: Any] ?? [:]
            let metadata = bundleMetadata[bundleID]
            apps.append(InstalledApp(
                bundleID: bundleID,
                name: AppDisplayNamePolicy.resolve(
                    bundleID: bundleID,
                    candidates: [metadata?.displayName, rawInfo["name"] as? String]
                ),
                containerPath: containerPath,
                version: rawInfo["version"] as? String ?? metadata?.version ?? "",
                icon: rawInfo["icon"] as? UIImage
            ))
        }
        log("browser: MCM resolved \(apps.count)/\(identifiers.count) app paths")
        return apps
    }

    // MARK: LaunchServices store discovery

    static func installedAppsFromMHACandidates(
        identifiers: [String],
        bundleMetadata: [String: ApplicationBundleMetadata] = [:],
        progress: (([InstalledApp]) -> Void)? = nil
    ) -> [InstalledApp] {
        guard !identifiers.isEmpty else {
            log("browser: MHA catalog returned no bundle candidates")
            return []
        }

        var apps: [InstalledApp] = []
        for (index, bundleID) in identifiers.enumerated() {
            var lookupError: NSString?
            guard let containerPath = MCMActivateContainerPath(
                2,
                bundleID,
                false,
                &lookupError
            ),
                  isApplicationContainerPath(containerPath) else {
                if index < 3 {
                    let detail = lookupError.map { String($0) } ?? "invalid app-data path"
                    log("mha-candidate[\(index)]: \(bundleID) -> \(detail)")
                }
                continue
            }

            let rawInfo = appInfoForBundleID(bundleID) as? [String: Any] ?? [:]
            let metadata = bundleMetadata[bundleID]
            apps.append(InstalledApp(
                bundleID: bundleID,
                name: AppDisplayNamePolicy.resolve(
                    bundleID: bundleID,
                    candidates: [metadata?.displayName, rawInfo["name"] as? String]
                ),
                containerPath: containerPath,
                version: rawInfo["version"] as? String ?? metadata?.version ?? "",
                icon: rawInfo["icon"] as? UIImage
            ))
            if apps.count <= 5 {
                log("browser: MHA-C2 resolved \(bundleID) -> \(containerPath)")
            }
            if apps.count.isMultiple(of: 8) {
                progress?(apps)
            }
        }

        progress?(apps)
        log("browser: MHA-C2 resolved \(apps.count)/\(identifiers.count) bundle candidates")
        return apps
    }

    private static func applicationBundleMetadata(
        at rootPath: String,
        nested: Bool
    ) -> [ApplicationBundleMetadata] {
        let handle = grantContainerAccess(rootPath)
        defer {
            if handle >= 0 { bad_query_release(handle) }
        }

        let fileManager = FileManager.default
        guard let rootEntries = try? fileManager.contentsOfDirectory(atPath: rootPath) else {
            log("browser: app-bundle metadata unavailable root=\(rootPath) grant=\(handle)")
            return []
        }

        let bundlePaths: [String]
        if nested {
            bundlePaths = rootEntries.prefix(2_048).flatMap { entry -> [String] in
                guard UUID(uuidString: entry) != nil else { return [] }
                let containerPath = (rootPath as NSString).appendingPathComponent(entry)
                let children = (try? fileManager.contentsOfDirectory(atPath: containerPath)) ?? []
                return children.prefix(16).compactMap { child in
                    guard child.hasSuffix(".app") else { return nil }
                    return (containerPath as NSString).appendingPathComponent(child)
                }
            }
        } else {
            bundlePaths = rootEntries.prefix(2_048).compactMap { entry in
                guard entry.hasSuffix(".app") else { return nil }
                return (rootPath as NSString).appendingPathComponent(entry)
            }
        }

        return bundlePaths.compactMap { bundlePath in
            let infoPath = (bundlePath as NSString).appendingPathComponent("Info.plist")
            let infoSize = (try? fileManager.attributesOfItem(atPath: infoPath)[.size] as? NSNumber)?
                .int64Value ?? 0
            guard infoSize > 0, infoSize <= 2 * 1_024 * 1_024 else { return nil }
            guard let plistData = try? Data(contentsOf: URL(fileURLWithPath: infoPath)) else {
                return nil
            }
            return ApplicationBundleMetadataReader.metadata(
                from: plistData,
                localizedInfo: Bundle(path: bundlePath)?.localizedInfoDictionary
            )
        }
    }

    static func launchServicesStoreIdentifiers() -> [String] {
        if let snapshot = launchServicesSnapshot(), !snapshot.containerBundleIDs.isEmpty {
            var identifiers: [String] = []
            var seenIdentifiers = Set<String>()
            for bundleID in snapshot.containerBundleIDs.values where seenIdentifiers.insert(bundleID).inserted {
                guard ContainerBundleCandidateResolver.isValidBundleIdentifier(bundleID),
                      !bundleID.hasPrefix("group."),
                      !bundleID.hasPrefix("systemgroup."),
                      applicationContainerPath(forBundleID: bundleID, snapshot: snapshot) != nil else {
                    continue
                }
                identifiers.append(bundleID)
            }
            if !identifiers.isEmpty {
                log("browser: LaunchServices identifiers=\(identifiers.count) layout=\(snapshot.layoutLabel) (snapshot)")
                return identifiers
            }
        }

        var cachePaths: [String] = []
        var seenCachePaths = Set<String>()

        func addCachePath(_ rawPath: String) {
            let path = ContainerDiscoveryMerger.canonicalPath(rawPath)
            guard !path.isEmpty, seenCachePaths.insert(path).inserted else { return }
            cachePaths.append(path)
        }

        var leasedCachePaths = Set<String>()
        var serviceLookupError: NSString?
        if let servicePath = MCMActivateContainerPath(
            10,
            "com.apple.lsd",
            false,
            &serviceLookupError
        ) {
            let cachePath = (servicePath as NSString).appendingPathComponent("Library/Caches")
            addCachePath(cachePath)
            leasedCachePaths.insert(ContainerDiscoveryMerger.canonicalPath(cachePath))
        } else if shouldUseBadQuery {
            let detail = serviceLookupError.map { String($0) } ?? "no path"
            log("browser: MCM com.apple.lsd activation unavailable detail=\(detail)")
        }

        let traversedSystemDirectories = enumerateDirectoriesWithTraversalGrant(path: systemDataRoot)
        let systemDirectories = traversedSystemDirectories.isEmpty
            ? enumerateDirectories(path: systemDataRoot)
            : traversedSystemDirectories
        for directory in systemDirectories {
            // Attempt the raw metadata read even without a traversal grant:
            // it succeeds when the sandbox escape is active, which is the
            // only path left when MCM/bad_query grants are denied.
            guard readContainerMetadata(containerPath: directory)?.bundleID == "com.apple.lsd" else {
                continue
            }
            addCachePath((directory as NSString).appendingPathComponent("Library/Caches"))
        }

        // Older and Simulator layouts keep the same store outside the MCM
        // service-container layout. They are harmless fallbacks on device.
        addCachePath("/var/db/lsd")
        addCachePath("/var/mobile/Library/Caches")

        var identifiers: [String] = []
        var seenIdentifiers = Set<String>()
        let maximumCandidateCount = 65_536

        for cachePath in cachePaths where identifiers.count < maximumCandidateCount {
            let hasLease = leasedCachePaths.contains(
                ContainerDiscoveryMerger.canonicalPath(cachePath)
            )
            let handle: Int64
            if hasLease || (!shouldUseBadQuery && !shouldUseWorseQuery) {
                handle = -1
            } else {
                handle = grantContainerAccess(cachePath)
                if handle < 0 {
                    log("browser: LaunchServices traversal grant failed \(cachePath) -> \(handle)")
                    continue
                }
            }
            defer {
                if handle >= 0 { bad_query_release(handle) }
            }

            let names = (try? FileManager.default.contentsOfDirectory(atPath: cachePath)) ?? []
            for name in names where identifiers.count < maximumCandidateCount {
                guard name.hasPrefix("com.apple.LaunchServices-"),
                      name.hasSuffix("-v2.csstore") else {
                    continue
                }
                let storePath = (cachePath as NSString).appendingPathComponent(name)
                guard let size = (try? FileManager.default.attributesOfItem(atPath: storePath)[.size]) as? NSNumber,
                      size.uint64Value > 0,
                      size.uint64Value <= 64 * 1_024 * 1_024,
                      let data = try? Data(contentsOf: URL(fileURLWithPath: storePath), options: .mappedIfSafe) else {
                    continue
                }
                let remaining = maximumCandidateCount - identifiers.count
                let extracted = LaunchServicesCandidateExtractor.identifiers(from: data, limit: remaining)
                for identifier in extracted where seenIdentifiers.insert(identifier).inserted {
                    identifiers.append(identifier)
                }
                log("browser: LaunchServices store \(name) bytes=\(data.count) candidates=\(identifiers.count)")
            }
        }

        log("browser: LaunchServices store total candidates=\(identifiers.count)")
        return identifiers
    }

    static func isApplicationContainerPath(_ path: String) -> Bool {
        let canonicalRoot = ContainerDiscoveryMerger.canonicalPath(appDataRoot)
        let canonicalPath = ContainerDiscoveryMerger.canonicalPath(path)
        guard canonicalPath.hasPrefix(canonicalRoot + "/") else { return false }
        return UUID(uuidString: (canonicalPath as NSString).lastPathComponent) != nil
    }


    // MARK: LaunchServices catalog
    //
    // Same fast path as 3106: parse lsd's CSStore once (LaunchServicesStore,
    // a Swift port of WQ Files' WQLaunchServices.m, GPL-3.0-or-later) and
    // keep a compact JSON catalog. Listing apps does not walk or grant
    // every data container. A grant happens only when one container is opened.

    private struct LaunchServicesStoreCandidate {
        let url: URL
        let parentPath: String
        let modifiedAt: Date
        let size: Int
    }

    private static let launchServicesSnapshotLock = NSLock()
    private static let launchServicesCatalogLock = NSLock()
    private static var launchServicesSnapshotCache: (signature: String, snapshot: LaunchServicesSnapshot?)?
    private static var launchServicesActiveCandidate: LaunchServicesStoreCandidate?
    private static var launchServicesSnapshotMissAt: Date?
    private static let launchServicesSnapshotMissRetry: TimeInterval = 60
    private static let launchServicesStorePathKey = "browser.launchServicesStorePath"

    private static var needsContainerGrant: Bool {
        shouldUseBadQuery || shouldUseWorseQuery
    }

    private static func releaseContainerGrant(_ handle: Int64) {
        guard handle > 0 else { return }
        if shouldUseWorseQuery {
            worse_query_release(handle)
        } else {
            bad_query_release(handle)
        }
    }

    /// Drops the in-memory snapshot and the on-disk catalog. The refresh
    /// button calls this so a rebuilt LaunchServices store is picked up.
    static func refreshLaunchServicesSnapshot() {
        launchServicesSnapshotLock.lock()
        launchServicesSnapshotCache = nil
        launchServicesActiveCandidate = nil
        launchServicesSnapshotMissAt = nil
        launchServicesSnapshotLock.unlock()

        launchServicesCatalogLock.lock()
        ContainerCatalogCache.clear()
        UserDefaults.standard.removeObject(forKey: launchServicesStorePathKey)
        launchServicesCatalogLock.unlock()
    }

    static func launchServicesSnapshot() -> LaunchServicesSnapshot? {
        launchServicesSnapshotLock.lock()
        defer { launchServicesSnapshotLock.unlock() }

        let now = Date()
        if launchServicesSnapshotCache == nil,
           let missAt = launchServicesSnapshotMissAt,
           now.timeIntervalSince(missAt) < launchServicesSnapshotMissRetry {
            return nil
        }

        let candidates = launchServicesStoreCandidates()
        guard let newest = candidates.max(by: { left, right in
            if left.modifiedAt != right.modifiedAt {
                return left.modifiedAt < right.modifiedAt
            }
            return left.size < right.size
        }) else {
            launchServicesSnapshotCache = nil
            launchServicesActiveCandidate = nil
            launchServicesSnapshotMissAt = now
            log("browser: LaunchServices store not found")
            return nil
        }
        launchServicesActiveCandidate = newest

        let signature = "\(newest.url.path)|\(newest.size)|\(newest.modifiedAt.timeIntervalSince1970)"
        if let cached = launchServicesSnapshotCache, cached.signature == signature {
            return cached.snapshot
        }

        let handle = needsContainerGrant ? grantContainerAccess(newest.parentPath) : -1
        defer { releaseContainerGrant(handle) }
        guard let data = try? Data(contentsOf: newest.url, options: .mappedIfSafe),
              data.count <= LaunchServicesStore.maximumStoreBytes else {
            log("browser: LaunchServices store read failed \(newest.url.lastPathComponent)")
            launchServicesSnapshotCache = (signature, nil)
            return nil
        }
        guard let snapshot = LaunchServicesStore.parse(data) else {
            log("browser: LaunchServices store parse failed \(newest.url.lastPathComponent) bytes=\(data.count)")
            launchServicesSnapshotCache = (signature, nil)
            return nil
        }

        launchServicesSnapshotCache = (signature, snapshot)
        launchServicesSnapshotMissAt = nil
        log("browser: LaunchServices layout=\(snapshot.layoutLabel) containers=\(snapshot.mappedContainerCount) names=\(snapshot.decodedNameCount) bytes=\(data.count)")
        return snapshot
    }

    private static func activeLaunchServicesStoreCandidate() -> LaunchServicesStoreCandidate? {
        launchServicesSnapshotLock.lock()
        defer { launchServicesSnapshotLock.unlock() }
        return launchServicesActiveCandidate
    }

    private static func launchServicesStoreCandidate(at path: String) -> LaunchServicesStoreCandidate? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let sizeNumber = attributes[.size] as? NSNumber,
              sizeNumber.intValue >= LaunchServicesStore.minimumStoreBytes,
              sizeNumber.intValue <= LaunchServicesStore.maximumStoreBytes,
              let modifiedAt = attributes[.modificationDate] as? Date,
              let headerHandle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return nil
        }
        let magic = (try? headerHandle.read(upToCount: 4)) ?? Data()
        try? headerHandle.close()
        guard magic == Data([0x62, 0x64, 0x73, 0x6c]) else { return nil }
        return LaunchServicesStoreCandidate(
            url: URL(fileURLWithPath: path),
            parentPath: (path as NSString).deletingLastPathComponent,
            modifiedAt: modifiedAt,
            size: sizeNumber.intValue
        )
    }

    /// Stat a previously found store. Grants its parent once so the compact
    /// catalog can be reused across launches without parsing the database again.
    private static func rememberedLaunchServicesStoreCandidate() -> LaunchServicesStoreCandidate? {
        guard let path = UserDefaults.standard.string(forKey: launchServicesStorePathKey) else {
            return nil
        }
        let parent = (path as NSString).deletingLastPathComponent
        let handle = needsContainerGrant ? grantContainerAccess(parent) : -1
        defer { releaseContainerGrant(handle) }
        if let candidate = launchServicesStoreCandidate(at: path) {
            return candidate
        }
        // Grant succeeded and the path is visible, but it is no longer a store.
        if handle >= 0 || FileManager.default.fileExists(atPath: path) {
            UserDefaults.standard.removeObject(forKey: launchServicesStorePathKey)
        }
        return nil
    }

    private static func launchServicesStoreCandidates() -> [LaunchServicesStoreCandidate] {
        if let remembered = rememberedLaunchServicesStoreCandidate() {
            return [remembered]
        }

        var candidates: [LaunchServicesStoreCandidate] = []
        var visited = Set<String>()

        func inspectDirectory(_ rawPath: String) {
            let directory = ContainerDiscoveryMerger.canonicalPath(rawPath)
            guard !directory.isEmpty, visited.insert(directory).inserted else { return }

            let handle = needsContainerGrant ? grantContainerAccess(directory) : -1
            defer { releaseContainerGrant(handle) }

            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
            for name in names where name.hasPrefix("com.apple.LaunchServices-") && name.hasSuffix(".csstore") {
                let path = (directory as NSString).appendingPathComponent(name)
                guard let candidate = launchServicesStoreCandidate(at: path) else { continue }
                candidates.append(candidate)
            }
        }

        let daemonRoots = [
            "/var/mobile/Containers/Data/InternalDaemon",
            systemDataRoot,
        ]
        for root in daemonRoots {
            var containers = enumerateDirectoriesWithTraversalGrant(path: root)
            if containers.isEmpty {
                containers = enumerateDirectories(path: root)
            }
            for container in containers {
                inspectDirectory((container as NSString).appendingPathComponent("Library/Caches"))
            }
        }
        inspectDirectory("/var/db/lsd")
        inspectDirectory("/var/mobile/Library/Caches")

        if let best = candidates.max(by: { left, right in
            if left.modifiedAt != right.modifiedAt {
                return left.modifiedAt < right.modifiedAt
            }
            return left.size < right.size
        }) {
            UserDefaults.standard.set(best.url.path, forKey: launchServicesStorePathKey)
        }
        return candidates
    }

    /// Cache-only lookup for the first paint. Does not search for the store.
    static func cachedLaunchServicesCatalog() -> ContainerCatalogSnapshot? {
        let started = CFAbsoluteTimeGetCurrent()
        guard let newest = rememberedLaunchServicesStoreCandidate() else { return nil }
        let signature = "\(newest.url.path)|\(newest.size)|\(newest.modifiedAt.timeIntervalSince1970)|\(AppInfo.osBuild)"
        let snapshot = ContainerCatalogCache.load(signature: signature)
        if let snapshot {
            log(
                "browser: catalog cache load entries=\(snapshot.entries.count) " +
                    "elapsed=\(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - started))s"
            )
        }
        return snapshot
    }

    /// Build the app list from lsd's database. No per-container grant.
    static func launchServicesCatalog() -> ContainerCatalogSnapshot? {
        launchServicesCatalogLock.lock()
        defer { launchServicesCatalogLock.unlock() }
        let started = CFAbsoluteTimeGetCurrent()

        if let remembered = rememberedLaunchServicesStoreCandidate() {
            let signature = "\(remembered.url.path)|\(remembered.size)|\(remembered.modifiedAt.timeIntervalSince1970)|\(AppInfo.osBuild)"
            if let cached = ContainerCatalogCache.load(signature: signature) {
                log(
                    "browser: catalog cache hit entries=\(cached.entries.count) " +
                        "elapsed=\(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - started))s"
                )
                return cached
            }
        }

        guard let snapshot = launchServicesSnapshot() else {
            log("browser: catalog unavailable — LaunchServices store not found")
            return nil
        }
        guard let newest = activeLaunchServicesStoreCandidate() else {
            log("browser: catalog unavailable — no active LaunchServices store")
            return nil
        }

        let signature = "\(newest.url.path)|\(newest.size)|\(newest.modifiedAt.timeIntervalSince1970)|\(AppInfo.osBuild)"
        if let cached = ContainerCatalogCache.load(signature: signature) {
            log(
                "browser: catalog cache hit entries=\(cached.entries.count) " +
                    "elapsed=\(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - started))s"
            )
            return cached
        }

        let catalog = ContainerCatalogBuilder.build(
            from: snapshot,
            signature: signature,
            osBuild: AppInfo.osBuild
        )
        guard !catalog.entries.isEmpty else {
            log("browser: catalog empty — database mapped no app containers")
            return nil
        }
        do {
            try ContainerCatalogCache.save(catalog)
            log(
                "browser: catalog built entries=\(catalog.entries.count) " +
                    "elapsed=\(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - started))s"
            )
        } catch {
            log("browser: catalog cache write failed error=\(error.localizedDescription)")
        }
        return catalog
    }

    static func installedAppsFromCatalog(
        _ catalog: ContainerCatalogSnapshot? = nil
    ) -> [InstalledApp] {
        guard let catalog = catalog ?? launchServicesCatalog() else { return [] }
        return apps(from: catalog)
    }

    static func installedAppsFromCachedCatalog() -> [InstalledApp] {
        guard let catalog = cachedLaunchServicesCatalog() else { return [] }
        return apps(from: catalog)
    }

    private static func apps(from catalog: ContainerCatalogSnapshot) -> [InstalledApp] {
        catalog.entries.compactMap { entry in
            guard entry.kind == .application,
                  isApplicationContainerPath(entry.containerPath),
                  ContainerBundleCandidateResolver.isValidBundleIdentifier(entry.bundleID),
                  !entry.bundleID.hasPrefix("group."),
                  !entry.bundleID.hasPrefix("systemgroup.") else {
                return nil
            }
            return InstalledApp(
                bundleID: entry.bundleID,
                name: entry.displayName,
                containerPath: entry.containerPath,
                version: "",
                icon: nil
            )
        }
    }

    private static func applicationContainerPath(
        forBundleID bundleID: String,
        snapshot: LaunchServicesSnapshot
    ) -> String? {
        snapshot.containerPaths.first {
            snapshot.containerBundleIDs[$0] == bundleID && isApplicationContainerPath($0)
        }
    }

    private static func applicationContainerPathFromLaunchServices(_ bundleID: String) -> String? {
        guard let snapshot = launchServicesSnapshot() else { return nil }
        return applicationContainerPath(forBundleID: bundleID, snapshot: snapshot)
    }

    // MARK: Filesystem discovery

    private static let leakLock = NSLock()
    private static var leakedAppContainers: [String]?

    static var cachedApplicationContainerCount: Int? {
        leakLock.lock()
        defer { leakLock.unlock() }
        guard let leakedAppContainers, !leakedAppContainers.isEmpty else { return nil }
        return leakedAppContainers.count
    }

    /// Warms the Data Containers list so the first patch does not have to scan.
    static func preloadApplicationContainers() -> Int {
        enumerateDirectories(path: appDataRoot).count
    }

    /// Containermanager already knows bundle id → path. Asking it is instant.
    /// The inode walk is only the fallback when that index is empty.
    private static func indexedApplicationContainers() -> [String] {
        let map = worse_query_identifier_paths() as? [String: String] ?? [:]
        var seen = Set<String>()
        var paths: [String] = []
        for path in map.values {
            let canonical = ContainerDiscoveryMerger.canonicalPath(path)
            guard isApplicationContainerPath(canonical), seen.insert(canonical).inserted else { continue }
            paths.append(canonical)
        }
        return paths
    }

    private static func indexedContainerPath(bundleID: String) -> String? {
        let map = worse_query_identifier_paths() as? [String: String] ?? [:]
        guard let path = map[bundleID] else { return nil }
        let canonical = ContainerDiscoveryMerger.canonicalPath(path)
        guard isApplicationContainerPath(canonical) else { return nil }
        return canonical
    }

    /// Same listing Erosion uses for Data Containers: pathleak up to a file created just now.
    /// bad_query_list stops at inode 2_000_000, which misses newer apps such as CapCut and Free Fire.
    private static func pathleakApplicationContainers() -> [String] {
        leakLock.lock()
        defer { leakLock.unlock() }
        if let leakedAppContainers, !leakedAppContainers.isEmpty {
            return leakedAppContainers
        }

        let indexed = indexedApplicationContainers()
        if !indexed.isEmpty {
            log("enumerate: container index \(indexed.count) application containers")
            leakedAppContainers = indexed
            return indexed
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(".baseline_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try Data("thxforcequit".utf8).write(to: url)
        } catch {
            log("enumerate: baseline write failed \(error.localizedDescription)")
            return []
        }
        var info = stat()
        guard stat(url.path, &info) == 0 else {
            log("enumerate: baseline stat failed errno=\(errno)")
            return []
        }
        let baseline = UInt64(info.st_ino)
        log("enumerate: pathleak baseline inode \(baseline)")
        let leaked = (pathleak(appDataRoot, baseline) as? [String]) ?? []
        log("enumerate: pathleak \(appDataRoot) -> \(leaked.count) entries")
        if !leaked.isEmpty {
            leakedAppContainers = leaked
        }
        return leaked
    }

    static func enumerateDirectories(path: String, maxInode: Int64 = 2_000_000) -> [String] {
        let clean = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard clean.hasPrefix("/") else { return [] }

        if shouldUseWorseQuery,
           ContainerDiscoveryMerger.canonicalPath(clean) == ContainerDiscoveryMerger.canonicalPath(appDataRoot) {
            let leaked = pathleakApplicationContainers()
            if !leaked.isEmpty { return leaked }
        }

        if let names = try? FileManager.default.contentsOfDirectory(atPath: clean), !names.isEmpty {
            return names.map { (clean as NSString).appendingPathComponent($0) }
        }

        var pathC = clean.utf8CString.map { Int8($0) }
        guard let result = bad_query_list(&pathC, maxInode) else {
            log("enumerate: NULL for \(clean)")
            return []
        }
        defer { free(result) }
        let list = String(cString: result).components(separatedBy: "\n").filter { !$0.isEmpty }
        if !list.isEmpty {
            log("enumerate: inode fallback for \(clean) -> \(list.count) entries")
        } else {
            log("enumerate: FileManager+inode unavailable for \(clean)")
        }
        return list
    }

    static func enumerateDirectoriesWithTraversalGrant(path: String) -> [String] {
        // Same as Erosion's isContainer listing: inode walk, no root token.
        if shouldUseWorseQuery && ContainerDiscoveryMerger.canonicalPath(path) == ContainerDiscoveryMerger.canonicalPath(appDataRoot) {
            return enumerateDirectories(path: path)
        }
        if !shouldUseBadQuery && !shouldUseWorseQuery {
            if let names = try? FileManager.default.contentsOfDirectory(atPath: path), !names.isEmpty {
                return names.map { (path as NSString).appendingPathComponent($0) }
            }
            return enumerateDirectories(path: path)
        }

        let handle = grantContainerAccess(path)
        if handle >= 0 {
            defer { bad_query_release(handle) }
            if let names = try? FileManager.default.contentsOfDirectory(atPath: path), !names.isEmpty {
                return names.map { (path as NSString).appendingPathComponent($0) }
            }
        } else {
            log("browser: root traversal grant failed \(path) -> \(handle)")
        }

        return enumerateDirectories(path: path)
    }

    static func readContainerMetadata(containerPath: String) -> ContainerMetadata? {
        let handle = grantContainerAccess(containerPath)
        defer {
            if handle >= 0 { worse_query_release(handle) }
        }

        var xattrBuf = [UInt8](repeating: 0, count: 512)
        let xattrLen = xattrBuf.withUnsafeMutableBytes {
            getxattr(containerPath, "com.apple.containermanager.identifier", $0.baseAddress, 511, 0, 0)
        }
        let xattrBID = (xattrLen > 0) ? String(cString: xattrBuf) : nil

        let metadataPath = metadataPath(for: containerPath)

        var data: Data?
        if let fd = fopen(metadataPath, "r") {
            var buffer = [UInt8](repeating: 0, count: 65536)
            var bytes: [UInt8] = []
            while true {
                let n = fread(&buffer, 1, buffer.count, fd)
                if n <= 0 { break }
                bytes.append(contentsOf: buffer[0..<n])
            }
            fclose(fd)
            if !bytes.isEmpty { data = Data(bytes) }
        }
        if data == nil { data = try? Data(contentsOf: URL(fileURLWithPath: metadataPath)) }

        guard let validData = data,
              let plist = try? PropertyListSerialization.propertyList(from: validData, options: [], format: nil) as? [String: Any] else {
            if let xattrBID, !xattrBID.isEmpty {
                return ContainerMetadata(bundleID: xattrBID, displayName: "")
            }
            return nil
        }

        let bundleID = plist["MCMMetadataIdentifier"] as? String ?? xattrBID ?? ""
        var displayName = ""
        if let info = plist["MCMMetadataInfo"] as? [String: Any] {
            displayName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? ""
        }
        return ContainerMetadata(bundleID: bundleID, displayName: displayName)
    }

    static func metadataPath(for containerPath: String) -> String {
        (containerPath as NSString).appendingPathComponent(
            ".com.apple.mobile_container_manager.metadata.plist"
        )
    }

    /// Erosion reads the bundle id from the container xattr after worse_query.
    /// The path must be the same string passed to worse_query (/private/var/...).
    private static func containerMatches(_ containerPath: String, bundleID: String) -> Bool {
            if let bid = bundleIdentifier(at: containerPath), bid == bundleID {
                return true
            }
        let metadataFile = metadataPath(for: containerPath)
        if metadataIdentifier(at: metadataFile) == bundleID {
            return true
        }
        // Directory token sometimes does not cover the hidden plist. Grant the file.
        let metaHandle = grantContainerAccess(metadataFile)
        if metaHandle >= 0 {
            let matched = metadataIdentifier(at: metadataFile) == bundleID
            if metaHandle > 0 { worse_query_release(metaHandle) }
            if matched { return true }
        }
        let prefs = (containerPath as NSString).appendingPathComponent("Library/Preferences/\(bundleID).plist")
        if FileManager.default.fileExists(atPath: prefs) { return true }
        let state = (containerPath as NSString).appendingPathComponent("Library/Saved Application State/\(bundleID).savedState")
        if FileManager.default.fileExists(atPath: state) { return true }
        return false
    }

    private static func bundleIdentifier(at containerPath: String) -> String? {
        var buf = [CChar](repeating: 0, count: 512)
        let len = buf.withUnsafeMutableBytes { raw in
            getxattr(containerPath, "com.apple.containermanager.identifier", raw.baseAddress, 511, 0, 0)
        }
        struct Probe { static var remaining = 2 }
        if Probe.remaining > 0 {
            Probe.remaining -= 1
            let preview = len > 0 ? String(cString: buf) : "-"
            log("patch: xattr len=\(len) errno=\(errno) bid=\(preview) path=\(containerPath)")
        }
        guard len > 0 else {
            let fd = open(containerPath, O_RDONLY)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            buf = [CChar](repeating: 0, count: 512)
            let n = buf.withUnsafeMutableBytes { raw in
                fgetxattr(fd, "com.apple.containermanager.identifier", raw.baseAddress, 511, 0, 0)
            }
            guard n > 0 else { return nil }
            let bid = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
            return bid.isEmpty ? nil : bid
        }
        let bid = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
        return bid.isEmpty ? nil : bid
    }

    private static func metadataIdentifier(at metadataFile: String) -> String? {
        let data = readFileBytes(metadataFile)
        guard let data,
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        let bid = (plist["MCMMetadataIdentifier"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return bid.isEmpty ? nil : bid
    }

    private static func readFileBytes(_ path: String) -> Data? {
        if let fd = fopen(path, "r") {
            var buffer = [UInt8](repeating: 0, count: 65536)
            var bytes: [UInt8] = []
            while true {
                let n = fread(&buffer, 1, buffer.count, fd)
                if n <= 0 { break }
                bytes.append(contentsOf: buffer[0..<n])
            }
            fclose(fd)
            if !bytes.isEmpty { return Data(bytes) }
        }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    /// A consumed handle only counts when this process can actually see the path.
    /// create_dir can return a token for the App Group symlink instead of the target.
    private static func extensionIsUsable(_ path: String) -> Bool {
        if FileManager.default.isReadableFile(atPath: path) { return true }
        var buf = [CChar](repeating: 0, count: 512)
        let len = buf.withUnsafeMutableBytes { raw in
            getxattr(path, "com.apple.containermanager.identifier", raw.baseAddress, 511, 0, 0)
        }
        if len > 0 { return true }
        return FileManager.default.isReadableFile(atPath: metadataPath(for: path))
    }

    static func grantContainerAccess(_ containerPath: String) -> Int64 {
        let clean = containerPath.hasSuffix("/") ? String(containerPath.dropLast()) : containerPath
        let version = AppInfo.versionTuple

        // iOS 26.0–26.6.2, iOS 27.0–27.2.1, and iOS 27.3 beta 1: worse_query only.
        if shouldUseWorseQuery {
            group = wq.getAppGroup()
            let appGroup = group
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) == nil {
                log("worse_query: App Group missing group=\(appGroup)")
                return -1
            }
            let isAppGroup = clean.contains("/Containers/Shared/AppGroup")
            let altFlags = isAppGroup && version.major == 26

            func attempt(_ path: String, alt: Bool) -> Int64 {
                var handle = worse_query(path, appGroup, alt, false)
                if handle == -255 {
                    handle = worse_query(path, appGroup, alt, true)
                }
                if handle >= 0 && !extensionIsUsable(path) {
                    if handle > 0 { worse_query_release(handle) }
                    return -7
                }
                return handle
            }

            let privatePath = ContainerDiscoveryMerger.canonicalPath(clean)
            let candidates = privatePath == clean ? [clean] : [clean, privatePath]
            var handle: Int64 = -1
            seek: for path in candidates {
                for alt in [altFlags, !altFlags] {
                    handle = attempt(path, alt: alt)
                    if handle >= 0 { break seek }
                }
            }
            if handle < 0 {
                struct Budget { static var remaining = 3 }
                if Budget.remaining > 0 {
                    Budget.remaining -= 1
                    log("worse_query: grant failed path=\(clean) handle=\(handle)")
                }
            }
            return handle
        }

        guard shouldUseBadQuery else { return -1 }
        var pathC = clean.utf8CString.map { Int8($0) }
        return bad_query(&pathC, true, nil, false)
    }

    static func containersFromFilesystem() -> [InstalledApp] {
        let grantedDirectories = enumerateDirectoriesWithTraversalGrant(path: appDataRoot)
        let dirs: [String]
        if grantedDirectories.isEmpty {
            dirs = enumerateDirectories(path: appDataRoot)
            log("browser: filesystem root=\(appDataRoot) inode fallback enumerated \(dirs.count) containers")
        } else {
            dirs = grantedDirectories
            log("browser: filesystem root=\(appDataRoot) traversal enumerated \(dirs.count) containers")
        }
        let apps = dirs.compactMap { dir -> InstalledApp? in
            let uuid = (dir as NSString).lastPathComponent
            guard UUID(uuidString: uuid) != nil else { return nil }
            let fallback = ContainerIdentityResolver.fallbackIdentity(containerPath: dir)
            return InstalledApp(
                bundleID: fallback.bundleID,
                name: fallback.displayName,
                containerPath: dir,
                version: "",
                icon: nil
            )
        }
        log("browser: filesystem accepted \(apps.count)/\(dirs.count) app containers")
        return apps
    }

    static func inferredApp(
        for fallback: InstalledApp,
        knownAppsByBundleID: [String: InstalledApp],
        launchServicesIdentifiers: Set<String>
    ) -> InstalledApp? {
        guard UUID(uuidString: fallback.bundleID) != nil else { return fallback }

        // Read the MCM metadata plist directly. With the sandbox escape
        // active the raw read succeeds even when every MCM/bad_query grant
        // is denied; without it the read simply fails and we fall through.
        if let metadata = readContainerMetadata(containerPath: fallback.containerPath) {
            let bundleID = metadata.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            if ContainerBundleCandidateResolver.isValidBundleIdentifier(bundleID),
               !bundleID.hasPrefix("systemgroup.") {
                let info = appInfoForBundleID(bundleID) as? [String: Any] ?? [:]
                let resolvedName = metadata.displayName.isEmpty
                    ? (info["name"] as? String ?? bundleID)
                    : metadata.displayName
                return InstalledApp(
                    bundleID: bundleID,
                    name: resolvedName,
                    containerPath: fallback.containerPath,
                    version: info["version"] as? String ?? "",
                    icon: info["icon"] as? UIImage
                )
            }
        }

        let handle = grantContainerAccess(fallback.containerPath)
        defer {
            if handle >= 0 { bad_query_release(handle) }
        }

        let libraryPath = (fallback.containerPath as NSString).appendingPathComponent("Library")
        let savedStatePath = (libraryPath as NSString).appendingPathComponent("Saved Application State")
        let preferencesPath = (libraryPath as NSString).appendingPathComponent("Preferences")
        let savedStates = (try? FileManager.default.contentsOfDirectory(atPath: savedStatePath)) ?? []
        let preferences = (try? FileManager.default.contentsOfDirectory(atPath: preferencesPath)) ?? []
        let strongCandidates = ContainerBundleCandidateResolver.candidates(
            savedStateNames: savedStates,
            preferenceFileNames: []
        )
        let candidates = ContainerBundleCandidateResolver.candidates(
            savedStateNames: savedStates,
            preferenceFileNames: preferences
        )

        func resolvedApp(from candidates: [String], source: String) -> InstalledApp? {
            for bundleID in candidates {
                if let known = knownAppsByBundleID[bundleID] {
                    return InstalledApp(
                        bundleID: bundleID,
                        name: known.name,
                        containerPath: fallback.containerPath,
                        version: known.version,
                        icon: known.icon
                    )
                }

                let info = appInfoForBundleID(bundleID) as? [String: Any] ?? [:]
                guard info["found"] as? Bool == true else { continue }
                return InstalledApp(
                    bundleID: bundleID,
                    name: info["name"] as? String ?? bundleID,
                    containerPath: fallback.containerPath,
                    version: info["version"] as? String ?? "",
                    icon: info["icon"] as? UIImage
                )
            }

            guard let bundleID = ContainerBundleCandidateResolver.confirmedCandidate(
                candidates: candidates,
                launchServicesIdentifiers: launchServicesIdentifiers
            ) else {
                return nil
            }
            let uuid = (fallback.containerPath as NSString).lastPathComponent
            log("browser: content+LaunchServices confirmed \(uuid) -> \(bundleID) source=\(source)")
            return InstalledApp(
                bundleID: bundleID,
                name: bundleID,
                containerPath: fallback.containerPath,
                version: "",
                icon: nil
            )
        }

        if let app = resolvedApp(from: candidates, source: "state/preferences") {
            return app
        }
        if let bundleID = strongCandidates.first {
            return InstalledApp(
                bundleID: bundleID,
                name: bundleID,
                containerPath: fallback.containerPath,
                version: "",
                icon: nil
            )
        }

        let artifactPaths = [
            (libraryPath as NSString).appendingPathComponent("SplashBoard/Snapshots"),
            (libraryPath as NSString).appendingPathComponent("Caches/Snapshots"),
            (libraryPath as NSString).appendingPathComponent("Cookies"),
            (libraryPath as NSString).appendingPathComponent("WebKit")
        ]
        let artifactNames = artifactPaths.flatMap {
            (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? []
        }
        let artifactCandidates = ContainerBundleCandidateResolver.candidates(
            savedStateNames: [],
            preferenceFileNames: [],
            artifactNames: artifactNames
        )
        if let app = resolvedApp(from: artifactCandidates, source: "artifacts") {
            return app
        }

        let uuid = (fallback.containerPath as NSString).lastPathComponent
        let preview = (candidates + artifactCandidates).prefix(6).joined(separator: ",")
        log("browser: unresolved \(uuid) metadata=unavailable savedStates=\(savedStates.count) preferences=\(preferences.count) artifacts=\(artifactNames.count) candidates=[\(preview)]")
        return nil
    }

    static func inferUnidentifiedApps(
        in apps: [InstalledApp],
        knownApps: [InstalledApp],
        launchServicesIdentifiers: Set<String> = []
    ) -> [InstalledApp] {
        let knownByBundleID = Dictionary(knownApps.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
        var inferredCount = 0
        let result = apps.enumerated().map { index, app -> InstalledApp in
            guard UUID(uuidString: app.bundleID) != nil,
                  let inferred = autoreleasepool(invoking: {
                      inferredApp(
                        for: app,
                        knownAppsByBundleID: knownByBundleID,
                        launchServicesIdentifiers: launchServicesIdentifiers
                      )
                  }) else {
                return app
            }
            inferredCount += 1
            if inferredCount <= 5 {
                log("browser: inferred \((app.containerPath as NSString).lastPathComponent) -> \(inferred.bundleID)")
            }
            return inferred
        }
        let unresolvedCount = result.filter { UUID(uuidString: $0.bundleID) != nil }.count
        log("browser: inferred identities for \(inferredCount)/\(apps.count) merged containers; unresolved=\(unresolvedCount)")
        return result
    }

    // MARK: File browsing

    static func listFiles(at path: String) -> [FileEntry] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: path) else {
            log("listFiles: FAILED for \(path) errno=\(errno)")
            return []
        }
        var entries: [FileEntry] = []
        for item in items {
            if item.hasPrefix(".") { continue }
            let full = (path as NSString).appendingPathComponent(item)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir) else { continue }
            let size = isDir.boolValue ? 0 : ((try? fm.attributesOfItem(atPath: full)[.size] as? Int64) ?? 0)
            entries.append(FileEntry(name: item, path: full, isDirectory: isDir.boolValue, size: size))
        }
        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    static func readTextFile(at path: String, limit: Int = 200_000) -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return "Unable to read file."
        }
        let truncated = data.prefix(limit)
        if let text = String(data: truncated, encoding: .utf8) {
            return data.count > limit ? text + "\n… [truncated]" : text
        }
        if let text = String(data: truncated, encoding: .utf16) {
            return data.count > limit ? text + "\n… [truncated]" : text
        }
        return "Binary data (\(data.count) bytes) — not text."
    }
}
