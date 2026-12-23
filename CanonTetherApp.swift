import SwiftUI
import AppKit
import ImageCaptureCore
import CryptoKit
import UniformTypeIdentifiers

@main
struct CanonTetherApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 980, minHeight: 620)
        }
    }
}

private struct CameraImage: Identifiable {
    let file: ICCameraFile
    var id: String { "\(file.ptpObjectHandle)-\(file.name ?? "")" }
    var name: String { file.name ?? "Unnamed image" }
    var date: Date { file.creationDate ?? file.modificationDate ?? .distantPast }
    var day: String {
        date == .distantPast ? "Unknown_Date" : Self.dayFormatter.string(from: date)
    }
    var size: Int64 { Int64(file.fileSize) }
    var isPhoto: Bool { file.isRaw || UTType(file.uti ?? "")?.conforms(to: .image) == true }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy_MM_dd"
        return formatter
    }()
}

private enum SyncMatchMode: String, CaseIterable, Identifiable {
    case filename = "Filename"
    case filenameAndSize = "Filename + size"
    var id: String { rawValue }
}

private enum DuplicateMatchMode: String, CaseIterable, Identifiable, Sendable {
    case filename = "Filename suffix"
    case filenameAndSize = "Filename + size"
    case filenameAndHash = "Filename + hash"
    var id: String { rawValue }
}

private struct LocalImage: Identifiable {
    let url: URL
    let size: Int64
    var id: String { url.path }
}

private struct LocalDuplicate: Identifiable, Hashable, Sendable {
    let duplicateURL: URL
    let originalURL: URL
    let size: Int64
    let verification: DuplicateMatchMode
    var id: String { duplicateURL.path }
}

@MainActor
private final class CameraStore: NSObject, ObservableObject, @preconcurrency ICDeviceBrowserDelegate, @preconcurrency ICCameraDeviceDelegate {
    @Published var camera: ICCameraDevice?
    @Published var cameraName = "No camera connected"
    @Published var images: [CameraImage] = []
    @Published var isReady = false
    @Published var isDownloading = false
    @Published var progressText = ""
    @Published var transferSpeed = 0.0
    @Published var currentDownload = ""
    @Published var selectedIDs = Set<String>()
    @Published var matchMode: SyncMatchMode = .filename
    @Published var duplicateMatchMode: DuplicateMatchMode = .filename
    @Published var status = "Connect the R6 Mark II by USB, then turn it on."
    @Published var refreshToken = 0
    @Published var duplicateCandidates: [LocalDuplicate] = []
    @Published var duplicateReviewToken = 0
    @Published var isScanningDuplicates = false
    @Published var duplicateScanProgress = 0.0
    @Published var duplicateScanMessage = ""
    @Published var showDuplicateReview = false

    private let browser = ICDeviceBrowser()
    private var queue: [CameraImage] = []
    private var destination: URL?
    private var currentItem: CameraImage?
    private var currentStageURL: URL?
    private var currentFinalURL: URL?
    private var completed = 0
    private var skipped = 0
    private var failures: [String] = []
    private var lastProgressBytes: Int64 = 0
    private var lastProgressTime = Date()

