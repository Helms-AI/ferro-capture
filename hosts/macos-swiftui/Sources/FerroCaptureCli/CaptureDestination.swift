import CoreGraphics
import FerroCaptureKit
import Foundation

/// Freeze the actual target before capture so a later focus change cannot label the result.
struct CliStillSource: Sendable {
    let mode: String
    let windowID: Int?
    let appName: String
    let windowTitle: String

    init(mode: String, windowID: Int?, windows: [WindowDescriptor]) {
        self.mode = mode
        if mode == "window" {
            let selected = windows.first { item in
                if let windowID { return item.id == windowID }
                return item.ownerName != "FerroCapture"
            }
            self.windowID = windowID ?? selected?.id
            appName = selected?.ownerName ?? "Window"
            windowTitle = PiiScanner.scan(text: selected?.title ?? "").redactedText
        } else {
            self.windowID = nil
            appName = mode == "region" ? "Region" : "Display"
            windowTitle = ""
        }
    }

    static func resolve(mode: String, windowID: Int?) -> CliStillSource {
        CliStillSource(mode: mode, windowID: windowID,
                       windows: mode == "window" ? CaptureEngine.listWindows(limit: .max) : [])
    }

    func finalize(_ image: CGImage, output: URL?, directory: URL, settings: AppSettings,
                  scale: Double, appSlug: String? = nil) throws -> FinalizedCapture {
        let format = output.map { $0.pathExtension.uppercased() }.flatMap { $0.isEmpty ? nil : $0 }
            ?? settings.defaultImageFormat
        return try CaptureDefaultsProcessor.finalizeImage(
            image, targetDirectory: output?.deletingLastPathComponent() ?? directory,
            filenameTemplate: output?.lastPathComponent ?? settings.filenameTemplate,
            appSlug: appSlug ?? appName, formatLabel: format, retinaScaleLabel: settings.defaultRetinaScale,
            sourceBackingScale: max(1, scale))
    }
}

extension CommandDispatcher {
    func videoOutput(explicit: String?, name: String, fileExtension: String) throws -> URL {
        if let path = explicit {
            guard !FileManager.default.fileExists(atPath: path) else { throw CocoaError(.fileWriteFileExists) }
            return URL(fileURLWithPath: path)
        }
        let fileName = LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: name, ext: fileExtension)
        return try vault.mediaURL(fileName: fileName)
    }
}
