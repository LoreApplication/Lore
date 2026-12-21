import Foundation
import LoreCore

// The Deepvision test harness: a folder of night photos in, the night's stops out, through the
// same engine the app uses. No simulator. See docs/deepvision-harness.md.
//
//   swift run --package-path Packages/LoreCore DeepvisionHarness <photo-folder> [options]

func quit(_ message: String) -> Never {
    FileHandle.standardError.write(Data("DeepvisionHarness: \(message)\n".utf8))
    exit(1)
}

let options: DeepvisionHarnessOptions
do {
    options = try DeepvisionHarnessOptions.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    quit("\(error)\n\n\(DeepvisionHarnessOptions.usage)")
}

if options.help {
    print(DeepvisionHarnessOptions.usage)
    exit(0)
}

if options.makeSample {
    do {
        let written = try HarnessSample.write(to: options.folder)
        print("Wrote a made-up sample night to \(options.folder): \(written.joined(separator: ", "))")
        exit(0)
    } catch {
        quit("couldn't write the sample night: \(error)")
    }
}

do {
    let report = try await HarnessRun(options: options).report()
    print(report.text(), terminator: "")
    if let path = options.jsonOut {
        try report.json().write(to: URL(fileURLWithPath: path), options: .atomic)
        print("\nReport written to \(path)")
    }
} catch {
    quit("\(error)")
}
