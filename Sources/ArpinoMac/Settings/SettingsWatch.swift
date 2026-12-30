import CoreServices
import Foundation

/// Reports changes of files and folders, as macOS sees them. They do not have to exist yet. Changes in other places do
/// not wake Arpino.
///
/// macOS reports a program that writes into a file when that program closes the file. But it compares paths letter by
/// letter, and it says nothing about a link that leads to another place now. So each folder with a link has a watch of
/// its own, and so has each folder above it, because another one can take its place.
final class SettingsWatch: Sendable {
    struct Places: Equatable, Sendable {
        /// Files and folders, without a link on the way.
        let paths: [String]
        /// The folders on the way to each link.
        let folders: [Folder]

        /// - Parameter linkFolders: The folders that have a link on the way to the file.
        init(paths: [String], linkFolders: [String]) {
            self.paths = paths
            var ways: Set<String> = []
            for folder in linkFolders {
                var folder = folder
                while folder != "/", ways.insert(folder).inserted {
                    folder = (folder as NSString).deletingLastPathComponent
                }
            }
            folders = ways.sorted().map { Folder(path: $0, hasLink: linkFolders.contains($0)) }
        }
    }

    /// A folder, and not only its name: another one can have this name later.
    struct Folder: Equatable, Sendable {
        let path: String
        /// Everything that happens in it can be about the link. Of the other folders, only the place counts.
        let hasLink: Bool
        private let device: dev_t
        private let number: ino_t

        fileprivate init(path: String, hasLink: Bool) {
            var status = stat()
            stat(path, &status)
            (self.path, self.hasLink, device, number) = (path, hasLink, status.st_dev, status.st_ino)
        }

        /// Nil if macOS cannot watch it, for example because this person may not read it.
        fileprivate func open() -> Int32? {
            let descriptor = Darwin.open(path, O_EVTONLY | O_CLOEXEC)
            return descriptor >= 0 ? descriptor : nil
        }
    }

    let places: Places
    /// False if macOS cannot watch one of the places. Then nobody reports a change there.
    let isComplete: Bool
    private let queue: DispatchQueue
    private nonisolated(unsafe) let stream: FSEventStreamRef
    private let folders: [any DispatchSourceFileSystemObject]

    /// One save can change a folder several times. macOS collects the changes for this long, and then reports them.
    private static let delay: CFTimeInterval = 0.05

    /// macOS keeps this for as long as it can report a change.
    private final class Handler: Sendable {
        let run: @Sendable () -> Void
        init(_ run: @escaping @Sendable () -> Void) { self.run = run }
    }

    /// Runs `changed` on the queue after each change. The watch ends when nobody has it any more. Nil if macOS cannot
    /// watch now.
    init?(_ places: Places, queue: DispatchQueue, changed: @escaping @Sendable () -> Void) {
        let handler = Handler(changed)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { info in info.map { UnsafeRawPointer(Unmanaged<Handler>.fromOpaque($0).retain().toOpaque()) } },
            release: { info in if let info { Unmanaged<Handler>.fromOpaque(info).release() } },
            copyDescription: nil)
        let stream = withExtendedLifetime(handler) {
            FSEventStreamCreate(
                nil,
                { _, info, _, _, _, _ in
                    guard let info else { return }
                    Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue().run()
                },
                &context, places.paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.delay,
                // Without the first flag, macOS does not say that a folder appears. Without the second one, it does not
                // say that another folder has taken the place of one above these.
                FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot))
        }
        guard let stream else { return nil }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.places = places
        self.queue = queue
        self.stream = stream
        folders = places.folders.compactMap { folder in
            guard let descriptor = folder.open() else { return nil }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: folder.hasLink ? [.write, .rename, .delete] : [.rename, .delete],
                queue: queue)
            source.setEventHandler(handler: changed)
            source.setCancelHandler { close(descriptor) }
            source.activate()
            return source
        }
        isComplete = folders.count == places.folders.count
    }

    deinit {
        folders.forEach { $0.cancel() }
        // On the queue, so that no change arrives at the same time.
        nonisolated(unsafe) let ended = stream
        queue.async {
            FSEventStreamStop(ended)
            FSEventStreamInvalidate(ended)
            FSEventStreamRelease(ended)
        }
    }
}
