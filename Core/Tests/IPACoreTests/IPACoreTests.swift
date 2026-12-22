#if os(macOS)
import XCTest
@testable import IPACore

/// Runs against real binaries built with the Xcode toolchain and checked with Apple's tools.
final class IPACoreTests: XCTestCase {
    var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    @discardableResult
    func run(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        process.currentDirectoryURL = temp
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw IPAError("\(arguments.joined(separator: " ")): \(output)") }
        return output
    }

    func makeIPA() throws -> URL {
        let app = temp.appendingPathComponent("source/Payload/Demo.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try "int main(void){return 0;}".write(to: temp.appendingPathComponent("main.c"), atomically: true, encoding: .utf8)
        try run(["xcrun", "clang", "-arch", "arm64", "-Wl,-headerpad,0x1000", "main.c", "-o", app.appendingPathComponent("Demo").path])
        try Plist.write(["CFBundleIdentifier": "com.example.demo", "CFBundleName": "Demo",
                         "CFBundleExecutable": "Demo", "CFBundleShortVersionString": "1.0",
                         "CFBundleVersion": "1", "CFBundlePackageType": "APPL"],
                        to: app.appendingPathComponent("Info.plist"))
        let ipa = temp.appendingPathComponent("demo.ipa")
        try Workspace(root: temp.appendingPathComponent("source")).pack(to: ipa)
        return ipa
    }

    func makeDylib() throws -> URL {
        try "int tweak(void){return 1;}".write(to: temp.appendingPathComponent("tweak.c"), atomically: true, encoding: .utf8)
        try run(["xcrun", "clang", "-arch", "arm64", "-dynamiclib", "tweak.c", "-o", "Tweak.dylib"])
        return temp.appendingPathComponent("Tweak.dylib")
    }

    func testUnpackEditRepack() throws {
        let workspace = try Workspace.unpack(ipa: makeIPA(), into: temp.appendingPathComponent("work"))
        var info = try workspace.info()
        info.name = "Renamed"
        info.bundleID = "com.example.renamed"
        info.version = "2.5"
        try workspace.apply(info)
        let out = temp.appendingPathComponent("out.ipa")
        try workspace.pack(to: out)
        let again = try Workspace.unpack(ipa: out, into: temp.appendingPathComponent("again"))
        XCTAssertEqual(try again.info(), info)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: try again.executableURL().path))
    }

    func testInjectRewriteAndRemoveDylib() throws {
        let workspace = try Workspace.unpack(ipa: makeIPA(), into: temp.appendingPathComponent("work"))
        try workspace.inject(makeDylib(), weak: true)
        let executable = try workspace.executableURL()
        let path = "@executable_path/Frameworks/Tweak.dylib"
        XCTAssertTrue(try run(["otool", "-L", executable.path]).contains(path))

        var binary = try MachOFile(url: executable)
        let first = try XCTUnwrap(binary.dylibs().first)
        XCTAssertThrowsError(try binary.removeDylib(first.path))
        try binary.setDylib(path, newPath: "@rpath/Other.dylib", weak: false)
        XCTAssertEqual(try binary.dylibs().last, DylibReference(path: "@rpath/Other.dylib", isWeak: false))
        try binary.removeDylib("@rpath/Other.dylib")
        try binary.write(to: executable)
        XCTAssertFalse(try run(["otool", "-L", executable.path]).contains("Other.dylib"))
    }

    func testPatternPatching() throws {
        var data = Data([0, 1, 2, 3, 1, 9, 3])
        XCTAssertEqual(try BytePattern("01 ?? 03").matches(in: data), [1, 4])
        XCTAssertThrowsError(try Patch(name: "ambiguous", find: "01 ?? 03", replace: "FF ?? FF").apply(to: &data))
        try Patch(name: "both", find: "01 ?? 03", replace: "FF ?? FF", expectedMatches: 2).apply(to: &data)
        XCTAssertEqual(data, Data([0, 0xFF, 2, 0xFF, 0xFF, 9, 0xFF]))
        XCTAssertThrowsError(try BytePattern("1"))
        XCTAssertThrowsError(try Patch(name: "out", offset: 7, replace: "00").apply(to: &data))
    }

    func testAdHocSignatureVerifies() throws {
        let workspace = try Workspace.unpack(ipa: makeIPA(), into: temp.appendingPathComponent("work"))
        try workspace.inject(makeDylib(), weak: false)
        try Signer.sign(workspace, identity: nil, entitlements: ["get-task-allow": true])
        try run(["codesign", "--verify", "--deep", "--verbose=4", workspace.appURL.path])
        let embedded = try XCTUnwrap(MachOFile(url: workspace.executableURL()).entitlements())
        XCTAssertTrue(String(decoding: embedded, as: UTF8.self).contains("get-task-allow"))
    }

    func testCertificateSigning() throws {
        // A throwaway CA, leaf certificate and CMS-wrapped profile, shaped like Apple's.
        func openssl(_ args: [String]) throws { try run(["/usr/bin/openssl"] + args) }
        try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "ca.key", "-out", "ca.pem",
                     "-days", "2", "-subj", "/CN=Test CA"])
        try openssl(["req", "-newkey", "rsa:2048", "-nodes", "-keyout", "leaf.key", "-out", "leaf.csr",
                     "-subj", "/CN=Apple Development: Test/OU=TEAM123456"])
        try openssl(["x509", "-req", "-in", "leaf.csr", "-CA", "ca.pem", "-CAkey", "ca.key", "-CAcreateserial",
                     "-out", "leaf.pem", "-days", "2"])
        try openssl(["pkcs12", "-export", "-inkey", "leaf.key", "-in", "leaf.pem", "-certfile", "ca.pem",
                     "-certpbe", "AES-256-CBC", "-keypbe", "AES-256-CBC", "-macalg", "sha256",
                     "-out", "id.p12", "-passout", "pass:secret"])
        // The older encryption that Keychain Access exports, and the current AES form.
        try openssl(["pkcs12", "-export", "-inkey", "leaf.key", "-in", "leaf.pem", "-certfile", "ca.pem",
                     "-certpbe", "PBE-SHA1-RC2-40", "-keypbe", "PBE-SHA1-3DES", "-macalg", "sha1",
                     "-out", "legacy.p12", "-passout", "pass:secret"])
        let plist: [String: Any] = [
            "Name": "Test profile", "TeamIdentifier": ["TEAM123456"],
            "Entitlements": ["application-identifier": "TEAM123456.*", "get-task-allow": true]]
        try Plist.write(plist, to: temp.appendingPathComponent("profile.plist"), format: .xml)
        try openssl(["cms", "-sign", "-nodetach", "-binary", "-outform", "DER", "-in", "profile.plist",
                     "-signer", "leaf.pem", "-inkey", "leaf.key", "-out", "test.mobileprovision"])

        var identity = SigningIdentity(p12: temp.appendingPathComponent("id.p12"), password: "secret",
                                       profile: temp.appendingPathComponent("test.mobileprovision"))
        XCTAssertEqual(try Signer.check(identity).teamID, "TEAM123456")
        let profile = try ProvisioningProfile(url: identity.profile)
        XCTAssertTrue(profile.allows(bundleID: "com.example.demo"))

        let workspace = try Workspace.unpack(ipa: makeIPA(), into: temp.appendingPathComponent("work"))
        try Signer.sign(workspace, identity: identity, entitlements: nil)
        let details = try run(["codesign", "-dvvv", "--entitlements", "-", "--xml", workspace.appURL.path])
        XCTAssertTrue(details.contains("TeamIdentifier=TEAM123456"), details.replacingOccurrences(of: "\n", with: " | "))
        let entitled = try XCTUnwrap(MachOFile(url: workspace.executableURL()).entitlements())
        XCTAssertTrue(String(decoding: entitled, as: UTF8.self).contains("TEAM123456.com.example.demo"),
                      String(decoding: entitled, as: UTF8.self).replacingOccurrences(of: "\n", with: " "))

        var legacy = identity
        legacy.p12 = temp.appendingPathComponent("legacy.p12")
        XCTAssertEqual(try Signer.check(legacy).teamID, "TEAM123456")

        identity.password = "wrong"
        XCTAssertThrowsError(try Signer.check(identity))
    }
}
#endif