    override init() {
        super.init()
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask.camera
        browser.start()
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            camera.delegate = self
            self.camera = camera
            self.cameraName = camera.name ?? "Canon camera"
            self.status = "Found \(self.cameraName); reading camera files…"
            camera.requestOpenSession()
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard let removedCamera = device as? ICCameraDevice, removedCamera == camera else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.camera == removedCamera else { return }
            self.camera = nil
            self.cameraName = "No camera connected"
            self.isReady = false
            self.images = []
            self.selectedIDs = []
            self.status = "Camera disconnected."
        }
    }

    func deviceDidBecomeReady(withCompleteContentCatalog camera: ICCameraDevice) {
        refreshImages(from: camera)
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        refreshImages(from: camera)
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd item: ICCameraItem) {
        refreshImages(from: camera)
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        refreshImages(from: camera)
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove item: ICCameraItem) {
        refreshImages(from: camera)
    }

    func cameraDevice(_ camera: ICCameraDevice, didEncounterError error: Error?) {
        status = error.map { "Camera error: \($0.localizedDescription)" } ?? "Camera error."
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        if let error { status = "Could not open camera: \(error.localizedDescription)" }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) { }

    func didRemove(_ device: ICDevice) {
        guard device == camera else { return }
        camera = nil
        cameraName = "No camera connected"
        isReady = false
        images = []
        selectedIDs = []
        status = "Camera disconnected."
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) { }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) { }

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {
        refreshImages(from: camera)
    }

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) { }

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) { }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        if let camera = device as? ICCameraDevice { refreshImages(from: camera) }
    }

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        status = "Camera access is restricted. Unlock or reconnect the camera."
    }

    private func refreshImages(from camera: ICCameraDevice) {
        let cameraItems: [ICCameraItem] = camera.mediaFiles ?? []
        var cameraFiles: [ICCameraFile] = []
        for item in cameraItems {
            guard let file = item as? ICCameraFile, !file.isInTemporaryStore else { continue }
            cameraFiles.append(file)
        }
        var updatedImages: [CameraImage] = cameraFiles.map { file in CameraImage(file: file) }
        updatedImages.sort { lhs, rhs in
            if lhs.date == rhs.date {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return lhs.date > rhs.date
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.camera == camera else { return }
            self.images = updatedImages
            self.isReady = true
            self.status = "\(updatedImages.count) camera files ready"
        }
    }

    func setSelection(_ item: CameraImage, selected: Bool) {
        if selected { selectedIDs.insert(item.id) } else { selectedIDs.remove(item.id) }
    }

    func setSelection(_ items: [CameraImage], selected: Bool) {
        for item in items { setSelection(item, selected: selected) }
    }

    func selectAll() {
        selectedIDs = Set(images.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
    }

    func invertSelection() {
        selectedIDs = Set(images.filter { !selectedIDs.contains($0.id) }.map(\.id))
    }

    func scanDuplicateCopies(in root: URL) {
        guard !isScanningDuplicates else { return }
        isScanningDuplicates = true
        duplicateScanProgress = 0
        duplicateScanMessage = "Scanning camera photo names…"
        let verification = duplicateMatchMode
        let cameraOriginalsByDay = images.filter(\.isPhoto).reduce(into: [String: Set<String>]()) { result, image in
            result[image.day, default: []].insert(image.name)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let results = Self.findDuplicateCopies(in: root, cameraOriginalsByDay: cameraOriginalsByDay, verification: verification) { progress in
                DispatchQueue.main.async { [weak self] in self?.duplicateScanProgress = progress }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.duplicateCandidates = results
                self.isScanningDuplicates = false
                self.duplicateScanProgress = 1
                self.duplicateScanMessage = results.isEmpty
                    ? "No verified duplicate copies found."
                    : "Found \(results.count) verified duplicate copy/copies."
                self.duplicateReviewToken += 1
                self.showDuplicateReview = true
            }
        }
    }

    func deleteDuplicateCopies(at urls: Set<String>) -> Int {
        var removed = 0
        for candidate in duplicateCandidates where urls.contains(candidate.id) {
            // Recheck immediately before deletion in case either file changed after review.
            guard FileManager.default.fileExists(atPath: candidate.originalURL.path),
                  FileManager.default.fileExists(atPath: candidate.duplicateURL.path) else { continue }
            let originalSize = (try? candidate.originalURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            let duplicateSize = (try? candidate.duplicateURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            switch candidate.verification {
            case .filename:
                break
            case .filenameAndSize:
                guard originalSize == duplicateSize else { continue }
            case .filenameAndHash:
                guard originalSize == duplicateSize,
                      Self.filesHaveSameContents(candidate.originalURL, candidate.duplicateURL) else { continue }
            }
            do {
                try FileManager.default.removeItem(at: candidate.duplicateURL)
                removed += 1
            } catch { }
        }
        duplicateCandidates.removeAll { urls.contains($0.id) }
        refreshToken += 1
        status = "Deleted \(removed) verified duplicate copy/copies."
        return removed
    }

    nonisolated private static func findDuplicateCopies(
        in root: URL,
        cameraOriginalsByDay: [String: Set<String>],
        verification: DuplicateMatchMode,
        progress: @escaping (Double) -> Void
    ) -> [LocalDuplicate] {
        let manager = FileManager.default
        guard let folders = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var found: [LocalDuplicate] = []
        var digestCache: [URL: Data] = [:]
        let dateFolders = folders.filter { cameraOriginalsByDay[$0.lastPathComponent] != nil }
        for (folderIndex, folder) in dateFolders.enumerated() {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else { continue }
            let filesByName = Dictionary(files.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
            let cameraNames = cameraOriginalsByDay[folder.lastPathComponent] ?? []
            for candidate in files {
                let filename = candidate.lastPathComponent
                let ext = (filename as NSString).pathExtension
                let stem = (filename as NSString).deletingPathExtension
                guard let suffixRange = stem.range(of: #"_[1-9][0-9]*$"#, options: .regularExpression) else { continue }
                let originalStem = String(stem[..<suffixRange.lowerBound])
                let originalName = ext.isEmpty ? originalStem : "\(originalStem).\(ext)"
                guard cameraNames.contains(originalName),
                      let original = filesByName[originalName],
                      let originalSize = (try? original.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                      let duplicateSize = (try? candidate.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { continue }
                if verification != .filename && originalSize != duplicateSize { continue }
                if verification == .filenameAndHash {
                    let originalDigest: Data
                    if let cached = digestCache[original] {
                        originalDigest = cached
                    } else {
                        guard let calculated = fileDigest(original) else { continue }
                        digestCache[original] = calculated
                        originalDigest = calculated
                    }
                    guard let duplicateDigest = fileDigest(candidate), originalDigest == duplicateDigest else { continue }
                }
                found.append(LocalDuplicate(duplicateURL: candidate, originalURL: original, size: Int64(duplicateSize), verification: verification))
            }
            progress(Double(folderIndex + 1) / Double(max(dateFolders.count, 1)))
        }
        return found.sorted { $0.duplicateURL.path.localizedStandardCompare($1.duplicateURL.path) == .orderedAscending }
    }

    nonisolated private static func filesHaveSameContents(_ first: URL, _ second: URL) -> Bool {
        guard let firstDigest = fileDigest(first), let secondDigest = fileDigest(second) else { return false }
        return firstDigest == secondDigest
    }

    nonisolated private static func fileDigest(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return Data(hasher.finalize())
        } catch {
            return nil
        }
    }

    func selectMissing(in root: URL) {
        let index = localIndex(in: root)
        selectedIDs = Set(images.filter { image in
            guard let localSize = index[image.day + "/" + image.name] else { return true }
            return matchMode == .filenameAndSize && localSize != image.size
        }.map(\.id))
    }

    func downloadSelected(to root: URL) {
        enqueue(images.filter { selectedIDs.contains($0.id) }, to: root)
    }

    func syncAll(to root: URL) {
        enqueue(images, to: root)
    }

    private func localIndex(in root: URL) -> [String: Int64] {
        var result: [String: Int64] = [:]
        let manager = FileManager.default
        guard let dates = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return result }
        for folder in dates {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for file in files {
                let attributes = try? manager.attributesOfItem(atPath: file.path)
                result[folder.lastPathComponent + "/" + file.lastPathComponent] = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
            }
        }
        return result
    }

    private func enqueue(_ items: [CameraImage], to root: URL) {
        guard !isDownloading else { return }
        destination = root
        let index = localIndex(in: root)
        var planned: [CameraImage] = []
        completed = 0
        skipped = 0
        failures = []
        var conflicts = 0
        for item in items {
            guard let localSize = index[item.day + "/" + item.name] else {
                planned.append(item)
                continue
            }
            if matchMode == .filename || localSize == item.size {
                skipped += 1
            } else {
                // Same path, different size: preserve the local file and avoid a suffixed copy.
                conflicts += 1
            }
        }
        queue = planned
        skipped += conflicts
        failures = conflicts == 0 ? [] : ["\(conflicts) same-name file(s) have a different size and were left untouched."]
        guard !queue.isEmpty else {
            status = conflicts > 0 ? "No downloads. \(conflicts) size conflict(s) left untouched." : "Everything is already in the selected folder."
            progressText = failures.joined(separator: "\n")
            return
        }
        isDownloading = true
        progressText = "Preparing \(queue.count) file(s)…"
        downloadNext()
    }

    private func downloadNext() {
        guard !queue.isEmpty, let root = destination, let camera else {
            finishQueue()
            return
        }
        let item = queue.removeFirst()
        currentItem = item
        currentDownload = item.name
        transferSpeed = 0
        lastProgressBytes = 0
        lastProgressTime = Date()
        progressText = "\(completed + skipped + 1) of \(completed + skipped + queue.count + 1) · \(item.name)"

        let folder = root.appendingPathComponent(item.day, isDirectory: true)
        let staging = root.appendingPathComponent(".CanonTether-Staging", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            failures.append("\(item.name): \(error.localizedDescription)")
            downloadNext()
            return
        }
        let finalURL = folder.appendingPathComponent(item.name)
        let stageURL = staging.appendingPathComponent(UUID().uuidString + "-" + item.name)
        currentFinalURL = finalURL
        currentStageURL = stageURL
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: staging,
            .saveAsFilename: stageURL.lastPathComponent,
            .overwrite: false
        ]
        camera.requestDownloadFile(item.file, options: options, downloadDelegate: self,
                                   didDownloadSelector: #selector(downloadCompleted(_:error:options:contextInfo:)),
                                   contextInfo: nil)
    }

    @objc private func downloadCompleted(_ file: ICCameraFile, error: Error?, options: [String: Any], contextInfo: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let stageURL = self.currentStageURL, let finalURL = self.currentFinalURL else { return }
            if let error {
                self.failures.append("\(file.name ?? "Image"): \(error.localizedDescription)")
                try? FileManager.default.removeItem(at: stageURL)
            } else if FileManager.default.fileExists(atPath: finalURL.path) {
                // Never let ImageCaptureCore create a suffixed duplicate such as DSC0001_1.
                // The staging download is discarded if a same-name file appeared during transfer.
                let attributes = try? FileManager.default.attributesOfItem(atPath: finalURL.path)
                let localSize = (attributes?[.size] as? NSNumber)?.int64Value
                let stagedAttributes = try? FileManager.default.attributesOfItem(atPath: stageURL.path)
                let stagedSize = (stagedAttributes?[.size] as? NSNumber)?.int64Value
                if self.matchMode == .filename || localSize == stagedSize {
                    self.skipped += 1
                } else {
                    self.failures.append("\(file.name ?? "Image"): same filename appeared with a different size; local file preserved.")
                }
                try? FileManager.default.removeItem(at: stageURL)
            } else {
                do {
                    try FileManager.default.moveItem(at: stageURL, to: finalURL)
                    self.completed += 1
                } catch {
                    self.failures.append("\(file.name ?? "Image"): \(error.localizedDescription)")
                    try? FileManager.default.removeItem(at: stageURL)
                }
            }
            self.currentItem = nil
            self.currentStageURL = nil
            self.currentFinalURL = nil
            self.downloadNext()
        }
    }

    private func finishQueue() {
        isDownloading = false
        currentDownload = ""
        try? FileManager.default.removeItem(at: destination?.appendingPathComponent(".CanonTether-Staging", isDirectory: true) ?? URL(fileURLWithPath: "/nonexistent"))
        let conflicts = failures.filter { $0.contains("different size") || $0.contains("size conflict") }.count
        if failures.isEmpty {
            status = "Downloaded \(completed), skipped \(skipped)."
        } else {
            status = "Downloaded \(completed), skipped \(skipped), \(conflicts) conflict(s), \(failures.count - conflicts) failed."
        }
        progressText = failures.prefix(3).joined(separator: "\n")
        refreshToken += 1
    }
}

extension CameraStore: @preconcurrency ICCameraDeviceDownloadDelegate {
    func didDownloadFile(_ file: ICCameraFile, error: Error?, options: [String: Any], contextInfo: UnsafeMutableRawPointer?) {
        downloadCompleted(file, error: error, options: options, contextInfo: contextInfo)
    }

    func didReceiveDownloadProgress(for file: ICCameraFile, downloadedBytes: off_t, maxBytes: off_t) {
        guard currentItem?.name == file.name else { return }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastProgressTime)
        let bytes = Int64(downloadedBytes)
        if elapsed > 0, bytes >= lastProgressBytes {
            let instantaneous = Double(bytes - lastProgressBytes) / elapsed
            transferSpeed = transferSpeed == 0 ? instantaneous : transferSpeed * 0.65 + instantaneous * 0.35
        }
        lastProgressBytes = bytes
        lastProgressTime = now
        let percent = maxBytes > 0 ? Int(Double(downloadedBytes) / Double(maxBytes) * 100) : 0
        progressText = "\(completed + skipped + 1) of \(completed + skipped + queue.count + 1) · \(file.name ?? "Image") · \(percent)% · \(ByteCountFormatter.string(fromByteCount: Int64(transferSpeed), countStyle: .file))/s"
    }
}

private struct ContentView: View {
    @StateObject private var store = CameraStore()
    @State private var destination = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!
    @State private var localImages: [LocalImage] = []
    @State private var localFilter = ""
    @State private var cameraFilter = ""
    @State private var collapsedDays = Set<String>()

    private var groupedCameraImages: [(day: String, files: [CameraImage])] {
        Dictionary(grouping: store.images.filter {
            cameraFilter.isEmpty || $0.name.localizedCaseInsensitiveContains(cameraFilter)
        }, by: \.day).map { (day: $0.key, files: $0.value) }
            .sorted { $0.day > $1.day }
    }

    private var filteredLocalImages: [LocalImage] {
        localImages.filter { localFilter.isEmpty || $0.url.lastPathComponent.localizedCaseInsensitiveContains(localFilter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                cameraPane
                Divider()
                localPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .onAppear(perform: refreshLocalFiles)
        .onChange(of: store.refreshToken) { _, _ in refreshLocalFiles() }
        .onChange(of: store.duplicateReviewToken) { _, _ in refreshLocalFiles() }
        .sheet(isPresented: $store.showDuplicateReview) {
            DuplicateReviewView(candidates: store.duplicateCandidates) { selected in
                _ = store.deleteDuplicateCopies(at: selected)
            }
            .frame(minWidth: 640, minHeight: 420)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "camera.aperture").font(.system(size: 27)).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text("Canon Copy").font(.title2.bold())
                    Text("Linkport.in · Sanjeev Kumar").font(.caption).foregroundStyle(.secondary)
                    Text(store.cameraName).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Label(store.status, systemImage: store.isReady ? "checkmark.circle.fill" : "cable.connector")
                .font(.callout).foregroundStyle(store.isReady ? .green : .secondary).lineLimit(1)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(.bar)
    }

    private var cameraPane: some View {
        VStack(spacing: 0) {
            paneHeading("Camera", detail: "EOS R6 Mark II contents", icon: "camera")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter camera files", text: $cameraFilter).textFieldStyle(.plain)
                Button("Select missing") { store.selectMissing(in: destination) }
                    .buttonStyle(.borderless).disabled(store.images.isEmpty)
                Button("All") { store.selectAll() }.buttonStyle(.borderless).disabled(store.images.isEmpty)
                Button("None") { store.clearSelection() }.buttonStyle(.borderless).disabled(store.selectedIDs.isEmpty)
                Button("Invert") { store.invertSelection() }.buttonStyle(.borderless).disabled(store.images.isEmpty)
            }.padding(.horizontal, 14).padding(.vertical, 9)
            HStack(spacing: 12) {
                Button("Expand all") { collapsedDays.removeAll() }.buttonStyle(.borderless)
                Button("Collapse all") { collapsedDays = Set(groupedCameraImages.map(\.day)) }.buttonStyle(.borderless)
                Spacer()
            }.padding(.horizontal, 14).padding(.bottom, 8)
            Divider()
            List {
                ForEach(groupedCameraImages, id: \.day) { group in
                    DisclosureGroup(isExpanded: expansionBinding(for: group.day)) {
                        ForEach(group.files) { image in
                            cameraRow(image)
                        }
                    } label: {
                        HStack {
                            Toggle("Select folder \(group.day)", isOn: groupSelectionBinding(group.files))
                                .labelsHidden().toggleStyle(.checkbox)
                            Image(systemName: "folder").foregroundStyle(.secondary)
                            Text(group.day).fontWeight(.medium)
                            Spacer()
                            Text("\(group.files.count)").foregroundStyle(.secondary)
                        }
                    }
                }
            }.listStyle(.sidebar)
            HStack {
                Text("\(store.selectedIDs.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Download selected") { store.downloadSelected(to: destination); refreshLocalFiles() }
                    .disabled(!store.isReady || store.selectedIDs.isEmpty || store.isDownloading)
            }.padding(12)
        }
        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cameraRow(_ image: CameraImage) -> some View {
        HStack(spacing: 9) {
            Toggle("", isOn: Binding(get: { store.selectedIDs.contains(image.id) }, set: { store.setSelection(image, selected: $0) }))
                .labelsHidden().toggleStyle(.checkbox)
            Image(systemName: image.file.isRaw ? "camera.macro" : "photo").foregroundStyle(.secondary)
            Text(image.name).lineLimit(1)
            Spacer(minLength: 4)
            if isPresentLocally(image) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Already present locally")
            } else if hasSizeConflict(image) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("Same filename exists with a different size. It will be preserved without overwrite.")
            } else {
                Image(systemName: "arrow.down.circle").foregroundStyle(.orange).help("Missing locally")
            }
        }
    }

    private var localPane: some View {
        VStack(spacing: 0) {
            paneHeading("Mac folder", detail: destination.path, icon: "externaldrive")
            HStack {
                Button("Choose folder…", action: chooseDestination)
                Spacer()
                Button {
                    store.scanDuplicateCopies(in: destination)
                } label: {
                    if store.isScanningDuplicates {
                        ProgressView(value: store.duplicateScanProgress).frame(width: 70)
                        Text("Scanning…")
                    } else {
                        Text("Find _1 duplicates…")
                    }
                }
                .disabled(store.isScanningDuplicates || !store.isReady)
                Button { refreshLocalFiles() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh local folder")
            }.padding(.horizontal, 14).padding(.vertical, 9)
            if !store.duplicateScanMessage.isEmpty {
                Text(store.duplicateScanMessage).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 6)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter local files", text: $localFilter).textFieldStyle(.plain)
                Text("\(filteredLocalImages.count) files").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 14).padding(.vertical, 9)
            HStack {
                Text("Already downloaded when:").font(.caption).foregroundStyle(.secondary)
                Picker("Sync comparison", selection: $store.matchMode) {
                    ForEach(SyncMatchMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 240)
                Spacer()
            }.padding(.horizontal, 14).padding(.bottom, 9)
            HStack {
                Text("Duplicate check:").font(.caption).foregroundStyle(.secondary)
                Picker("Duplicate verification", selection: $store.duplicateMatchMode) {
                    ForEach(DuplicateMatchMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .labelsHidden().pickerStyle(.menu).frame(maxWidth: 180, alignment: .leading)
                Spacer()
            }.padding(.horizontal, 14).padding(.bottom, 9)
            Divider()
            List {
                ForEach(Dictionary(grouping: filteredLocalImages, by: { $0.url.deletingLastPathComponent().lastPathComponent })
                    .map { (day: $0.key, files: $0.value) }.sorted { $0.day > $1.day }, id: \.day) { group in
                    DisclosureGroup(group.day) {
                        ForEach(group.files) { image in
                            HStack {
                                Image(systemName: "photo").foregroundStyle(.secondary)
                                Text(image.url.lastPathComponent).lineLimit(1)
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: image.size, countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.listStyle(.inset)
            HStack {
                Text("Only camera files missing from this folder are synced.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Sync all missing") { store.syncAll(to: destination); refreshLocalFiles() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!store.isReady || store.isDownloading)
            }.padding(12)
        }
        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if store.isDownloading { ProgressView().controlSize(.small) }
            Text(store.progressText.isEmpty ? "Photos are saved in date folders with their original camera filenames." : store.progressText)
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(.bar)
    }

    private func paneHeading(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
        }.padding(14)
    }

    private func expansionBinding(for day: String) -> Binding<Bool> {
        Binding(get: { !collapsedDays.contains(day) }, set: { expanded in
            if expanded { collapsedDays.remove(day) } else { collapsedDays.insert(day) }
        })
    }

    private func isPresentLocally(_ image: CameraImage) -> Bool {
        guard let local = localImages.first(where: { $0.url.deletingLastPathComponent().lastPathComponent == image.day && $0.url.lastPathComponent == image.name }) else { return false }
        return store.matchMode == .filename || local.size == image.size
    }

    private func hasSizeConflict(_ image: CameraImage) -> Bool {
        guard let local = localImages.first(where: { $0.url.deletingLastPathComponent().lastPathComponent == image.day && $0.url.lastPathComponent == image.name }) else { return false }
        return local.size != image.size
    }

    private func groupSelectionBinding(_ files: [CameraImage]) -> Binding<Bool> {
        Binding(
            get: { files.allSatisfy { store.selectedIDs.contains($0.id) } },
            set: { store.setSelection(files, selected: $0) }
        )
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.title = "Choose sync folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destination
        if panel.runModal() == .OK, let url = panel.url {
            destination = url
            refreshLocalFiles()
        }
    }

    private func refreshLocalFiles() {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        guard let folders = try? FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            localImages = []
            return
        }
        localImages = folders.flatMap { folder -> [LocalImage] in
            guard (try? folder.resourceValues(forKeys: Set(keys)).isDirectory) == true,
                  let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
            return files.compactMap { file in
                let values = try? file.resourceValues(forKeys: Set(keys))
                guard values?.isDirectory != true else { return nil }
                return LocalImage(url: file, size: Int64(values?.fileSize ?? 0))
            }
        }.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
    }
}

private struct DuplicateReviewView: View {
    let candidates: [LocalDuplicate]
    let onDelete: (Set<String>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<String>
    @State private var confirmingDelete = false

    private var verificationDescription: String {
        switch candidates.first?.verification ?? .filename {
        case .filename: return "A numbered suffix and a matching unsuffixed camera filename in the same date folder."
        case .filenameAndSize: return "The matching camera filename, numbered suffix, and equal file size."
        case .filenameAndHash: return "The matching camera filename, numbered suffix, equal size, and identical SHA-256 content."
        }
    }

    init(candidates: [LocalDuplicate], onDelete: @escaping (Set<String>) -> Void) {
        self.candidates = candidates
        self.onDelete = onDelete
        _selectedIDs = State(initialValue: Set(candidates.map(\.id)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review duplicate copies").font(.title2.bold())
                    Text(verificationDescription)
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
            }.padding(18)
            Divider()

            if candidates.isEmpty {
                ContentUnavailableView("No verified duplicates", systemImage: "checkmark.circle",
                                       description: Text("No _1, _2, and similar copies matched an original in the date folders."))
            } else {
                HStack {
                    Text("\(selectedIDs.count) of \(candidates.count) selected").foregroundStyle(.secondary)
                    Spacer()
                    Button("Select all") { selectedIDs = Set(candidates.map(\.id)) }
                    Button("Select none") { selectedIDs.removeAll() }
                }.padding(.horizontal, 16).padding(.vertical, 10)
                List(candidates) { candidate in
                    HStack(spacing: 12) {
                        Toggle("Select \(candidate.duplicateURL.lastPathComponent)", isOn: Binding(
                            get: { selectedIDs.contains(candidate.id) },
                            set: { selected in
                                if selected { selectedIDs.insert(candidate.id) } else { selectedIDs.remove(candidate.id) }
                            }
                        )).labelsHidden().toggleStyle(.checkbox)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.duplicateURL.lastPathComponent).fontWeight(.medium)
                            Text("Keep \(candidate.originalURL.lastPathComponent) · \(candidate.duplicateURL.deletingLastPathComponent().lastPathComponent)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: candidate.size, countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.listStyle(.inset)
            }

            Divider()
            HStack {
                Text("Deletion is permanent. Files are checked again using the selected duplicate rule.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Delete selected (\(selectedIDs.count))…", role: .destructive) {
                    confirmingDelete = true
                }
                .disabled(selectedIDs.isEmpty)
            }.padding(16)
        }
        .confirmationDialog("Delete the selected duplicate copies?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete \(selectedIDs.count) copies", role: .destructive) {
                onDelete(selectedIDs)
                dismiss()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("The unsuffixed originals will be kept. Only files that still match the selected duplicate rule will be deleted.")
        }
    }
}
