import Foundation
import os
import Security

public enum LegacyStores {
    static let legacyIDs = ["dev.kruhlyk.tunewave", "dev.kruhlyk.redwave"]

    // Runs on every launch until nothing is left: a denied Keychain prompt or a still-running old build must not leave Google cookies behind.
    public static func remove() {
        remove(
            library: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0],
            keychains: legacyIDs.map { KeychainItem(service: $0 + ".session", account: "default") }
        )
        for id in legacyIDs { UserDefaults.standard.removePersistentDomain(forName: id) }
    }

    enum Failure: Equatable {
        /// `path` is relative to `~/Library`.
        case file(path: String, code: Int)
        case keychain(service: String, status: OSStatus)
    }

    private static let logger = Logger(subsystem: "dev.kruhlyk.rutawave", category: "cleanup")

    // Never logs cookie values or file contents: only paths, service names and status codes.
    static func log(_ failure: Failure) {
        switch failure {
        case let .file(path, code):
            logger.error("Could not remove ~/Library/\(path, privacy: .public): error \(code, privacy: .public)")
        case let .keychain(service, status):
            logger.error("Could not delete Keychain item \(service, privacy: .public): OSStatus \(status, privacy: .public). Remove it by hand: security delete-generic-password -s \(service, privacy: .public) -a default")
        }
    }

    // Every step runs even if an earlier one fails; a store that is already gone is not a failure.
    static func remove(library: URL, keychains: [any KeychainStore], report: (Failure) -> Void = log) {
        let files = FileManager.default
        func attempt(_ path: String, _ step: () throws -> Void) {
            do { try step() } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            } catch {
                report(.file(path: path, code: (error as NSError).code))
            }
        }
        for path in paths { attempt(path) { try files.removeItem(at: library.appendingPathComponent(path)) } }
        var names: [String] = []
        attempt("HTTPStorages") { names = try files.contentsOfDirectory(atPath: library.appendingPathComponent("HTTPStorages").path) }
        for name in names where legacyIDs.contains(where: { name.hasPrefix($0 + ".binarycookies_tmp_") }) {
            let path = "HTTPStorages/" + name
            attempt(path) { try files.removeItem(at: library.appendingPathComponent(path)) }
        }
        for keychain in keychains {
            do { try keychain.delete() } catch { report(.keychain(service: keychain.service, status: error.status)) }
        }
    }

    static var paths: [String] {
        legacyIDs.flatMap { ["HTTPStorages/\($0)", "HTTPStorages/\($0).binarycookies", "WebKit/\($0)", "Caches/\($0)"] }
    }
}
